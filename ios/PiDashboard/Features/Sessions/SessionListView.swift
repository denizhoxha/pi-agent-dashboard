import SwiftUI

struct SessionListView: View {
    @Bindable var store: DashboardStore
    @Binding var selection: String?
    @Binding var showSettings: Bool
    @AppStorage("showEnded") private var showEnded = false
    @State private var search = ""
    @State private var collapsed: Set<String> = []

    var body: some View {
        let folders = store.folders(showEnded: showEnded, search: search)
        List(selection: $selection) {
            if !store.connection.isConnected {
                ConnectionBanner(state: store.connection) { store.reconnectNow() }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            ForEach(folders) { folder in
                Section {
                    if !collapsed.contains(folder.cwd) {
                        ForEach(folder.sessions) { s in
                            SessionRow(session: s, pendingPrompts: store.pendingPrompts(s.id).count)
                                .tag(s.id)
                        }
                    }
                } header: {
                    FolderHeader(folder: folder, collapsed: collapsed.contains(folder.cwd)) {
                        if collapsed.contains(folder.cwd) { collapsed.remove(folder.cwd) } else { collapsed.insert(folder.cwd) }
                    } onNewSession: {
                        store.spawnSession(cwd: folder.cwd)
                    }
                }
            }
            if folders.isEmpty, store.connection.isConnected {
                ContentUnavailableView(showEnded ? "No sessions" : "No live sessions",
                                       systemImage: "moon.zzz",
                                       description: Text(showEnded ? "" : "Turn on “Show ended” to browse history."))
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $search, prompt: "Sessions or folders")
        .refreshable { await store.refreshSessionsFromREST() }
        .navigationTitle(store.profile.label)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Show ended", isOn: $showEnded)
                    Button("Reconnect", systemImage: "arrow.clockwise") { store.reconnectNow() }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
            }
            ToolbarItem(placement: .status) {
                StatusPill(state: store.connection, live: store.liveCount)
            }
        }
    }
}

struct FolderHeader: View {
    let folder: DashboardStore.FolderGroup
    let collapsed: Bool
    let onToggle: () -> Void
    let onNewSession: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .font(.caption2.bold())
                    Image(systemName: "folder.fill").foregroundStyle(.secondary)
                    Text(folder.name).font(.subheadline.bold()).textCase(nil).foregroundStyle(.primary)
                    if folder.needsYou { Circle().fill(.purple).frame(width: 7, height: 7) }
                    if folder.liveCount > 0 {
                        Text("\(folder.liveCount)").font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(.yellow.opacity(0.25), in: Capsule())
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Menu {
                Button("New session here", systemImage: "plus.bubble", action: onNewSession)
                Text(folder.cwd)
            } label: {
                Image(systemName: "ellipsis").padding(.horizontal, 4)
            }
        }
    }
}

struct StatusPill: View {
    let state: DashboardStore.ConnectionState
    let live: Int

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(state.isConnected ? Color.green : Color.orange).frame(width: 8, height: 8)
            Text(state.isConnected ? "\(live) live" : state.label).font(.caption).lineLimit(1)
        }
    }
}

struct ConnectionBanner: View {
    let state: DashboardStore.ConnectionState
    let retry: () -> Void

    var body: some View {
        HStack {
            if case .failed = state {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else {
                ProgressView()
            }
            Text(state.label).font(.footnote).lineLimit(2)
            Spacer()
            Button("Retry", action: retry).font(.footnote.bold())
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal)
        .padding(.vertical, 4)
    }
}
