import Foundation
import Observation

/// App-wide live state for one paired server: session list, per-session
/// transcripts, pending questions. All mutation happens on the main actor.
@MainActor
@Observable
final class DashboardStore {
    enum ConnectionState: Equatable {
        case idle, connecting, connected, reconnecting(String), failed(String)

        var isConnected: Bool { self == .connected }
        var label: String {
            switch self {
            case .idle: "Offline"
            case .connecting: "Connecting…"
            case .connected: "Live"
            case .reconnecting: "Reconnecting…"
            case .failed(let m): m
            }
        }
    }

    let profile: ServerProfile
    private(set) var connection: ConnectionState = .idle
    private(set) var sessions: [String: SessionInfo] = [:]
    private(set) var transcripts: [String: TranscriptReducer] = [:]
    private(set) var prompts: [String: [PendingPrompt]] = [:]   // sessionId → prompts
    private(set) var models: [String] = []
    private(set) var lastError: String?
    /// Sessions whose history has arrived (even if it was empty).
    private(set) var replayed: Set<String> = []
    /// Set when a session this device asked for shows up, so the UI can open it.
    private(set) var spawnedSessionId: String?
    private var pendingSpawn: (requestId: String, cwd: String)? {
        didSet { if pendingSpawn == nil { spawnStartedAt = nil; spawnWatch?.cancel() } }
    }
    /// When the pending "New session here" was sent (drives the starting card's timer).
    private(set) var spawnStartedAt: Date?
    /// The last start that failed, for the starting page (folder + why).
    private(set) var spawnFailure: SpawnFailure?

    struct SpawnFailure {
        let cwd: String
        let message: String
        /// Set when the dashboard stopped pi for not connecting in time.
        var timedOutAfterMs: Double? = nil
    }

    /// The dashboard's "new session connect time" (`spawnRegisterTimeoutMs`), when known.
    var serverStartLimitMs: Double?
    /// The dashboard allows at most this (Settings ▸ Sessions ▸ +Session register timeout).
    static let maxServerStartLimitMs: Double = 120_000

    /// A timed-out start can be retried with the dashboard's maximum wait.
    var canAllowMoreStartTime: Bool {
        guard let t = spawnFailure?.timedOutAfterMs else { return false }
        return t < Self.maxServerStartLimitMs
    }

    /// How long the app waits with no answer at all: longer than the dashboard's own limit.
    var appStartWaitSeconds: Double {
        spawnWaitOverride ?? max(spawnFallbackSeconds, (serverStartLimitMs ?? 30_000) / 1000 + 20)
    }
    /// The folder of the last "New session here" (shown and retried by the starting page).
    private(set) var lastSpawnCwd: String?

    /// Set while the "starting a session" page is on screen.
    var startingPageVisible = false

    /// Selection value for the "starting a session" page.
    static let startingSelection = "__starting__"

    private func failSpawn(_ cwd: String, _ message: String, timedOutAfterMs: Double? = nil) {
        pendingSpawn = nil
        spawnFailure = SpawnFailure(cwd: cwd, message: message, timedOutAfterMs: timedOutAfterMs)
        // The starting page shows the failure itself; elsewhere a toast does.
        if !startingPageVisible { toast = Toast(text: message, isError: true) }
    }

    /// Raise the dashboard's connect time to its maximum, then start again in the same folder.
    /// Projects with a first-run setup (installing, building) need the extra time once.
    func retryWithMoreTime() async {
        guard let client = live?.activeClient else { return retrySpawn() }
        do {
            _ = try await client.put("/api/config", body: ["spawnRegisterTimeoutMs": .number(Self.maxServerStartLimitMs)])
            serverStartLimitMs = Self.maxServerStartLimitMs
        } catch {
            toast = Toast(text: "Couldn't change the dashboard's wait time from here. On your computer: Settings ▸ Sessions ▸ "
                          + "+Session register timeout → 120000.", isError: true)
        }
        retrySpawn()
    }

    func retrySpawn() {
        guard let cwd = spawnFailure?.cwd ?? lastSpawnCwd else { return }
        spawnSession(cwd: cwd)
    }

    // MARK: - Project setup (before a new session)

    /// The folder's first-run setup, while it is checked, waits for approval, runs or has failed.
    private(set) var projectSetup: ProjectSetup?
    /// Tests and the demo replace this; live it is the dashboard's REST API.
    var setupAPI: ProjectSetupAPI?
    private var setupTask: Task<Void, Never>?

    private var activeSetupAPI: ProjectSetupAPI? {
        if let setupAPI { return setupAPI }
        if isDemo { return DemoProjectSetupAPI(store: self) }
        return live?.activeClient.map { LiveProjectSetupAPI(client: $0) }
    }

    /// Ask the dashboard whether the folder needs its setup first; run it if so, then start pi.
    private func prepareAndStart(cwd: String) {
        guard let api = activeSetupAPI else { return launchSession(cwd: cwd) }
        let setup = ProjectSetup(cwd: cwd, phase: .checking, requestId: UUID().uuidString)
        projectSetup = setup
        setupTask?.cancel()
        setupTask = Task { [weak self] in
            // A dashboard that can't answer (older server, no rights) never blocks a start.
            let status = (try? await api.status(cwd: cwd)) ?? SetupStatus()
            guard let self, !Task.isCancelled, self.projectSetup?.requestId == setup.requestId else { return }
            if !status.hasHook || (status.trusted && !status.needsInit) { return self.finishSetup(start: true) }
            await self.runSetup(api: api, confirmHash: nil)
        }
    }

    private func runSetup(api: ProjectSetupAPI, confirmHash: String?) async {
        guard var setup = projectSetup else { return }
        setup.phase = .running
        setup.output = []
        setup.startedAt = .now
        projectSetup = setup
        send(["type": "worktree_init_subscribe", "requestId": .string(setup.requestId), "cwd": .string(setup.cwd)])
        let result = await api.run(cwd: setup.cwd, requestId: setup.requestId, confirmHash: confirmHash)
        guard !Task.isCancelled, projectSetup?.requestId == setup.requestId else { return }
        switch result {
        case .done:
            startsDespiteFailedSetup.remove(setup.cwd)
            finishSetup(start: true)
        case .untrusted(let command, let hash):
            // Nothing ran: the dashboard asks for the script to be allowed first.
            projectSetup?.phase = .needsApproval(command: command, hash: hash)
        case .failed(let message, let output): setupFailed(message: message, output: output)
        case .unknown: break   // the live events below finish it
        }
    }

