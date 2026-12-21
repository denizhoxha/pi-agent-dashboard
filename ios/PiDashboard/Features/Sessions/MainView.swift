import SwiftUI

/// iPhone: stack (list → chat). iPad: sidebar + detail, side by side.
struct MainView: View {
    @Bindable var store: DashboardStore
    @State private var selection: String?
    /// Last open session, restored after relaunch (survives force-quit, unlike scene storage).
    @AppStorage("selectedSession") private var savedSelection: String?
    @State private var showSettings = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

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
        .tint(Theme.accent)
        .onAppear {
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-PiOpen"), i + 1 < args.count { selection = args[i + 1]; return }
            #endif
            if selection == nil, horizontalSizeClass == .regular { selection = savedSelection }
        }
        .onChange(of: selection) { _, id in savedSelection = id }
        .overlay(alignment: .top) {
            if let toast = store.toast {
                ToastView(toast: toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { store.dismissToast() }
                    .task(id: toast.id) {
                        // Errors stay until tapped (they often need reading); notices fade.
                        guard !toast.isError else { return }
                        try? await Task.sleep(for: .seconds(4))
                        if store.toast == toast { store.dismissToast() }
                    }
            }
        }
        .animation(.snappy(duration: 0.25), value: store.toast)
        .sheet(isPresented: $showSettings) {
            NavigationStack { SettingsView(store: store) }
        }
    }
}

struct ToastView: View {
    let toast: DashboardStore.Toast

    var body: some View {
        Label(toast.text, systemImage: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(toast.isError ? Theme.danger : Theme.ink)
            .lineLimit(toast.isError ? 8 : 3)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .card(radius: 16)
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .padding(.horizontal, 16)
            .padding(.top, 6)
    }
}
