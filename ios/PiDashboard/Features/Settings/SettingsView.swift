import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let store: DashboardStore
    @State private var confirmForget: ServerProfile?
    @AppStorage("showThinking") private var showThinking = true
    @AppStorage("showTools") private var showTools = true

    var body: some View {
        @Bindable var app = app
        Form {
            if store.isDemo {
                Section {
                    Button("Leave the demo") { app.endDemo(); dismiss() }
                    NavigationLink("Pair a server") { PairView() }
                } footer: {
                    Text("You're looking at sample sessions. Nothing here runs on a real computer.")
                }
            } else {
            Section("Servers") {
                Picker("Active server", selection: $app.selectedServerId) {
                    ForEach(app.servers) { s in Text(s.displayName).tag(Optional(s.id)) }
                }
                NavigationLink("Pair another server") { PairView() }
            }
            Section("Connection") {
                LabeledContent("Status", value: store.connection.label)
                if let url = store.profile.lastURL { LabeledContent("Address", value: url) }
                LabeledContent("Identity") {
                    Text(store.profile.id).font(.caption2.monospaced()).lineLimit(1).truncationMode(.middle)
                }
                LabeledContent("This device", value: store.profile.label)
                LabeledContent("Paired", value: store.profile.pairedAt.formatted(date: .abbreviated, time: .shortened))
                Button("Reconnect") { store.reconnectNow() }
            }
            Section("Conversation") {
                Toggle("Show thinking", systemImage: "sparkle", isOn: $showThinking)
                Toggle("Show tool calls", systemImage: "square.stack.3d.up", isOn: $showTools)
            }
            .tint(Theme.ok)
            Section {
                Button("Forget this server", role: .destructive) { confirmForget = store.profile }
            } footer: {
                Text("Also revoke the device on the dashboard under Settings ▸ Security ▸ Paired Devices.")
            }
            }
            Section {
                NavigationLink { AboutView() } label: { Label("About Pi Mobile", systemImage: "info.circle") }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .tint(Theme.ink)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .confirmationDialog("Forget \(confirmForget?.displayName ?? "")?", isPresented: Binding(
            get: { confirmForget != nil }, set: { if !$0 { confirmForget = nil } }), titleVisibility: .visible) {
            Button("Forget", role: .destructive) {
                if let s = confirmForget { app.forget(s) }
                dismiss()
            }
        }
    }
}