    /// Allow the project's setup script (remembered by the dashboard) and run it.
    func approveSetup() {
        guard case .needsApproval(_, let hash) = projectSetup?.phase, let api = activeSetupAPI else { return }
        setupTask = Task { [weak self] in await self?.runSetup(api: api, confirmHash: hash) }
    }

    func retrySetup() {
        guard let cwd = projectSetup?.cwd else { return }
        prepareAndStart(cwd: cwd)
    }

    /// Start pi without (or without waiting for) the setup. A project whose setup failed may
    /// still start fine, e.g. when only an optional last step broke.
    func startWithoutSetup() {
        if case .failed = projectSetup?.phase, let cwd = projectSetup?.cwd { startsDespiteFailedSetup.insert(cwd) }
        finishSetup(start: true)
    }

    /// Leave the setup (it keeps running on the computer if it had started).
    func cancelSetup() { finishSetup(start: false) }

    private func setupFailed(message: String, output: String) {
        guard let setup = projectSetup else { return }
        if startsDespiteFailedSetup.contains(setup.cwd) {
            // You chose to start anyway before: keep doing that, but say so.
            toast = Toast(text: "\((setup.cwd as NSString).lastPathComponent)'s setup failed again; "
                          + "started the session anyway, as before.", isError: false)
            return finishSetup(start: true)
        }
        projectSetup?.phase = .failed(message: ProjectSetup.describe(failure: message), output: output)
        if !output.isEmpty { projectSetup?.output = ProjectSetup.tail(output) }
    }

    /// Folders whose failing setup you chose to start past (remembered on this device).
    private var startsDespiteFailedSetup: Set<String> {
        get { Set(hiddenFolderStore.stringArray(forKey: "setupBypass." + profile.id) ?? []) }
        set { hiddenFolderStore.set(Array(newValue).sorted(), forKey: "setupBypass." + profile.id) }
    }

    private func finishSetup(start: Bool) {
        guard let setup = projectSetup else { return }
        setupTask?.cancel()
        projectSetup = nil
        if setup.phase != .checking {
            send(["type": "worktree_init_unsubscribe", "requestId": .string(setup.requestId), "cwd": .string(setup.cwd)])
        }
        if start { launchSession(cwd: setup.cwd) }
    }

    /// Live setup events. Only one setup runs from the app at a time, and the dashboard may
    /// report the folder under its resolved path, so any event while running belongs to it.
    private func handleSetupEvent(_ type: String, _ frame: JSONValue) {
        guard let setup = projectSetup, setup.phase == .running else { return }
        if let rid = frame["requestId"]?.string, !rid.isEmpty, rid != setup.requestId,
           let cwd = frame["cwd"]?.string, cwd != setup.cwd { return }
        switch type {
        case "worktree_init_progress":
            projectSetup?.output = ProjectSetup.tail(frame["line"]?.string ?? "")
        case "worktree_init_done":
            finishSetup(start: true)
        default:
            setupFailed(message: frame["message"]?.string ?? "The setup failed.", output: frame["stderr"]?.string ?? "")
        }
    }
    /// Give up waiting after this long with no session and no error. The server itself stops
    /// a pi that hasn't connected after 30 s (and says so), so this only covers silence.
    var spawnFallbackSeconds: Double = 45
    /// Tests: a fixed wait instead of one derived from the dashboard's limit.
    var spawnWaitOverride: Double?
    private var spawnWatch: Task<Void, Never>?
    private var pendingResume: String?
    /// Raw events per session, kept so backfilled history can be slotted in order.
    private var rawEvents: [String: [Int: JSONValue]] = [:]
    private(set) var loadingEarlier: Set<String> = []
    /// pi's own message queues per session, as last reported by `queue_update`.
    private(set) var queues: [String: SessionQueue] = [:]
    private var processLists: [String: [AgentProcess]] = [:]
    /// Chat view options shared with the web dashboard (nil until the server has any).
    private(set) var globalDisplayPrefs: DisplayPrefs?
    /// Extension event groups the server knows (for the view options list).
    private(set) var eventGroups: [DisplayPrefs.EventGroup] = DisplayPrefs.defaultEventGroups
    /// Tool-call categories plugins declare (shown between Edit / Write and Other).
    private(set) var toolCategories: [DisplayPrefs.EventGroup] = []
    private var pluginToolCategory: [String: String] = [:]

    /// Plugins compiled into the web client: their manifests never reach the server's
    /// REST listing, so their categories are known here. Keep in step with each plugin's
    /// `package.json` (`toolCallCategories` + tool-renderer `displayCategory`).
    static let bundledToolCategories: [String: (categories: [DisplayPrefs.EventGroup], tools: [String: String])] = [
        "subagents": ([.init(id: "agent", label: "Agent", isOn: true)], ["Agent": "agent"]),
    ]
    /// Folders pinned in the sidebar, and named workspaces grouping folders.
    private(set) var pinnedDirs: [String] = []
    private(set) var workspaces: [Workspace] = []

    struct Workspace: Identifiable, Hashable {
        let id: String
        var name: String
        var folders: [String]
    }

    private var live: LiveConnection?
    private var subscribed: Set<String> = []
    private var viewing: String?
    private var retryAttempt = 0
    private var retryTask: Task<Void, Never>?
    private var wantsConnection = false

    /// Demo mode: no server; `DemoScript` plays the server's part.
    var isDemo: Bool { profile.id == ServerProfile.demo.id }

    init(profile: ServerProfile) {
        self.profile = profile
        hiddenAt = UserDefaults.standard.dictionary(forKey: "hiddenFolders." + profile.id) as? [String: Double] ?? [:]
    }

