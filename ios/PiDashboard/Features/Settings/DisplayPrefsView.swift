import SwiftUI

/// The web dashboard's "View options", same rows and order. Session scope writes a
/// per-session override (Reset / Set as global like the web menu); global scope edits
/// the defaults every client uses.
struct DisplayPrefsView: View {
    let store: DashboardStore
    /// nil = global defaults.
    let sessionId: String?
    @Environment(\.dismiss) private var dismiss
    @State private var savingGlobal = false

    private var prefs: DisplayPrefs { store.displayPrefs(sessionId) }
    private var global: DisplayPrefs { store.globalDisplayPrefs ?? .standard }
    private var override: JSONValue? { sessionId.flatMap { store.displayOverride($0) } }

    var body: some View {
        Form {
            Section {
                ForEach(DisplayPrefs.rows) { row in
                    toggle(row.label, caption: row.webOnly ? "Web dashboard only" : nil,
                           isOn: prefs.bool(row.key), changed: differs(row.key)) { set(row.key, to: .bool($0)) }
                }
                Picker(selection: Binding(get: { prefs.notifyMinLevel }, set: { set("notifyMinLevel", to: .string($0)) })) {
                    ForEach(DisplayPrefs.notifyLevels, id: \.id) { Text($0.label).tag($0.id) }
                } label: {
                    label("Notifications", changed: differs("notifyMinLevel"))
                }
            } footer: {
                if sessionId == nil {
                    Text("Shared with the web dashboard. A session can override these from its ⋯ menu.")
                }
            }
            Section {
                ForEach(store.eventGroups) { g in
                    toggle(g.label, caption: "Web dashboard only",
                           isOn: prefs.eventGroup(g.id, default: g.isOn),
                           changed: differs("customEventGroups", sub: g.id)) { set("customEventGroups", sub: g.id, to: .bool($0)) }
                }
            } header: { Text("Custom event groups") }
            Section {
                ForEach(toolRows, id: \.id) { t in
                    toggle(t.label, isOn: prefs.toolCall(t.id), changed: differs("toolCalls", sub: t.id)) {
                        set("toolCalls", sub: t.id, to: .bool($0))
                    }
                }
            } header: { Text("Tool calls") }
            if let sessionId {
                Section {
                    Button("Reset to global") { store.resetSessionDisplayPrefs(sessionId) }
                        .disabled(override == nil)
                    Button {
                        savingGlobal = true
                        Task {
                            await store.makeSessionDisplayPrefsGlobal(sessionId)
                            savingGlobal = false
                        }
                    } label: {
                        HStack { Text("Set as global"); if savingGlobal { Spacer(); ProgressView() } }
                    }
                    .disabled(override == nil || savingGlobal)
                } footer: {
                    Text(override == nil ? "Using the global options." :
                         "\(changedCount) changed for this session. Set as global to use them everywhere.")
                }
            }
        }
        .tint(Theme.accent)
        .disabled(savingGlobal)
        .navigationTitle(sessionId == nil ? "Chat display" : "View options")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if sessionId != nil {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    /// Read, Bash, Edit / Write, then plugin categories, then Other (the web's order).
    private var toolRows: [(id: String, label: String)] {
        let core = DisplayPrefs.toolRows
        let plugins: [(id: String, label: String)] = store.toolCategories.map { ($0.id, $0.label) }
        return Array(core[..<(core.count - 1)]) + plugins + [core[core.count - 1]]
    }

    private func set(_ key: String, sub: String? = nil, to value: JSONValue) {
        if let sessionId { store.setSessionDisplayPref(sessionId, key: key, sub: sub, to: value) }
        else { store.setGlobalDisplayPref(key: key, sub: sub, to: value) }
    }

    /// Session scope: this option is overridden and differs from global (the web's amber dot).
    private func differs(_ key: String, sub: String? = nil) -> Bool {
        guard let o = override else { return false }
        let mine = sub.map { o[key]?[$0] } ?? o[key]
        guard let mine, mine != .null else { return false }
        let theirs = sub.map { global.values[key]?[$0] } ?? global.values[key]
        return mine != theirs
    }

    private var changedCount: Int {
        var n = DisplayPrefs.rows.filter { differs($0.key) }.count + (differs("notifyMinLevel") ? 1 : 0)
        n += toolRows.filter { differs("toolCalls", sub: $0.id) }.count
        n += store.eventGroups.filter { differs("customEventGroups", sub: $0.id) }.count
        return n
    }

    private func label(_ text: String, caption: String? = nil, changed: Bool) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
            }
            if changed {
                Circle().fill(Theme.alert).frame(width: 7, height: 7)
                    .accessibilityLabel("Changed for this session")
            }
        }
    }

    private func toggle(_ text: String, caption: String? = nil, isOn: Bool, changed: Bool,
                        set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) { label(text, caption: caption, changed: changed) }
    }
}
