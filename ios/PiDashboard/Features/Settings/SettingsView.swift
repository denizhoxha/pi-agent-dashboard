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
                ThemePicker()
            } header: {
                Text("Theme")
            } footer: {
                Text("Also changes the app icon on your Home Screen.")
            }
            Section {
                NavigationLink { AboutView() } label: { Label("About Pi Mobile", systemImage: "info.circle") }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .tint(Theme.accent)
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

/// Row of theme swatches; tapping one switches the theme and the app icon.
struct ThemePicker: View {
    private let store = ThemeStore.shared

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTheme.allCases) { t in
                Button { store.select(t) } label: {
                    VStack(spacing: 6) {
                        Text("π")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(t.palette.onAccent)
                            .frame(width: 44, height: 44)
                            .background(t.palette.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(store.theme == t ? t.palette.accent : .clear, lineWidth: 2)
                                    .padding(-4)
                            }
                        Text(t.name)
                            .font(.caption2.weight(store.theme == t ? .semibold : .regular))
                            .foregroundStyle(store.theme == t ? Theme.ink : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(t.name) theme")
                .accessibilityAddTraits(store.theme == t ? .isSelected : [])
            }
        }
        .padding(.vertical, 8)
    }
}