    func markDemoReplayed(_ ids: [String]) { replayed.formUnion(ids) }

    // MARK: - Derived

    struct FolderGroup: Identifiable, Hashable {
        var id: String { cwd }
        let cwd: String
        let sessions: [SessionInfo]
        var name: String { (cwd as NSString).lastPathComponent }
        var liveCount: Int { sessions.filter(\.isLive).count }
        var needsYou: Bool { sessions.contains(where: \.needsInput) }
    }

    /// Sessions grouped by folder. Folders with live work first, then by recency.
    /// `keeping` stays listed even when filters would hide it (the open session).
    func folders(showEnded: Bool, search: String, keeping: String? = nil) -> [FolderGroup] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let visible = sessions.values.filter { s in
            (s.id == keeping && !s.archived) ||
            !s.hidden && !s.archived && (showEnded || s.isLive || s.unread)
                && (q.isEmpty || s.displayTitle.lowercased().contains(q) || s.cwd.lowercased().contains(q))
        }
        var grouped = Dictionary(grouping: visible, by: \.cwd)
        // Pinned / workspace folders show even with nothing running, so you can start one.
        if q.isEmpty {
            for dir in pinnedDirs + workspaces.flatMap(\.folders) where grouped[dir] == nil { grouped[dir] = [] }
        }
        return grouped.filter { cwd, list in
            // Hidden folders stay out unless searched for or holding the open session.
            !q.isEmpty || list.contains { $0.id == keeping } || !isHidden(cwd, sessions: list)
        }.map { cwd, list in
            FolderGroup(cwd: cwd, sessions: list.sorted(by: Self.sessionOrder))
        }.sorted { a, b in
            if (a.liveCount > 0) != (b.liveCount > 0) { return a.liveCount > 0 }
            let da = a.sessions.first?.badgeDate ?? .distantPast
            let db = b.sessions.first?.badgeDate ?? .distantPast
            return da > db
        }
    }

    private static func sessionOrder(_ a: SessionInfo, _ b: SessionInfo) -> Bool {
        func rank(_ s: SessionInfo) -> Int {
            if s.needsInput { return 0 }
            switch s.status {
            case .streaming: return 1
            case .active, .idle: return 2
            case .ended: return 3
            }
        }
        if rank(a) != rank(b) { return rank(a) < rank(b) }
        return (a.badgeDate ?? .distantPast) > (b.badgeDate ?? .distantPast)
    }

    var attentionCount: Int { sessions.values.filter { $0.needsInput || ($0.unread && !$0.hidden) }.count }
    var liveCount: Int { sessions.values.filter(\.isLive).count }

    func transcript(_ id: String) -> TranscriptReducer { transcripts[id] ?? TranscriptReducer() }
    func pendingPrompts(_ id: String) -> [PendingPrompt] { prompts[id] ?? [] }

    // MARK: - Connection

    func start() {
        if isDemo {
            connection = .connected
            DemoScript.seed(self)
            return
        }
        wantsConnection = true
        guard live == nil else { return }
        connect()
    }

    func stop() {
        wantsConnection = false
        retryTask?.cancel()
        live?.disconnect()
        live = nil
        connection = .idle
    }

    /// Called when the app returns to the foreground.
    func ensureConnected() {
        guard wantsConnection else { return }
        if connection != .connected && connection != .connecting { reconnectNow() }
    }

    func reconnectNow() {
        guard !isDemo else { return }
        retryTask?.cancel()
        live?.disconnect()
        live = nil
        retryAttempt = 0
        connect()
    }

    private func connect() {
        let conn = LiveConnection(profile: profile)
        live = conn
        connection = retryAttempt == 0 ? .connecting : .reconnecting("attempt \(retryAttempt)")
        conn.onFrame = { [weak self] frame in
            Task { @MainActor in self?.handle(frame) }
        }
        conn.onState = { [weak self] state in
            Task { @MainActor in self?.connectionChanged(state, conn: conn) }
        }
        Task {
            do {
                try await conn.connect()
            } catch APIError.unauthorized {
                self.connection = .failed("This device was unpaired. Pair it again.")
                self.wantsConnection = false
            } catch {
                self.connectionChanged(.failed(error.localizedDescription), conn: conn)
            }
        }
    }

    private func connectionChanged(_ state: LiveConnection.State, conn: LiveConnection) {
        guard conn === live else { return }
        switch state {
        case .connected:
            connection = .connected
            retryAttempt = 0
            lastError = nil
            // Re-subscribe with lastSeq so the server only replays what we missed.
            for id in subscribed { sendSubscribe(id) }
            if let v = viewing { send(["type": "session_view", "sessionId": .string(v)]) }
            send(["type": "request_models"])
            Task { await refreshDisplayPrefs() }
        case .failed(let msg):
            lastError = msg
            scheduleRetry()
        case .disconnected, .connecting:
            break
        }
    }

    private func scheduleRetry() {
        guard wantsConnection else { connection = .idle; return }
        live?.disconnect()
        live = nil
        retryAttempt += 1
        let delay = min(30.0, pow(2.0, Double(min(retryAttempt, 5))))
        connection = .reconnecting(lastError ?? "")
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.wantsConnection, self.live == nil else { return }
            self.connect()
        }
    }

    // MARK: - Subscriptions

    func open(sessionId: String) {
        if !subscribed.contains(sessionId) {
            subscribed.insert(sessionId)
            sendSubscribe(sessionId)
        }
        viewing = sessionId
        send(["type": "session_view", "sessionId": .string(sessionId)])
        if commands[sessionId] == nil { requestCommands(sessionId) }
    }

    func close(sessionId: String) {
        if viewing == sessionId {
            viewing = nil
            send(["type": "session_unview", "sessionId": .string(sessionId)])
        }
    }

    private func sendSubscribe(_ id: String) {
        var msg: [String: JSONValue] = ["type": "subscribe", "sessionId": .string(id)]
        if let seq = transcripts[id]?.lastSeq, seq > 0 { msg["lastSeq"] = .number(Double(seq)) }
        send(.object(msg))
    }

    // MARK: - Actions

    enum Delivery: String { case steer, followUp }

    func sendPrompt(_ text: String, to sessionId: String, delivery: Delivery = .followUp, images: [PromptImage] = []) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty else { return }
        var msg: [String: JSONValue] = ["type": "send_prompt", "sessionId": .string(sessionId), "text": .string(trimmed),
                                        "delivery": .string(delivery.rawValue)]
        if !images.isEmpty { msg["images"] = .array(images.map(\.json)) }
        send(.object(msg))
    }

    func setThinkingLevel(_ sessionId: String, level: String) {
        send(["type": "set_thinking_level", "sessionId": .string(sessionId), "level": .string(level)])
    }

    // MARK: - Composer suggestions

    private(set) var commands: [String: [SlashCommand]] = [:]
    private(set) var fileSuggestions: [String: (query: String, files: [FileSuggestion])] = [:]

    func requestCommands(_ sessionId: String) {
        send(["type": "request_commands", "sessionId": .string(sessionId)])
    }

    /// Commands matching `prefix`: built-ins first, then the session's own.
    func commandSuggestions(_ sessionId: String, prefix: String) -> [SlashCommand] {
        var seen = Set<String>()
        let all = (SlashCommand.builtins + (commands[sessionId] ?? [])).filter { seen.insert($0.name).inserted }
        let p = prefix.lowercased()
        return all.filter { p.isEmpty || $0.name.lowercased().hasPrefix(p) }
            + all.filter { !p.isEmpty && !$0.name.lowercased().hasPrefix(p) && $0.name.lowercased().contains(p) }
    }

    func listFiles(_ sessionId: String, query: String) {
        send(["type": "list_files", "sessionId": .string(sessionId), "query": .string(query)])
    }

    func abort(_ sessionId: String) {
        send(["type": "abort", "sessionId": .string(sessionId)])
    }

    func answer(_ prompt: PendingPrompt, answer: String?, cancelled: Bool = false) {
        var msg: [String: JSONValue] = [
            "type": "prompt_response", "sessionId": .string(prompt.sessionId),
            "promptId": .string(prompt.promptId), "source": "dashboard-default",
        ]
        if cancelled { msg["cancelled"] = true } else if let answer { msg["answer"] = .string(answer) }
        send(.object(msg))
        prompts[prompt.sessionId]?.removeAll { $0.promptId == prompt.promptId }
    }

    func rename(_ sessionId: String, to name: String) {
        send(["type": "rename_session", "sessionId": .string(sessionId), "name": .string(name)])
    }

    func setModel(_ sessionId: String, model: String) {
        let parts = model.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        send(["type": "set_model", "sessionId": .string(sessionId),
                    "provider": .string(parts[0]), "modelId": .string(parts[1])])
    }

    func consumeSpawnedSession() { spawnedSessionId = nil }

    /// Every outgoing command goes through here (tests observe `outbox`).
    var outbox: ((JSONValue) -> Void)?
    private func send(_ message: JSONValue) {
        outbox?(message)
        if isDemo { DemoScript.respond(to: message, in: self); return }
        live?.send(message)
    }

    // MARK: - Session lifecycle

    /// Brief result of an action the server confirmed or refused.
    struct Toast: Equatable, Identifiable {
        let id = UUID()
        var text: String
        var isError: Bool
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }
    private(set) var toast: Toast?
    func dismissToast() { toast = nil }

    /// Continue an ended session, or fork it into a new one. The session that
    /// results is opened via `spawnedSessionId`.
    func resume(_ sessionId: String, fork: Bool = false) {
        let requestId = UUID().uuidString
        pendingResume = requestId
        send(["type": "resume_session", "sessionId": .string(sessionId),
              "mode": .string(fork ? "fork" : "continue"), "requestId": .string(requestId)])
    }

    // MARK: - Processes

    func processes(_ sessionId: String) -> [AgentProcess] {
        if let list = processLists[sessionId] { return list }
        return sessions[sessionId]?.raw["processes"]?.array?.compactMap(AgentProcess.init(json:)) ?? []
    }

    /// Stop one process group the agent started.
    func killProcess(_ sessionId: String, pgid: Int) {
        send(["type": "kill_process", "sessionId": .string(sessionId), "pgid": .number(Double(pgid))])
    }

    // MARK: - Queue

    /// The session's queue: from `queue_update`, or the `pendingQueues` the server keeps on the session.
    func queue(_ sessionId: String) -> SessionQueue {
        if let q = queues[sessionId] { return q }
        if let pending = sessions[sessionId]?.raw["pendingQueues"] { return SessionQueue(frame: pending) }
        return SessionQueue()
    }

    func editFollowUp(_ sessionId: String, index: Int, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return removeFollowUp(sessionId, index: index) }
        send(["type": "edit_followup_entry", "sessionId": .string(sessionId),
              "index": .number(Double(index)), "text": .string(trimmed)])
    }
    func removeFollowUp(_ sessionId: String, index: Int) {
        send(["type": "remove_followup_entry", "sessionId": .string(sessionId), "index": .number(Double(index))])
    }
    /// Deliver a queued follow-up now: take it out of the queue and send it as steering.
    func sendFollowUpNow(_ sessionId: String, entry: QueuedMessage) {
        removeFollowUp(sessionId, index: entry.index)
        sendPrompt(entry.text, to: sessionId, delivery: .steer)
    }

    /// Move a queued follow-up to the front of the queue (`promote` on the bridge).
    func promoteFollowUp(_ sessionId: String, index: Int) {
        send(["type": "promote_followup_entry", "sessionId": .string(sessionId), "index": .number(Double(index))])
    }
    func removeSteer(_ sessionId: String, id: String) {
        send(["type": "remove_steering_entry", "sessionId": .string(sessionId), "id": .string(id)])
    }
    func clearQueue(_ sessionId: String) {
        let q = queue(sessionId)
        if !q.followUp.isEmpty { send(["type": "clear_followup_entries", "sessionId": .string(sessionId), "indices": "all"]) }
        if !q.steering.isEmpty { send(["type": "clear_steering_entries", "sessionId": .string(sessionId)]) }
    }

    /// What one "Load earlier" press is waiting for: the turn count it started from,
    /// visible items so far, and pages fetched (the server caps each page, and most raw
    /// events are streaming deltas, so a single page can add nothing visible).
    private var earlierGoal: [String: (users: Int, items: Int, pages: Int, chunk: Int)] = [:]
    static let earlierMaxPages = 40
    static let earlierMinNewItems = 20

    /// Load older history until an earlier turn starts (its user message arrives),
    /// enough new rows appear, the gap closes, or the page cap is hit.
    func loadEarlier(_ sessionId: String, chunk: Int = 2000) {
        guard transcripts[sessionId]?.gap != nil, !loadingEarlier.contains(sessionId) else { return }
        let items = transcripts[sessionId]?.items ?? []
        earlierGoal[sessionId] = (Self.userCount(items), items.count, 0, chunk)
        requestEarlierPage(sessionId, chunk: chunk)
    }

    private static func userCount(_ items: [ChatItem]) -> Int {
        items.reduce(0) { n, item in if case .user = item { return n + 1 }; return n }
    }

    private func requestEarlierPage(_ sessionId: String, chunk: Int) {
        guard let gap = transcripts[sessionId]?.gap else { return }
        loadingEarlier.insert(sessionId)
        let to = gap.tailMinSeq - 1
        let from = max(gap.headMaxSeq + 1, to - chunk + 1)
        send(["type": "history_backfill", "sessionId": .string(sessionId),
              "fromSeq": .number(Double(from)), "toSeq": .number(Double(to))])
    }

    // MARK: - Display prefs (shared with the web dashboard)

    func displayPrefs(_ sessionId: String?) -> DisplayPrefs {
        var base = globalDisplayPrefs ?? .standard
        base.pluginToolCategory = pluginToolCategory
        base.pluginCategoryDefaults = Dictionary(toolCategories.map { ($0.id, $0.isOn) }) { a, _ in a }
        base.foldInterim = UserDefaults.standard.object(forKey: DisplayPrefs.foldInterimKey) as? Bool ?? true
        guard let id = sessionId else { return base }
        return base.merged(with: sessions[id]?.raw["displayPrefsOverride"])
    }

    func displayOverride(_ sessionId: String) -> JSONValue? {
        guard let o = sessions[sessionId]?.raw["displayPrefsOverride"], o.object?.isEmpty == false else { return nil }
        return o
    }

    /// Change one option for one session (sent as the whole sparse override, like the web menu).
    func setSessionDisplayPref(_ sessionId: String, key: String, sub: String? = nil, to value: JSONValue) {
        let next = DisplayPrefs.override(displayOverride(sessionId), setting: key, sub: sub, to: value)
        if var s = sessions[sessionId] { s.merge(["displayPrefsOverride": next]); sessions[sessionId] = s }
        send(["type": "setSessionDisplayPrefs", "sessionId": .string(sessionId), "override": next])
    }

    func resetSessionDisplayPrefs(_ sessionId: String) {
        if var s = sessions[sessionId] { s.merge(["displayPrefsOverride": .null]); sessions[sessionId] = s }
        send(["type": "setSessionDisplayPrefs", "sessionId": .string(sessionId), "override": .null])
    }

    /// Write global prefs (the server broadcasts `display_prefs_updated` to every client).
    @discardableResult
    func setGlobalDisplayPrefs(_ patch: JSONValue) async -> Bool {
        guard let client = live?.activeClient else { return false }
        do {
            let r = try await client.patch("/api/preferences/display", body: patch)
            if let p = DisplayPrefs(json: r["displayPrefs"]) { globalDisplayPrefs = p }
            return true
        } catch {
            toast = Toast(text: "Couldn't save the display options.", isError: true)
            return false
        }
    }

    func setGlobalDisplayPref(key: String, sub: String? = nil, to value: JSONValue) {
        let patch = DisplayPrefs.override(nil, setting: key, sub: sub, to: value)
        globalDisplayPrefs = (globalDisplayPrefs ?? .standard).merged(with: patch)
        Task { await setGlobalDisplayPrefs(patch) }
    }

    /// "Set as global": this session's effective options become everyone's, then the override goes.
    func makeSessionDisplayPrefsGlobal(_ sessionId: String) async {
        if await setGlobalDisplayPrefs(displayPrefs(sessionId).json) { resetSessionDisplayPrefs(sessionId) }
    }

    func refreshDisplayPrefs() async {
        guard let client = live?.activeClient else { return }
        if let r = try? await client.get("/api/preferences/display"), let p = DisplayPrefs(json: r["displayPrefs"]) {
            globalDisplayPrefs = p
        }
        applyPluginCategories(plugins: try? await client.get("/api/plugins"),
                              runtime: try? await client.get("/api/plugins/runtime-clients"))
        if let cfg = try? await client.get("/api/config"), let ms = cfg["spawnRegisterTimeoutMs"]?.double {
            serverStartLimitMs = ms
        }
        if let r = try? await client.get("/api/custom-event-groups"), let list = r["groups"]?.array, !list.isEmpty {
            eventGroups = list.compactMap { g in
                guard let id = g["id"]?.string else { return nil }
                return .init(id: id, label: g["label"]?.string ?? id, isOn: g["default"]?.bool ?? true)
            }
        }
    }

    /// Categories from enabled bundled plugins (known table) and runtime plugins (server listing).
    func applyPluginCategories(plugins: JSONValue?, runtime: JSONValue?) {
        var categories: [DisplayPrefs.EventGroup] = []
        var tools: [String: String] = [:]
        for p in plugins?["plugins"]?.array ?? [] {
            guard let id = p["id"]?.string, p["status"]?["enabled"]?.bool != false,
                  let known = Self.bundledToolCategories[id] else { continue }
            categories += known.categories
            tools.merge(known.tools) { a, _ in a }
        }
        for p in runtime?["plugins"]?.array ?? [] {
            for c in p["toolCallCategories"]?.array ?? [] {
                guard let id = c["id"]?.string, !categories.contains(where: { $0.id == id }) else { continue }
                categories.append(.init(id: id, label: c["label"]?.string ?? id, isOn: c["default"]?.bool ?? true))
            }
            for claim in p["claims"]?.array ?? [] where claim["slot"]?.string == "tool-renderer" {
                if let tool = claim["toolName"]?.string, let cat = claim["displayCategory"]?.string { tools[tool] = cat }
            }
        }
        toolCategories = categories
        pluginToolCategory = tools
    }

    // MARK: - Folders & workspaces

    /// Pin folders (and optionally file them in a workspace), like the web "Add Folder".
    func addFolders(_ paths: [String], workspaceId: String?, trust: Bool) {
        for path in paths where !pinnedDirs.contains(path) {
            var m: JSONValue = ["type": "pin_directory", "path": .string(path)]
            if trust { m = DisplayPrefs.override(m, setting: "piTrust", to: true) }
            send(m)
            pinnedDirs.append(path)
        }
        guard let workspaceId else { return }
        for path in paths {
            var m: JSONValue = ["type": "add_folder_to_workspace", "id": .string(workspaceId), "path": .string(path)]
            if trust { m = DisplayPrefs.override(m, setting: "piTrust", to: true) }
            send(m)
        }
    }

    func unpinFolder(_ path: String) {
        pinnedDirs.removeAll { $0 == path }
        send(["type": "unpin_directory", "path": .string(path)])
    }

    // MARK: - Hidden folders (this device)

    /// Where hidden folders are remembered (per paired server). Swappable for tests.
    var hiddenFolderStore: UserDefaults = .standard {
        didSet { hiddenAt = hiddenFolderStore.dictionary(forKey: hiddenKey) as? [String: Double] ?? [:] }
    }
    private var hiddenKey: String { "hiddenFolders." + profile.id }
    /// Folder → when it was hidden (ms since 1970).
    private var hiddenAt: [String: Double] = [:] {
        didSet { hiddenFolderStore.set(hiddenAt, forKey: hiddenKey) }
    }

    var hiddenFolders: [String] { hiddenAt.keys.sorted() }

    /// "Remove from sidebar": unpin if pinned, and hide on this device — live sessions would
    /// otherwise keep the folder listed. A session started later brings it back.
    func removeFolder(_ path: String) {
        if pinnedDirs.contains(path) { unpinFolder(path) }
        var h = hiddenAt
        h[path] = Date().timeIntervalSince1970 * 1000
        hiddenAt = h
    }

    func showFolder(_ path: String) {
        var h = hiddenAt
        h[path] = nil
        hiddenAt = h
    }

    private func isHidden(_ cwd: String, sessions list: [SessionInfo]) -> Bool {
        guard let at = hiddenAt[cwd] else { return false }
        return !list.contains { ($0.startedAt?.timeIntervalSince1970 ?? 0) * 1000 > at }
    }

    func createWorkspace(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...80).contains(trimmed.count) else { return }
        send(["type": "create_workspace", "name": .string(trimmed)])
    }

    /// One level of the server's folder tree for the folder picker (`GET /api/browse`).
    func browse(_ path: String?, query: String = "") async throws -> BrowseResult {
        guard let client = live?.activeClient else { throw URLError(.notConnectedToInternet) }
        var items = [URLQueryItem(name: "detect", value: "1")]
        if let path { items.append(URLQueryItem(name: "path", value: path)) }
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        var c = URLComponents(); c.path = "/api/browse"; c.queryItems = items
        // APIClient already unwraps `{success, data}` and throws on `success: false`.
        let r = try await client.get(c.string ?? "/api/browse")
        guard r["current"]?.string != nil else { throw BrowseError(message: "Couldn't list that folder.") }
        return BrowseResult(json: r)
    }

    struct BrowseError: LocalizedError { let message: String; var errorDescription: String? { message } }
    struct BrowseResult {
        struct Entry: Identifiable, Hashable { let name: String; let path: String; let isGit: Bool; var id: String { path } }
        let current: String
        let parent: String?
        let entries: [Entry]
        init(json: JSONValue) {
            current = json["current"]?.string ?? ""
            parent = json["parent"]?.string
            entries = (json["entries"]?.array ?? []).compactMap { e in
                guard let path = e["path"]?.string, e["isFile"]?.bool != true else { return nil }
                return Entry(name: e["name"]?.string ?? path, path: path, isGit: e["isGit"]?.bool ?? false)
            }
        }
    }

    func archive(_ sessionId: String) { send(["type": "archive_session", "sessionId": .string(sessionId)]) }
    func retry(_ sessionId: String) { send(["type": "retry_session", "sessionId": .string(sessionId)]) }
    /// Let the current turn finish, then stop instead of starting queued work.
    func stopAfterTurn(_ sessionId: String) { send(["type": "stop_after_turn", "sessionId": .string(sessionId)]) }
    /// Kill the agent process. For a turn that ignores a normal stop.
    func forceKill(_ sessionId: String) { send(["type": "force_kill", "sessionId": .string(sessionId)]) }
    /// End a live session cleanly.
    func endSession(_ sessionId: String) { send(["type": "shutdown", "sessionId": .string(sessionId)]) }

    /// The folder a new session is starting in (until it connects or fails).
    var spawningCwd: String? { pendingSpawn?.cwd ?? projectSetup?.cwd }

    /// "New session here": runs the folder's setup first when it needs one, then starts pi.
    func spawnSession(cwd: String) {
        if hiddenAt[cwd] != nil { showFolder(cwd) }
        spawnFailure = nil
        lastSpawnCwd = cwd
        prepareAndStart(cwd: cwd)
    }

    private func launchSession(cwd: String) {
        let requestId = UUID().uuidString
        spawnFailure = nil
        lastSpawnCwd = cwd
        pendingSpawn = (requestId, cwd)
        spawnStartedAt = .now
        spawnWatch?.cancel()
        let wait = appStartWaitSeconds
        spawnWatch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self, self.pendingSpawn?.requestId == requestId else { return }
            self.failSpawn(cwd, "Started a session in \((cwd as NSString).lastPathComponent), but didn't hear back from "
                           + "the dashboard. Check the dashboard on your computer; the session may still appear.")
        }
        send(["type": "spawn_session", "cwd": .string(cwd), "requestId": .string(requestId)])
    }

    func refreshSessionsFromREST() async {
        guard let client = live?.activeClient else { return }
        if let list = try? await client.get("/api/sessions").array {
            for item in list { if let s = SessionInfo(json: item) { upsertSession(s) } }
        }
    }

    // MARK: - Frames

    func handle(_ frame: JSONValue) {
        guard let type = frame["type"]?.string else { return }
        #if DEBUG
        Self.debugLog(frame)
        #endif
        switch type {
        case "sessions_snapshot", "sessions_list":
            for item in frame["sessions"]?.array ?? [] {
                if let s = SessionInfo(json: item) { upsertSession(s) }
            }
        case "sessions_page_result":
            for item in frame["sessions"]?.array ?? [] {
                if let s = SessionInfo(json: item) { upsertSession(s) }
            }
        case "session_added":
            if let s = frame["session"].flatMap(SessionInfo.init(json:)) {
                let isNew = sessions[s.id] == nil
                upsertSession(s)
                // The server echoes our spawn `requestId`; older servers only give the folder.
                if let echoed = frame["spawnRequestId"]?.string, echoed == pendingResume {
                    // The session a resume / fork of ours produced (same id when continued).
                    pendingResume = nil
                    spawnedSessionId = s.id
                } else if let pending = pendingSpawn {
                    let echoed = frame["spawnRequestId"]?.string
                    if echoed == pending.requestId || (echoed == nil && isNew && s.cwd == pending.cwd) {
                        pendingSpawn = nil
                        spawnedSessionId = s.id
                    }
                }
            }
        case "session_updated":
            if let id = frame["sessionId"]?.string, let updates = frame["updates"]?.object {
                if updates["pendingQueues"] != nil { queues[id] = nil }
                if updates["processes"] != nil { processLists[id] = nil }
                if var s = sessions[id] { s.merge(updates); sessions[id] = s }
                else if let s = SessionInfo(json: .object(updates.merging(["id": .string(id)]) { a, _ in a })) {
                    sessions[id] = s
                }
            }
        case "session_removed":
            if let id = frame["sessionId"]?.string, var s = sessions[id] {
                s.merge(["status": "ended"])
                sessions[id] = s
            }
        case "session_archived":
            if let id = frame["sessionId"]?.string { sessions[id] = nil }
        case "session_state_reset":
            if let id = frame["sessionId"]?.string {
                transcripts[id] = TranscriptReducer()
                rawEvents[id] = nil
            }
        case "history_window":
            if let id = frame["sessionId"]?.string, let head = frame["headMaxSeq"]?.int,
               let tail = frame["tailMinSeq"]?.int, let count = frame["gapCount"]?.int {
                var r = transcripts[id] ?? TranscriptReducer()
                r.gap = count > 0 ? (head, tail, count) : nil
                transcripts[id] = r
            }
        case "history_backfill_result":
            guard let id = frame["sessionId"]?.string else { return }
            loadingEarlier.remove(id)
            for e in frame["events"]?.array ?? [] {
                if let seq = e["seq"]?.int, let ev = e["event"] { rawEvents[id, default: [:]][seq] = ev }
            }
            var gap = transcripts[id]?.gap
            if let g = gap, let from = frame["servedFrom"]?.int {
                let remaining = frame["remainingGapCount"]?.int ?? 0
                gap = remaining > 0 ? (g.headMaxSeq, min(g.tailMinSeq, from), remaining) : nil
            }
            let events = (rawEvents[id] ?? [:]).map { (seq: $0.key, event: $0.value) }
            var rebuilt = TranscriptReducer.rebuild(from: events, gap: gap)
            rebuilt.notifies = transcripts[id]?.notifies ?? []
            transcripts[id] = rebuilt
            if var goal = earlierGoal[id] {
                goal.pages += 1
                let reachedTurn = Self.userCount(rebuilt.items) > goal.users
                let enoughRows = rebuilt.items.count - goal.items >= Self.earlierMinNewItems
                if rebuilt.gap != nil, !reachedTurn, !enoughRows, goal.pages < Self.earlierMaxPages {
                    earlierGoal[id] = goal
                    requestEarlierPage(id, chunk: goal.chunk)
                } else {
                    earlierGoal[id] = nil
                }
            }
        case "event":
            guard let id = frame["sessionId"]?.string, let ev = frame["event"] else { return }
            var r = transcripts[id] ?? TranscriptReducer()
            r.apply(seq: frame["seq"]?.int, event: ev)
            transcripts[id] = r
            if let seq = frame["seq"]?.int { rawEvents[id, default: [:]][seq] = ev }
            replayed.insert(id)
        case "event_replay":
            guard let id = frame["sessionId"]?.string else { return }
            var r = transcripts[id] ?? TranscriptReducer()
            for e in frame["events"]?.array ?? [] {
                if let ev = e["event"] {
                    r.apply(seq: e["seq"]?.int, event: ev)
                    if let seq = e["seq"]?.int { rawEvents[id, default: [:]][seq] = ev }
                }
            }
            transcripts[id] = r
            replayed.insert(id)
        case "prompt_request":
            if let p = PendingPrompt(frame: frame) {
                var list = prompts[p.sessionId] ?? []
                list.removeAll { $0.promptId == p.promptId }
                list.append(p)
                prompts[p.sessionId] = list
            }
        case "prompt_dismiss", "prompt_cancel":
            if let sid = frame["sessionId"]?.string, let pid = frame["promptId"]?.string {
                prompts[sid]?.removeAll { $0.promptId == pid }
            }
        case "resume_result":
            let ours = frame["requestId"]?.string == pendingResume && pendingResume != nil
            if frame["success"]?.bool == true {
                // The resulting session is announced by `session_added` (echoing our request id);
                // only an explicit `newSessionId` is opened straight away.
                if ours, let id = frame["newSessionId"]?.string {
                    pendingResume = nil
                    spawnedSessionId = id
                }
                // e.g. FORK_DEGRADED_TO_NEW: it worked, but not quite as asked.
                if ours, frame["code"]?.string != nil, let note = frame["message"]?.string {
                    toast = Toast(text: note, isError: false)
                }
            } else {
                if ours { pendingResume = nil }
                toast = Toast(text: frame["message"]?.string ?? "Couldn't resume the session.", isError: true)
            }
        case "force_kill_result":
            let ok = frame["success"]?.bool == true
            toast = Toast(text: frame["message"]?.string ?? (ok ? "Agent stopped." : "Couldn't stop the agent."),
                          isError: !ok)
        case "retry_session_error", "archive_session_error":
            toast = Toast(text: frame["error"]?.string ?? "That didn't work.", isError: true)
        case "plugins_changed":
            Task { await refreshDisplayPrefs() }
        case "display_prefs_updated":
            if let p = DisplayPrefs(json: frame["prefs"]) { globalDisplayPrefs = p }
        case "pinned_dirs_updated":
            pinnedDirs = frame["paths"]?.array?.compactMap(\.string) ?? []
        case "workspaces_updated":
            workspaces = (frame["workspaces"]?.array ?? []).compactMap { w in
                guard let id = w["id"]?.string else { return nil }
                return Workspace(id: id, name: w["name"]?.string ?? "Workspace",
                                 folders: w["folders"]?.array?.compactMap(\.string) ?? [])
            }
        case "folder_refused":
            toast = Toast(text: "The server doesn't allow that folder.", isError: true)
        case "worktree_init_progress", "worktree_init_done", "worktree_init_failed":
            handleSetupEvent(type, frame)
        case "spawn_register_timeout":
            // pi was started but never connected back; the server stopped it.
            let cwd = frame["cwd"]?.string ?? pendingSpawn?.cwd ?? ""
            let secs = Int((frame["timeoutMs"]?.double ?? 30000) / 1000)
            let lastLine = (frame["stderrTail"]?.string ?? "")
                .split(separator: "\n").last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            let message = "pi started in \((cwd as NSString).lastPathComponent) but never connected to the dashboard "
                + "(\(secs)s), so it was stopped." + (lastLine.isEmpty ? "" : " Last output: \(lastLine)")
                + " The folder's pi setup may be slow or waiting for input — see the dashboard on your computer."
            if pendingSpawn == nil || pendingSpawn?.cwd == cwd {
                failSpawn(cwd, message, timedOutAfterMs: frame["timeoutMs"]?.double ?? 30_000)
            }
            else { toast = Toast(text: message, isError: true) }
        case "spawn_error":
            failSpawn(frame["cwd"]?.string ?? pendingSpawn?.cwd ?? lastSpawnCwd ?? "",
                      frame["message"]?.string ?? frame["error"]?.string ?? "Couldn't start a session.")
        case "spawn_result":
            if frame["success"]?.bool == false {
                failSpawn(frame["cwd"]?.string ?? pendingSpawn?.cwd ?? lastSpawnCwd ?? "",
                          frame["message"]?.string ?? "Couldn't start a session.")
            }
        case "process_list_update":
            if let sid = frame["sessionId"]?.string {
                processLists[sid] = frame["processes"]?.array?.compactMap(AgentProcess.init(json:)) ?? []
            }
        case "commands_list":
            if let sid = frame["sessionId"]?.string {
                commands[sid] = (frame["commands"]?.array ?? []).compactMap { c in
                    guard let name = c["name"]?.string else { return nil }
                    return SlashCommand(name: name.hasPrefix("/") ? String(name.dropFirst()) : name,
                                        description: c["description"]?.string, source: c["source"]?.string ?? "")
                }
            }
        case "files_list":
            if let sid = frame["sessionId"]?.string {
                let files = (frame["files"]?.array ?? []).compactMap { f -> FileSuggestion? in
                    guard let path = f["path"]?.string else { return nil }
                    return FileSuggestion(path: path, isDirectory: f["isDirectory"]?.bool ?? false)
                }
                fileSuggestions[sid] = (frame["query"]?.string ?? "", files)
            }
        case "queue_update":
            if let sid = frame["sessionId"]?.string { queues[sid] = SessionQueue(frame: frame) }
        case "notify":
            if let sid = frame["sessionId"]?.string, let text = frame["message"]?.string {
                var r = transcripts[sid] ?? TranscriptReducer()
                r.addNotify(id: frame["notifyId"]?.string ?? UUID().uuidString,
                            kind: Notice.Kind(level: frame["level"]?.string), text: text,
                            at: frame["ts"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) })
                transcripts[sid] = r
            }
        case "models_list":
            models = (frame["models"]?.array ?? []).compactMap { m in
                if let s = m.string { return s }
                guard let p = m["provider"]?.string, let i = m["id"]?.string else { return nil }
                return "\(p)/\(i)"
            }
        default:
            break
        }
    }

    private func upsertSession(_ s: SessionInfo) {
        if var existing = sessions[s.id] { existing.merge(s.raw); sessions[s.id] = existing }
        else { sessions[s.id] = s }
    }

    #if DEBUG
    /// Launch with `SIMCTL_CHILD_PI_EVENT_LOG=1` to append every received frame to
    /// `tmp/pi-events.jsonl` in the app container (long strings clipped).
    private static let debugLogHandle: FileHandle? = {
        guard ProcessInfo.processInfo.environment["PI_EVENT_LOG"] != nil else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pi-events.jsonl")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try? FileHandle(forWritingTo: url)
    }()

    private static func debugLog(_ frame: JSONValue) {
        guard let handle = debugLogHandle else { return }
        func clip(_ v: JSONValue) -> JSONValue {
            switch v {
            case .string(let s): return s.count > 160 ? .string(String(s.prefix(160)) + "…(\(s.count))") : v
            case .array(let a): return .array(a.map(clip))
            case .object(let o): return .object(o.mapValues(clip))
            default: return v
            }
        }
        handle.write(Data((clip(frame).compactText + "\n").utf8))
    }
    #endif
}
