import SwiftUI

struct SessionListView: View {
    @Bindable var store: DashboardStore
    @Binding var selection: String?
    @Binding var showSettings: Bool
    @AppStorage("showEnded") private var showEnded = false
    @State private var search = ""
    @State private var collapsed: Set<String> = []
    @State private var addingFolder = false
    @State private var newWorkspace = false
    @State private var workspaceName = ""

    var body: some View {
        let folders = store.folders(showEnded: showEnded, search: search, keeping: selection)
        List(selection: $selection) {
            Section {
                if store.connection.isConnected {
                    SummaryStrip(live: store.liveCount, attention: store.attentionCount)
                } else {
                    ConnectionBanner(state: store.connection) { store.reconnectNow() }
                }
            }
            .plainRow(top: 0, bottom: 4)

            ForEach(folders) { folder in
                Section {
                    if store.spawningCwd == folder.cwd, let since = store.projectSetup?.startedAt ?? store.spawnStartedAt {
                        StartingSessionCard(folder: folder.name, since: since, setup: store.projectSetup?.phase)
                            .contentShape(Rectangle())
                            .onTapGesture { selection = DashboardStore.startingSelection }
                            .plainRow()
                    }
                    if !collapsed.contains(folder.cwd) {
                        ForEach(folder.sessions) { s in
                            SessionRow(session: s, pendingPrompts: store.pendingPrompts(s.id).count,
                                       selected: selection == s.id,
                                       showContext: store.displayPrefs(s.id).bool("contextUsageBar"))
                                .tag(s.id)
                                .swipeActions(edge: .trailing) {
                                    if s.status == .ended {
                                        Button("Archive", systemImage: "archivebox") { store.archive(s.id) }
                                            .tint(.gray)
                                        Button("Resume", systemImage: "play") { store.resume(s.id) }
                                            .tint(Theme.ok)
                                    }
                                }
                                .contextMenu {
                                    if s.status == .ended {
                                        Button("Resume", systemImage: "play") { store.resume(s.id) }
                                        Button("Fork into new session", systemImage: "arrow.triangle.branch") {
                                            store.resume(s.id, fork: true)
                                        }
                                        Button("Archive", systemImage: "archivebox") { store.archive(s.id) }
                                    } else {
                                        Button("Fork into new session", systemImage: "arrow.triangle.branch") {
                                            store.resume(s.id, fork: true)
                                        }
                                        Button("End session", systemImage: "stop.circle", role: .destructive) {
                                            store.endSession(s.id)
                                        }
                                    }
                                }
                        }
                        .plainRow()
                    }
                } header: {
                    FolderHeader(folder: folder, collapsed: collapsed.contains(folder.cwd),
                                 workspace: store.workspaces.first { $0.folders.contains(folder.cwd) }?.name,
                                 starting: store.spawningCwd == folder.cwd,
                                 onRemove: { withAnimation(.snappy(duration: 0.2)) { store.removeFolder(folder.cwd) } }) {
                        withAnimation(.snappy(duration: 0.2)) {
                            if collapsed.contains(folder.cwd) { collapsed.remove(folder.cwd) } else { collapsed.insert(folder.cwd) }
                        }
                    } onNewSession: {
                        store.spawnSession(cwd: folder.cwd)
                        selection = DashboardStore.startingSelection   // open the session page now
                    }
                }
            }
            if folders.isEmpty, store.connection.isConnected {
                ContentUnavailableView(showEnded ? "No sessions" : "No live sessions",
                                       systemImage: "moon.zzz",
                                       description: Text(showEnded ? "" : "Turn on “Show ended” to browse history."))
                    .plainRow()
            }
        }
        .listStyle(.plain)
        .listSectionSpacing(4)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .searchable(text: $search, prompt: "Search sessions")
        .refreshable { await store.refreshSessionsFromREST() }
        .onChange(of: store.spawnedSessionId) { _, id in
            if let id {
                selection = id
                store.consumeSpawnedSession()
            }
        }
        .navigationTitle(store.profile.displayName)
        .sheet(isPresented: $addingFolder) {
            NavigationStack { AddFolderView(store: store) }
        }
        .alert("New workspace", isPresented: $newWorkspace) {
            TextField("Name", text: $workspaceName)
            Button("Create") { store.createWorkspace(workspaceName); workspaceName = "" }
            Button("Cancel", role: .cancel) { workspaceName = "" }
        } message: {
            Text("Workspaces group folders. Add folders to it with + ▸ Add folder.")
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Add folder…", systemImage: "folder.badge.plus") { addingFolder = true }
                    Button("New workspace…", systemImage: "rectangle.stack.badge.plus") { newWorkspace = true }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add folder or workspace")
                .disabled(!store.connection.isConnected || store.isDemo)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Show ended", systemImage: "moon", isOn: $showEnded)
                    if !store.hiddenFolders.isEmpty {
                        Menu {
                            ForEach(store.hiddenFolders, id: \.self) { path in
                                Button((path as NSString).lastPathComponent, systemImage: "eye") {
                                    withAnimation(.snappy(duration: 0.2)) { store.showFolder(path) }
                                }
                            }
                        } label: {
                            Label("Hidden folders (\(store.hiddenFolders.count))", systemImage: "eye.slash")
                        }
                    }
                    Button("Reconnect", systemImage: "arrow.clockwise") { store.reconnectNow() }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                }
                .accessibilityLabel("Filter")
            }
        }
    }
}

