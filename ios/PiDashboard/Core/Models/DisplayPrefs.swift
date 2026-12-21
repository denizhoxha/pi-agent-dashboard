import Foundation

/// The chat view options the web dashboard keeps on the server
/// (`packages/shared/src/display-prefs.ts`). Global prefs come from
/// `GET /api/preferences/display` / `display_prefs_updated`; a session may hold a
/// sparse `displayPrefsOverride`. Effective = global (or the `standard` preset) + override.
struct DisplayPrefs: Equatable, Sendable {
    /// Every key, kept as JSON so unknown/plugin keys round-trip untouched.
    var values: [String: JSONValue]
    /// Plugin tools → their `toolCalls` category (manifest `displayCategory`), and each
    /// plugin category's default when nothing is stored. Filled in by the store.
    var pluginToolCategory: [String: String] = [:]
    var pluginCategoryDefaults: [String: Bool] = [:]
    /// This device only (the web has no such option): fold the model's in-between messages
    /// into the "Worked" card so the final answer sits right under the question.
    var foldInterim = true
    static let foldInterimKey = "foldInterimMessages"
    func folding(_ fold: Bool) -> DisplayPrefs { var p = self; p.foldInterim = fold; return p }

    /// The web client's fallback when the server has no global prefs yet.
    static let standard = DisplayPrefs(values: [
        "tokenStatsBar": true, "contextUsageBar": true, "reasoning": false, "toolResults": true,
        "turnMetadata": true, "debugTools": false,
        "toolCalls": ["read": true, "bash": true, "edit": true, "generic": true],
        "reasoningAutoCollapseMs": 30000, "keepReasoningOpenUntilTurnEnds": false,
        "toolGroupDefaultCollapsed": false, "changeSummaryTable": true, "reserveProcessLineAtIdle": false,
        "showOutOfCwdSessionDiffs": false, "notifyMinLevel": "all", "reasoningInlineFlow": false,
        "chatMotion": true, "dockSurfaceAutoHide": true,
        "customEventGroups": ["memory": false, "search": true, "goals": true, "other": true],
    ])

    init(values: [String: JSONValue]) { self.values = values }
    init?(json: JSONValue?) {
        guard let obj = json?.object else { return nil }
        values = Self.standard.values.merging(obj) { _, new in new }
    }

    var json: JSONValue { .object(values) }

    func bool(_ key: String) -> Bool { values[key]?.bool ?? Self.standard.values[key]?.bool ?? false }
    /// `resolveToolCallPref`: stored value, else the plugin's default, else on.
    func toolCall(_ category: String) -> Bool {
        values["toolCalls"]?[category]?.bool ?? pluginCategoryDefaults[category] ?? true
    }
    func eventGroup(_ id: String, default d: Bool) -> Bool { values["customEventGroups"]?[id]?.bool ?? d }
    var notifyMinLevel: String {
        let v = values["notifyMinLevel"]?.string ?? "all"
        return Self.notifyLevels.contains { $0.id == v } ? v : "all"
    }

    /// `mergeDisplayPrefs`: scalars replace, `toolCalls` / `customEventGroups` merge per key.
    func merged(with override: JSONValue?) -> DisplayPrefs {
        guard let o = override?.object else { return self }
        var out = values
        for (k, v) in o {
            if k == "toolCalls" || k == "customEventGroups", let inner = v.object {
                var base = out[k]?.object ?? [:]
                for (ik, iv) in inner where iv.bool != nil { base[ik] = iv }
                out[k] = .object(base)
            } else if v != .null {
                out[k] = v
            }
        }
        var merged = self
        merged.values = out
        return merged
    }

    /// Deep-merge one change into a sparse override (what the web menu sends).
    static func override(_ current: JSONValue?, setting key: String, sub: String? = nil, to value: JSONValue) -> JSONValue {
        var o = current?.object ?? [:]
        if let sub {
            var inner = o[key]?.object ?? [:]
            inner[sub] = value
            o[key] = .object(inner)
        } else {
            o[key] = value
        }
        return .object(o)
    }

    // MARK: - What the phone does with them

    /// Which `toolCalls` switch governs a tool (`toolCallPrefKey`); nil = never hidden.
    static func toolCategory(_ name: String) -> String? {
        switch name.lowercased() {
        case "ask_user": nil
        case "read", "bash": name.lowercased()
        case "edit", "write": "edit"
        default: "generic"
        }
    }

