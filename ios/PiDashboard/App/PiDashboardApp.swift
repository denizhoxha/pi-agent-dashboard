import SwiftUI

@main
struct PiDashboardApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

/// Owns the list of paired servers and the live store for the selected one.
@MainActor
@Observable
final class AppModel {
    private(set) var servers: [ServerProfile] = ServerVault.load()
    private(set) var store: DashboardStore?
    var selectedServerId: String? {
        didSet {
            UserDefaults.standard.set(selectedServerId, forKey: "selectedServer")
            activateSelected()
        }
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: "selectedServer")
        selectedServerId = servers.first(where: { $0.id == saved })?.id ?? servers.first?.id
        activateSelected()
    }

    func reloadServers(select id: String? = nil) {
        servers = ServerVault.load()
        if let id { selectedServerId = id }
        else if selectedServerId == nil || !servers.contains(where: { $0.id == selectedServerId }) {
            selectedServerId = servers.first?.id
        }
    }

    func forget(_ server: ServerProfile) {
        if store?.profile.id == server.id { store?.stop(); store = nil }
        ServerVault.remove(server.id)
        reloadServers()
    }

    private func activateSelected() {
        guard let id = selectedServerId, let profile = servers.first(where: { $0.id == id }) else {
            store?.stop(); store = nil; return
        }
        if store?.profile.id == id { return }
        store?.stop()
        let s = DashboardStore(profile: profile)
        store = s
        s.start()
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let store = app.store {
                MainView(store: store)
                    .id(store.profile.id)
            } else {
                NavigationStack { PairView() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { app.store?.ensureConnected() }
        }
    }
}
