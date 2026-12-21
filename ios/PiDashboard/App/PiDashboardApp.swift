import UIKit
import SwiftUI

@main
struct PiDashboardApp: App {
    @State private var model = AppModel()

    init() {
        // iPad with a keyboard: list cells get UIKit's focus halo, a hard frame in the accent
        // colour around the selected session. The card's own border already shows the selection.
        UICollectionViewCell.appearance().focusEffect = nil
    }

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

    /// Showing the built-in demo instead of a paired server.
    private(set) var inDemo = false

    func startDemo() {
        store?.stop()
        inDemo = true
        let s = DashboardStore(profile: .demo)
        store = s
        s.start()
    }

    func endDemo() {
        inDemo = false
        store = nil
        activateSelected()
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: "selectedServer")
        selectedServerId = servers.first(where: { $0.id == saved })?.id ?? servers.first?.id
        activateSelected()
        #if DEBUG
        // For App Store screenshots: launch straight into the demo.
        // UI tests start from a clean sidebar.
        if ProcessInfo.processInfo.arguments.contains("-PiResetHidden") {
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("hiddenFolders.") || key.hasPrefix("setupBypass.") {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-PiDemo") { startDemo() }
        #endif
    }

    func reloadServers(select id: String? = nil) {
        servers = ServerVault.load()
        if id != nil { inDemo = false }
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
        guard !inDemo else { return }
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