    func showsTool(_ name: String) -> Bool {
        guard let core = Self.toolCategory(name) else { return true }
        return toolCall(pluginToolCategory[name] ?? core)
    }

    /// `isNotifyRowVisible`: info 0 < success 1 < warning 2 < error 3 against the floor.
    func showsNotify(_ kind: Notice.Kind) -> Bool {
        let rank: Int
        switch kind {
        case .success: rank = 1
        case .warning: rank = 2
        case .error: rank = 3
        default: rank = 0
        }
        let floor = ["all": 0, "success": 1, "warnings": 2, "errors": 3][notifyMinLevel] ?? 0
        return rank >= floor
    }

    // MARK: - The menu, in the web's order

    struct Row: Identifiable {
        let key: String
        let label: String
        /// One line on what the option shows or hides.
        var detail = ""
        /// Shown under rows that only change the web dashboard.
        var webOnly = false
        var id: String { key }
    }

    static let rows: [Row] = [
        Row(key: "tokenStatsBar", label: "Token stats bar", detail: "The session's tokens (in / out) and cost under its title."),
        Row(key: "contextUsageBar", label: "Context usage bar", detail: "The context ring and percentage in the header and session list."),
        Row(key: "reasoning", label: "Reasoning blocks", detail: "The model's thoughts (\u{201C}Thought\u{201D}) in the conversation."),
        Row(key: "keepReasoningOpenUntilTurnEnds", label: "Keep reasoning open until turn ends", detail: "Keeps the live thought open while the answer is being written; it folds when done."),
        Row(key: "reasoningInlineFlow", label: "Inline reasoning flow", detail: "An opened thought shows in full instead of a scrolling box."),
        Row(key: "chatMotion", label: "Fluid chat motion", detail: "Animates opening and closing sections."),
        Row(key: "toolGroupDefaultCollapsed", label: "Keep tool groups collapsed", detail: "Starts every \u{201C}Worked\u{201D} card folded, even for the newest turn."),
        Row(key: "toolResults", label: "Tool result bodies", detail: "Live output under a running command."),
        Row(key: "turnMetadata", label: "Turn metadata", detail: "Model and duration under each answer."),
        Row(key: "changeSummaryTable", label: "Per-turn change summary", detail: "The files a turn changed, with lines added and removed."),
        Row(key: "showOutOfCwdSessionDiffs", label: "Show out-of-workspace diffs", detail: "Also lists changed files outside the project folder."),
        Row(key: "reserveProcessLineAtIdle", label: "Reserve process line at idle", detail: "Keeps the process line on web session cards when idle.", webOnly: true),
        Row(key: "debugTools", label: "Debug events", detail: "Raw debug events in the web chat.", webOnly: true),
    ]

    static let notifyLevels: [(id: String, label: String)] = [
        ("all", "All"), ("success", "Outcomes and problems"), ("warnings", "Problems only"), ("errors", "Failures only"),
    ]

    static let toolRows: [(id: String, label: String)] = [
        ("read", "Read"), ("bash", "Bash"), ("edit", "Edit / Write"), ("generic", "Other"),
    ]

    struct EventGroup: Identifiable, Hashable { let id: String; let label: String; let isOn: Bool }
    static let defaultEventGroups: [EventGroup] = [
        .init(id: "memory", label: "Memory telemetry", isOn: false),
        .init(id: "search", label: "Web search results", isOn: true),
        .init(id: "goals", label: "Goals", isOn: true),
        .init(id: "other", label: "Other extension entries", isOn: true),
    ]
}

import SwiftUI

private struct DisplayPrefsKey: EnvironmentKey {
    static let defaultValue = DisplayPrefs.standard
}

extension EnvironmentValues {
    /// The effective view options of the session being shown.
    var displayPrefs: DisplayPrefs {
        get { self[DisplayPrefsKey.self] }
        set { self[DisplayPrefsKey.self] = newValue }
    }
}

/// "Fluid chat motion": animate only when the option is on (and Reduce Motion is off).
func withChatMotion(_ prefs: DisplayPrefs, _ animation: Animation = .snappy(duration: 0.25), _ body: () -> Void) {
    if prefs.bool("chatMotion") && !UIAccessibility.isReduceMotionEnabled { withAnimation(animation, body) } else { body() }
}