private extension View {
    /// List row without system chrome, so rows can draw their own cards.
    func plainRow(top: CGFloat = 5, bottom: CGFloat = 5) -> some View {
        listRowInsets(EdgeInsets(top: top, leading: 16, bottom: bottom, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// "Connected" line with live / needs-attention counts.
struct SummaryStrip: View {
    let live: Int
    let attention: Int

    var body: some View {
        HStack(spacing: 8) {
            Chip(icon: "circle.fill", text: "\(live) live", tint: Theme.ok)
            if attention > 0 {
                Chip(icon: "bell.fill", text: "\(attention) need\(attention == 1 ? "s" : "") you", tint: Theme.needsYou)
            }
            Spacer()
        }
    }
}

struct FolderHeader: View {
    let folder: DashboardStore.FolderGroup
    let collapsed: Bool
    var workspace: String? = nil
    var starting = false
    var onRemove: () -> Void = {}
    let onToggle: () -> Void
    let onNewSession: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    Image(systemName: "folder").font(.footnote)
                    if let workspace { Text(workspace + " ›").font(.footnote).textCase(nil) }
                    Text(folder.name).font(.footnote.weight(.semibold)).textCase(nil)
                    if folder.needsYou { Circle().fill(Theme.needsYou).frame(width: 7, height: 7) }
                    Text("\(folder.sessions.count)").font(.footnote).monospacedDigit()
                    if starting { ProgressView().controlSize(.mini) }
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            Menu {
                Button("New session here", systemImage: "plus.bubble", action: onNewSession)
                Button("Remove from sidebar", systemImage: "eye.slash", role: .destructive, action: onRemove)
                Text(folder.cwd)
            } label: {
                Image(systemName: "plus")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Folder actions")
        }
        .padding(.horizontal, 4)
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 2, trailing: 12))
    }
}

struct ConnectionBanner: View {
    let state: DashboardStore.ConnectionState
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if case .failed = state {
                Image(systemName: "wifi.exclamationmark").foregroundStyle(Theme.working)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(state.label).font(.footnote).lineLimit(2)
            Spacer()
            Button("Retry", action: retry).font(.footnote.weight(.semibold)).tint(Theme.accent)
        }
        .padding(12)
        .card(radius: 14, fill: Theme.working.opacity(0.1), stroke: Theme.working.opacity(0.25))
    }
}

/// Shown in a folder while "New session here" is starting pi on the computer.
struct StartingSessionCard: View {
    let folder: String
    let since: Date
    var setup: ProjectSetup.Phase? = nil

    private var title: String {
        switch setup {
        case .needsApproval: "Setup needs your OK"
        case .failed: "Project setup failed"
        case .running: "Setting up project…"
        default: "Starting new session…"
        }
    }
    private var detail: String {
        switch setup {
        case .needsApproval: "\(folder) runs a setup script before its first session. Open it to allow it."
        case .failed: "Open it to see why, start anyway or try again."
        case .running: "Installing what \(folder) needs on your computer. The session starts right after."
        default: "pi is starting in \(folder) on your computer. It opens here as soon as it's ready."
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ProgressView()
                .frame(width: 36, height: 36)
                .background(Theme.working.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 6)
                    Text(since, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(Theme.working)
                }
                Text(detail)
                    .font(.subheadline).foregroundStyle(SessionRow.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .card(stroke: Theme.working.opacity(0.35))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(folder)")
        .accessibilityIdentifier("starting-session")
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}
