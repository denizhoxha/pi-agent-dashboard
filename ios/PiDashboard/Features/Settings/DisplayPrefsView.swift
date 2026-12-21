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
    @AppStorage(DisplayPrefs.foldInterimKey) private var foldInterim = true

    private var prefs: DisplayPrefs { store.displayPrefs(sessionId).folding(foldInterim) }
    private var global: DisplayPrefs { store.globalDisplayPrefs ?? .standard }
    private var override: JSONValue? { sessionId.flatMap { store.displayOverride($0) } }

    var body: some View {
        Form {
            Section {
                ForEach(DisplayPrefs.rows) { row in
                    toggle(row.label, caption: row.webOnly ? "Web dashboard only · " + row.detail : row.detail,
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
                toggle("Fold in-between messages into “Worked”",
                       caption: "Off: the model's messages stay in the conversation and only the tool calls between them are grouped. On: they fold into the Worked card, so the final answer sits right under your question.",
                       isOn: foldInterim, changed: false) { foldInterim = $0 }
            } header: { Text("On this device") }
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
        // A live sample under the options: every switch changes it right away.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DisplayPrefsPreview(prefs: prefs)
                .frame(height: previewHeight)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .background(.bar)
        }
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

    @Environment(\.horizontalSizeClass) private var sizeClass
    private var previewHeight: CGFloat { sizeClass == .regular ? 280 : 250 }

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
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(text)
                if changed {
                    Circle().fill(Theme.alert).frame(width: 7, height: 7)
                        .accessibilityLabel("Changed for this session")
                }
            }
            if let caption, !caption.isEmpty { Text(caption).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func toggle(_ text: String, caption: String? = nil, isOn: Bool, changed: Bool,
                        set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) { label(text, caption: caption, changed: changed) }
    }
}
