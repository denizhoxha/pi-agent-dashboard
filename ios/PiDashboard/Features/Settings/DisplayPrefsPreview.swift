import SwiftUI

/// A small sample conversation drawn with the real chat rows and the options being
/// edited, so each switch shows exactly what it turns on or off.
struct DisplayPrefsPreview: View {
    let prefs: DisplayPrefs

    /// Two turns: a finished one (answer, thoughts, tools of every kind, an extension
    /// notice, an edit outside the workspace) and one still running a command.
    static let cwd = "/Users/you/weather-app"
    static let sample: [ChatItem] = {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func tool(_ id: String, _ name: String, _ args: JSONValue, output: String = "", running: Bool = false,
                  ms: Double? = 40) -> ChatItem {
            .tool(ToolCall(id: id, name: name, args: args, output: output, isError: false, running: running,
                           durationMs: running ? nil : ms, startedAt: running ? .now.addingTimeInterval(-3) : nil))
        }
        func note(_ id: String, _ text: String, thinking: String = "", final: Bool = false, at: Double = 0,
                  streaming: Bool = false) -> ChatItem {
            .assistant(AssistantMessage(id: id, text: text, thinking: thinking, model: final ? "claude-sonnet-4-5" : nil,
                                        streaming: streaming, errorMessage: nil, timestamp: t0.addingTimeInterval(at)))
        }
        return [
            .user(UserMessage(id: "p-u1", text: "Add a dark mode toggle", imageCount: 0, timestamp: t0)),
            note("p-a0", "", thinking: "The theme lives in theme.ts; settings need a switch."),
            tool("p-r", "read", ["path": .string("\(cwd)/src/theme.ts")]),
            note("p-a1", "Adding the toggle and a palette."),
            tool("p-e", "edit", ["path": .string("\(cwd)/src/theme.ts"), "oldText": "light", "newText": "light\ndark"]),
            tool("p-x", "edit", ["path": "/tmp/notes.md", "oldText": "", "newText": "todo"]),
            tool("p-g", "grep", ["pattern": "theme"]),
            tool("p-b", "bash", ["command": "npm test"], ms: 4100),
            note("p-f", "Dark mode is in and all **42 tests pass**.", final: true, at: 52),
            .notice(Notice(id: "notify-preview", kind: .info, text: "Formatter ran on 2 files")),
            .user(UserMessage(id: "p-u2", text: "Run the slow tests too", imageCount: 0, timestamp: t0.addingTimeInterval(60))),
            note("p-a2", "", thinking: "Running the integration suite."),
            tool("p-run", "bash", ["command": "npm run test:slow"], output: "✓ login\n✓ settings\n… running checkout", running: true),
        ]
    }()

    static func rows(_ prefs: DisplayPrefs) -> [ChatRow] {
        ChatRow.build(from: sample, prefs: prefs, cwd: cwd, live: true)
    }

    var body: some View {
        let rows = Self.rows(prefs)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("PREVIEW").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if prefs.bool("contextUsageBar") {
                    ContextRing(fraction: 0.42).frame(width: 10, height: 10)
                    Text("42%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                if prefs.bool("tokenStatsBar") {
                    Text("48.2k in · 6.1k out · $0.42").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Theme.sunken, in: Capsule())
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(rows) { row in
                        ChatRowView(row: row, showThinking: prefs.bool("reasoning"),
                                    live: row.id == rows.last?.id, latest: true,
                                    expandWork: !prefs.bool("toolGroupDefaultCollapsed"))
                    }
                }
                .padding(.bottom, 6)
                // Rows keep their own open/closed state; rebuild them when an option changes it.
                .id(Self.layoutKey(prefs))
            }
            .scrollDisabled(false)
            .environment(\.displayPrefs, prefs)
            .allowsHitTesting(true)
        }
        .font(.subheadline)
        .padding(12)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.stroke))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview of the chat with these options")
    }

    static func layoutKey(_ p: DisplayPrefs) -> String {
        ["toolGroupDefaultCollapsed", "keepReasoningOpenUntilTurnEnds", "reasoningInlineFlow", "reasoning"]
            .map { p.bool($0) ? "1" : "0" }.joined()
    }
}
