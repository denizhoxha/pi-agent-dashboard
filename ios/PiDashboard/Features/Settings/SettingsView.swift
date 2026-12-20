import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let store: DashboardStore
    @State private var confirmForget: ServerProfile?

    var body: some View {
        @Bindable var app = app
        Form {
            Section("Servers") {
                Picker("Active server", selection: $app.selectedServerId) {
                    ForEach(app.servers) { s in Text(s.label).tag(Optional(s.id)) }
                }
                NavigationLink("Pair another server") { PairView() }
            }
            Section("Connection") {
                LabeledContent("Status", value: store.connection.label)
                if let url = store.profile.lastURL { LabeledContent("Address", value: url) }
                LabeledContent("Identity") {
                    Text(store.profile.id).font(.caption2.monospaced()).lineLimit(1).truncationMode(.middle)
                }
                LabeledContent("Paired", value: store.profile.pairedAt.formatted(date: .abbreviated, time: .shortened))
                Button("Reconnect") { store.reconnectNow() }
            }
            Section {
                Button("Forget this server", role: .destructive) { confirmForget = store.profile }
            } footer: {
                Text("Also revoke the device on the dashboard under Settings ▸ Security ▸ Paired Devices.")
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                Link("pi-agent-dashboard on GitHub", destination: URL(string: "https://github.com/BlackBeltTechnology/pi-agent-dashboard")!)
            }
        }
        .navigationTitle("Settings")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .confirmationDialog("Forget \(confirmForget?.label ?? "")?", isPresented: Binding(
            get: { confirmForget != nil }, set: { if !$0 { confirmForget = nil } }), titleVisibility: .visible) {
            Button("Forget", role: .destructive) {
                if let s = confirmForget { app.forget(s) }
                dismiss()
            }
        }
    }
}
