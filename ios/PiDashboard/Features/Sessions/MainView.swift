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
        .overlay(alignment: .top) {
            if let toast = store.toast {
                ToastView(toast: toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { store.dismissToast() }
                    .task(id: toast.id) {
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
            .lineLimit(3)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .card(radius: 16)
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .padding(.horizontal, 16)
            .padding(.top, 6)
    }
}
