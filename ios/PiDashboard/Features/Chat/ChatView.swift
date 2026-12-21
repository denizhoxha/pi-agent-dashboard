import SwiftUI

struct ChatView: View {
    @Bindable var store: DashboardStore
    let sessionId: String
    @State private var draft = ""
    @State private var delivery: DashboardStore.Delivery = .steer
    @State private var followBottom = true
    /// The user was at the latest message when the turn ended (sentinel may be off screen
    /// for a moment while the folding thought shortens the content).
    @State private var nearBottom = true
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmAbort = false
    @State private var confirmKill = false
    @State private var confirmEnd = false
    @State private var showViewOptions = false
    @AppStorage(DisplayPrefs.foldInterimKey) private var foldInterim = true
    @State private var loadTimedOut = false
    @State private var images: [PromptImage] = []
    @State private var files: [PromptFile] = []
    @State private var showProcesses = false

    private var session: SessionInfo? { store.sessions[sessionId] }
    private var transcript: TranscriptReducer { store.transcript(sessionId) }
    /// Streaming, or waiting to retry after a provider error (still stoppable).
    private var isWorking: Bool { session?.status == .streaming || transcript.retry != nil }

    var body: some View {
        let prefs = store.displayPrefs(sessionId).folding(foldInterim)
        let rows = ChatRow.build(from: transcript.timeline, prefs: prefs, cwd: session?.cwd, live: isWorking)
        let retryRow = isWorking ? nil : ChatRow.retryTarget(rows)
        // The newest turn: everything from the last user message on.
        let latestStart = rows.lastIndex { if case .item(.user) = $0 { return true }; return false } ?? 0
        let latestIds = Set(rows[latestStart...].map(\.id))
        let keepCollapsed = prefs.bool("toolGroupDefaultCollapsed")
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if transcript.items.isEmpty {
                        if store.replayed.contains(sessionId) || loadTimedOut {
                            EmptyConversation(folder: session?.folderName ?? "", path: session?.cwd ?? "") { draft = $0 }
                        } else {
                            ProgressView("Loading conversation…")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 80)
                        }
                    }
                    ForEach(rows) { row in
                        ChatRowView(row: row, showThinking: prefs.bool("reasoning"),
                                    live: isWorking && row.id == rows.last?.id,
                                    latest: latestIds.contains(row.id),
                                    expandWork: latestIds.contains(row.id) && !keepCollapsed,
                                    loadingEarlier: store.loadingEarlier.contains(sessionId),
                                    onLoadEarlier: { store.loadEarlier(sessionId) },
                                    onRetry: row.id == retryRow ? { store.retry(sessionId) } : nil,
                                    onSendAgain: { text in
                                        store.sendPrompt(text, to: sessionId, delivery: isWorking ? .followUp : .steer)
                                        followBottom = true
                                    })
                            .id(row.id)
                    }
                    if isWorking, !Self.thoughtStreaming(rows, prefs: prefs) {
                        WorkingIndicator(label: workingLabel)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { followBottom = true; nearBottom = true }
                        .onDisappear { followBottom = false }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .environment(\.displayPrefs, prefs)
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: transcript.items.last) { _, _ in
                nearBottom = followBottom
                if followBottom { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            // When a turn ends its thought folds and the content gets shorter; keep the
            // latest message on screen instead of leaving the view in empty space.
            .onChange(of: isWorking) { _, working in
                if !working, followBottom || nearBottom {
                    DispatchQueue.main.async { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            .overlay(alignment: .bottom) {
                if !followBottom, !transcript.items.isEmpty {
                    Button {
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 36, height: 36)
                            .background(Theme.surface, in: Circle())
                            .overlay(Circle().strokeBorder(Theme.stroke))
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
                    }
                    .padding(.bottom, 10)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("Scroll to latest")
                }
            }
            .animation(.snappy(duration: 0.2), value: followBottom)
        }
        .background(Theme.background.ignoresSafeArea())
        .safeAreaInset(edge: .top, spacing: 0) {
            if prefs.bool("tokenStatsBar"), let s = session, s.tokensIn + s.tokensOut > 0 {
                TokenStatsStrip(session: s)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let query = ComposerQuery.parse(draft) {
                    ComposerSuggestions(
                        query: query,
                        commands: { if case .command(let p) = query { return store.commandSuggestions(sessionId, prefix: p) }; return [] }(),
                        files: store.fileSuggestions[sessionId]?.files ?? []
                    ) { draft = ComposerQuery.complete(draft, with: $0) }
                }
                if !store.queue(sessionId).isEmpty {
                    QueueLane(queue: store.queue(sessionId),
                              onEdit: { store.editFollowUp(sessionId, index: $0, text: $1) },
                              onRemoveFollowUp: { store.removeFollowUp(sessionId, index: $0) },
                              onSendNow: { store.sendFollowUpNow(sessionId, entry: $0) },
                              onMoveToTop: { store.promoteFollowUp(sessionId, index: $0) },
                              onCancelSteer: { store.removeSteer(sessionId, id: $0) },
                              onClear: { store.clearQueue(sessionId) })
                }
                if let retry = transcript.retry {
                    RetryBanner(retry: retry)
                }
                if session?.status == .ended {
                    EndedBanner { store.resume(sessionId) } onFork: { store.resume(sessionId, fork: true) }
                }
                ForEach(store.pendingPrompts(sessionId)) { prompt in
                    PromptCard(prompt: prompt) { answer in
                        store.answer(prompt, answer: answer)
                    } onCancel: {
                        store.answer(prompt, answer: nil, cancelled: true)
                    }
                }
                Composer(text: $draft, delivery: $delivery,
                         isWorking: isWorking,
                         isEnded: session?.status == .ended,
                         model: session?.model,
                         models: store.models,
                         onPickModel: { store.setModel(sessionId, model: $0) },
                         thinkingLevel: session?.thinkingLevel,
                         onPickThinking: { store.setThinkingLevel(sessionId, level: $0) },
                         images: $images, files: $files) {
                    store.sendPrompt(PromptFile.compose(draft, files: files), to: sessionId, delivery: delivery, images: images)
                    draft = ""
                    images = []
                    files = []
                    followBottom = true   // keep the keyboard / focus so the next message can follow
                } onStop: {
                    confirmAbort = true
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .background(
                LinearGradient(colors: [Theme.background.opacity(0), Theme.background],
                               startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))
                    .ignoresSafeArea()
            )
        }
        .navigationTitle(session?.displayTitle ?? "Session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(session?.displayTitle ?? "Session").font(.subheadline.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(statusColor).frame(width: 6, height: 6)
                        Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        if store.displayPrefs(sessionId).bool("contextUsageBar"), let f = session?.contextFraction {
                            ContextRing(fraction: f).frame(width: 9, height: 9)
                            Text("\(Int(f * 100))%").font(.caption2.monospacedDigit())
                                .foregroundStyle(ContextRing.tier(f) == 2 ? Theme.danger : .secondary)
                        }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("View options…", systemImage: "slider.horizontal.3") { showViewOptions = true }
                    Button("Rename…", systemImage: "pencil") {
                        newName = session?.name ?? ""
                        renaming = true
                    }
                    let running = store.processes(sessionId).count
                    Button(running > 0 ? "Processes (\(running))" : "Processes", systemImage: "gearshape.2") {
                        showProcesses = true
                    }
                    if let s = session { lifecycleMenu(s) }
                    if let s = session {
                        Section(s.cwd) {
                            if let b = s.gitBranch { Label(b, systemImage: "arrow.triangle.branch") }
                            Text("Tokens: \(Int(s.tokensIn)) in · \(Int(s.tokensOut)) out")
                            if s.cost > 0 { Text(String(format: "Cost: $%.2f", s.cost)) }
                            if let pi = s.piVersion { Text("pi \(pi)") }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
        }
        .sheet(isPresented: $showViewOptions) {
            NavigationStack { DisplayPrefsView(store: store, sessionId: sessionId) }
                .pageSizedSheet()
        }
        .sheet(isPresented: $showProcesses) {
            ProcessesView(processes: store.processes(sessionId)) { store.killProcess(sessionId, pgid: $0.pgid) }
        }
        .alert("Rename session", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { store.rename(sessionId, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
        // Alerts, not confirmation dialogs: on iPad those become popovers anchored to the whole view.
        .alert("Stop the agent?", isPresented: $confirmAbort) {
            Button("Stop now", role: .destructive) { store.abort(sessionId) }
            Button("Stop after this turn") { store.stopAfterTurn(sessionId) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Force stop the agent?", isPresented: $confirmKill) {
            Button("Force stop", role: .destructive) { store.forceKill(sessionId) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Kills the agent process. Use this when a normal stop doesn't work.")
        }
        .alert("End this session?", isPresented: $confirmEnd) {
            Button("End session", role: .destructive) { store.endSession(sessionId) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can resume it later.")
        }
        .onAppear { store.open(sessionId: sessionId) }
        .task(id: draft) {
            // Ask for matching files while an "@" token is being typed (debounced).
            guard case .file(let q) = ComposerQuery.parse(draft) else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            store.listFiles(sessionId, query: q)
        }
        .task {
            try? await Task.sleep(for: .seconds(2.5))
            loadTimedOut = true
        }
        .onDisappear { store.close(sessionId: sessionId) }
    }

    @ViewBuilder private func lifecycleMenu(_ s: SessionInfo) -> some View {
        Section {
            switch s.status {
            case .ended:
                Button("Resume", systemImage: "play") { store.resume(sessionId) }
                Button("Fork into new session", systemImage: "arrow.triangle.branch") { store.resume(sessionId, fork: true) }
                Button("Archive", systemImage: "archivebox") { store.archive(sessionId) }
            case .streaming:
                Button("Stop after this turn", systemImage: "pause") { store.stopAfterTurn(sessionId) }
                Button("Force stop…", systemImage: "xmark.octagon", role: .destructive) { confirmKill = true }
            case .active, .idle:
                if transcript.lastTurnFailed {
                    Button("Retry", systemImage: "arrow.clockwise") { store.retry(sessionId) }
                }
                Button("Fork into new session", systemImage: "arrow.triangle.branch") { store.resume(sessionId, fork: true) }
                Button("End session…", systemImage: "stop.circle", role: .destructive) { confirmEnd = true }
            }
        }
    }

    private var workingLabel: String {
        guard let s = session else { return "Working…" }
        if s.compacting { return "Compacting context…" }
        if let t = s.currentTool, !t.isEmpty { return "Running \(t)…" }
        return "Thinking…"
    }

    private var statusColor: Color {
        guard let s = session else { return .secondary }
        if s.needsInput { return Theme.needsYou }
        switch s.status {
        case .streaming: return Theme.working
        case .active, .idle: return Theme.ok
        case .ended: return .secondary
        }
    }

    /// The last row is reasoning being written right now: it says "Thinking…" itself.
    static func thoughtStreaming(_ rows: [ChatRow], prefs: DisplayPrefs) -> Bool {
        guard prefs.bool("reasoning") else { return false }
        func live(_ item: ChatItem?) -> Bool {
            guard case .assistant(let m)? = item else { return false }
            return m.streaming && m.text.isEmpty && !m.thinking.isEmpty
        }
        switch rows.last {
        case .item(let item): return live(item)
        // Inside an open Working card (folded cards don't show it, so keep the indicator).
        case .activity(_, let steps): return live(steps.last) && !prefs.bool("toolGroupDefaultCollapsed")
        default: return false
        }
    }

    private var subtitle: String {
        guard let s = session else { return "" }
        var parts: [String] = []
        if transcript.retry != nil {
            parts.append("Retrying")
        } else {
            parts.append(s.status == .streaming ? (s.currentTool.map { "Running \($0)" } ?? "Thinking") : s.status.label)
        }
        return parts.joined(separator: " · ")
    }
}

/// Shown for a session that has no messages yet.
private struct EmptyConversation: View {
    let folder: String
    let path: String
    let onPick: (String) -> Void

    static let examples = [
        "Explain what this project does",
        "Find and fix a failing test",
        "Review the latest changes",
    ]

    var body: some View {
        VStack(spacing: 14) {
            Text("π")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 48, height: 48)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Ready for your first task").font(.title3.weight(.semibold))
                if !folder.isEmpty {
                    Text("The agent works in the **\(folder)** folder on your computer.")
                        .font(.callout).foregroundStyle(.secondary)
                    Text(path).font(.caption.monospaced()).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.head)
                }
            }
            .multilineTextAlignment(.center)
            VStack(spacing: 8) {
                Text("Type below, or start with:").font(.footnote).foregroundStyle(.secondary)
                ForEach(Self.examples, id: \.self) { example in
                    Button { onPick(example) } label: {
                        Text(example).font(.subheadline)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Theme.sunken, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Puts this text in the message box")
                }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 90)
        .accessibilityIdentifier("empty-conversation")
    }
}

/// Sits above the composer of an ended session.
private struct EndedBanner: View {
    let onResume: () -> Void
    let onFork: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "moon.fill").foregroundStyle(.secondary)
            Text("This session has ended").font(.subheadline)
            Spacer(minLength: 4)
            Menu {
                Button("Resume", systemImage: "play", action: onResume)
                Button("Fork into new session", systemImage: "arrow.triangle.branch", action: onFork)
            } label: {
                Text("Resume").font(.subheadline.weight(.semibold))
            } primaryAction: {
                onResume()
            }
            .tint(Theme.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .card(radius: 16)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }
}

/// "Token stats bar": tokens in / out and cost for the session.
private struct TokenStatsStrip: View {
    let session: SessionInfo

    var body: some View {
        HStack(spacing: 12) {
            Text("\(Self.short(session.tokensIn)) in · \(Self.short(session.tokensOut)) out"
                 + (session.cost > 0 ? String(format: " · $%.2f", session.cost) : ""))
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.stroke))
        .padding(.top, 4)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        // A solid band: the conversation scrolls underneath it instead of showing through.
        .background(Theme.background)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Tokens used by this session: \(Self.short(session.tokensIn)) in, \(Self.short(session.tokensOut)) out" + (session.cost > 0 ? String(format: ", cost $%.2f", session.cost) : ""))
        .accessibilityIdentifier("token-stats")
    }

    static func short(_ n: Double) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", n / 1_000_000) : n >= 1000 ? String(format: "%.1fk", n / 1000) : "\(Int(n))"
    }
}

extension View {
    /// iPad: a page-sized sheet, so a long options list and its preview both fit.
    @ViewBuilder func pageSizedSheet() -> some View {
        if #available(iOS 18.0, *) { presentationSizing(.page) } else { self }
    }
}
