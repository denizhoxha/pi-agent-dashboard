import SwiftUI

struct ChatView: View {
    @Bindable var store: DashboardStore
    let sessionId: String
    @State private var draft = ""
    @State private var delivery: DashboardStore.Delivery = .steer
    @State private var followBottom = true
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmAbort = false
    @AppStorage("showThinking") private var showThinking = true
    @AppStorage("showTools") private var showTools = true
    @FocusState private var composerFocused: Bool

    private var session: SessionInfo? { store.sessions[sessionId] }
    private var transcript: TranscriptReducer { store.transcript(sessionId) }

    var body: some View {
        let items = transcript.items.filter { item in
            if case .tool = item { return showTools }
            return true
        }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if items.isEmpty {
                        ProgressView("Loading conversation…")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    }
                    ForEach(items) { item in
                        ChatItemView(item: item, showThinking: showThinking)
                            .id(item.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { followBottom = true }
                        .onDisappear { followBottom = false }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: transcript.items.last) { _, _ in
                if followBottom { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !followBottom {
                    Button {
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down.circle.fill").font(.title)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .padding()
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                ForEach(store.pendingPrompts(sessionId)) { prompt in
                    PromptCard(prompt: prompt) { answer in
                        store.answer(prompt, answer: answer)
                    } onCancel: {
                        store.answer(prompt, answer: nil, cancelled: true)
                    }
                }
                Composer(text: $draft, delivery: $delivery, focused: $composerFocused,
                         isWorking: session?.status == .streaming,
                         isEnded: session?.status == .ended) {
                    store.sendPrompt(draft, to: sessionId, delivery: delivery)
                    draft = ""
                    followBottom = true
                } onStop: {
                    confirmAbort = true
                }
            }
            .background(.bar)
        }
        .navigationTitle(session?.displayTitle ?? "Session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(session?.displayTitle ?? "Session").font(.subheadline.bold()).lineLimit(1)
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Show thinking", isOn: $showThinking)
                    Toggle("Show tool calls", isOn: $showTools)
                    Button("Rename…", systemImage: "pencil") {
                        newName = session?.name ?? ""
                        renaming = true
                    }
                    if !store.models.isEmpty {
                        Menu("Model") {
                            ForEach(store.models, id: \.self) { m in
                                Button(m) { store.setModel(sessionId, model: m) }
                            }
                        }
                    }
                    if let s = session {
                        Section(s.cwd) {
                            Text("Tokens: \(Int(s.tokensIn)) in · \(Int(s.tokensOut)) out")
                            if let pi = s.piVersion { Text("pi \(pi)") }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("Rename session", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { store.rename(sessionId, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Stop the agent?", isPresented: $confirmAbort, titleVisibility: .visible) {
            Button("Stop now", role: .destructive) { store.abort(sessionId) }
        }
        .onAppear { store.open(sessionId: sessionId) }
        .onDisappear { store.close(sessionId: sessionId) }
    }

    private var subtitle: String {
        guard let s = session else { return "" }
        var parts: [String] = []
        parts.append(s.status == .streaming ? (s.currentTool.map { "Running \($0)" } ?? "Thinking") : s.status.label)
        if let m = s.model { parts.append(SessionRow.shortModel(m)) }
        if s.cost > 0 { parts.append(String(format: "$%.2f", s.cost)) }
        if let f = s.contextFraction { parts.append("\(Int(f * 100))% ctx") }
        return parts.joined(separator: " · ")
    }
}
