import SwiftUI

/// iPhone: stack (list → chat). iPad: sidebar + detail, side by side.
struct MainView: View {
    @Bindable var store: DashboardStore
    @State private var selection: String?
    @State private var showSettings = false

    var body: some View {
        NavigationSplitView {
            SessionListView(store: store, selection: $selection, showSettings: $showSettings)
        } detail: {
            if let id = selection, store.sessions[id] != nil {
                ChatView(store: store, sessionId: id)
                    .id(id)
            } else {
                ContentUnavailableView("Pick a session",
                                       systemImage: "bubble.left.and.text.bubble.right",
                                       description: Text("\(store.liveCount) live · \(store.sessions.count) total"))
                    .background(Theme.background.ignoresSafeArea())
            }
        }
        .tint(Theme.ink)
        .sheet(isPresented: $showSettings) {
            NavigationStack { SettingsView(store: store) }
        }
    }
}
