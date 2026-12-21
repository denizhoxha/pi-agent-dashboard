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
    private var pendingSpawn: (requestId: String, cwd: String)?

    private var live: LiveConnection?
    private var subscribed: Set<String> = []
    private var viewing: String?
    private var retryAttempt = 0
    private var retryTask: Task<Void, Never>?
    private var wantsConnection = false

    init(profile: ServerProfile) {
        self.profile = profile
    }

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
    func folders(showEnded: Bool, search: String) -> [FolderGroup] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let visible = sessions.values.filter { s in
            !s.hidden && !s.archived && (showEnded || s.isLive || s.unread)
                && (q.isEmpty || s.displayTitle.lowercased().contains(q) || s.cwd.lowercased().contains(q))
        }
        let grouped = Dictionary(grouping: visible, by: \.cwd)
        return grouped.map { cwd, list in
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
            if let v = viewing { live?.send(["type": "session_view", "sessionId": .string(v)]) }
            live?.send(["type": "request_models"])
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
        live?.send(["type": "session_view", "sessionId": .string(sessionId)])
    }

    func close(sessionId: String) {
        if viewing == sessionId {
            viewing = nil
            live?.send(["type": "session_unview", "sessionId": .string(sessionId)])
        }
    }

    private func sendSubscribe(_ id: String) {
        var msg: [String: JSONValue] = ["type": "subscribe", "sessionId": .string(id)]
        if let seq = transcripts[id]?.lastSeq, seq > 0 { msg["lastSeq"] = .number(Double(seq)) }
        live?.send(.object(msg))
    }

    // MARK: - Actions

    enum Delivery: String { case steer, followUp }

    func sendPrompt(_ text: String, to sessionId: String, delivery: Delivery = .followUp) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        live?.send(["type": "send_prompt", "sessionId": .string(sessionId), "text": .string(trimmed),
                    "delivery": .string(delivery.rawValue)])
    }

    func abort(_ sessionId: String) {
        live?.send(["type": "abort", "sessionId": .string(sessionId)])
    }

    func answer(_ prompt: PendingPrompt, answer: String?, cancelled: Bool = false) {
        var msg: [String: JSONValue] = [
            "type": "prompt_response", "sessionId": .string(prompt.sessionId),
            "promptId": .string(prompt.promptId), "source": "dashboard-default",
        ]
        if cancelled { msg["cancelled"] = true } else if let answer { msg["answer"] = .string(answer) }
        live?.send(.object(msg))
        prompts[prompt.sessionId]?.removeAll { $0.promptId == prompt.promptId }
    }

    func rename(_ sessionId: String, to name: String) {
        live?.send(["type": "rename_session", "sessionId": .string(sessionId), "name": .string(name)])
    }

    func setModel(_ sessionId: String, model: String) {
        let parts = model.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        live?.send(["type": "set_model", "sessionId": .string(sessionId),
                    "provider": .string(parts[0]), "modelId": .string(parts[1])])
    }

    func consumeSpawnedSession() { spawnedSessionId = nil }

    func spawnSession(cwd: String) {
        let requestId = UUID().uuidString
        pendingSpawn = (requestId, cwd)
        live?.send(["type": "spawn_session", "cwd": .string(cwd), "requestId": .string(requestId)])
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
                if let pending = pendingSpawn {
                    let echoed = frame["spawnRequestId"]?.string
                    if echoed == pending.requestId || (echoed == nil && isNew && s.cwd == pending.cwd) {
                        pendingSpawn = nil
                        spawnedSessionId = s.id
                    }
                }
            }
        case "session_updated":
            if let id = frame["sessionId"]?.string, let updates = frame["updates"]?.object {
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
            if let id = frame["sessionId"]?.string { transcripts[id] = TranscriptReducer() }
        case "event":
            guard let id = frame["sessionId"]?.string, let ev = frame["event"] else { return }
            var r = transcripts[id] ?? TranscriptReducer()
            r.apply(seq: frame["seq"]?.int, event: ev)
            transcripts[id] = r
            replayed.insert(id)
        case "event_replay":
            guard let id = frame["sessionId"]?.string else { return }
            var r = transcripts[id] ?? TranscriptReducer()
            for e in frame["events"]?.array ?? [] {
                if let ev = e["event"] { r.apply(seq: e["seq"]?.int, event: ev) }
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
