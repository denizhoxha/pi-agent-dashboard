import Foundation

/// Built-in demo: a fake dashboard with a few sessions, so the app can be tried
/// (and reviewed) without a pi-dashboard server. Everything goes through the
/// same `DashboardStore.handle(_:)` path as real server frames.
@MainActor
enum DemoScript {
    static let webProject = "/Users/demo/projects/weather-app"
    static let apiProject = "/Users/demo/projects/api-server"

    private static var seq: [String: Int] = [:]

    private static func ms(_ secondsAgo: Double) -> JSONValue {
        .number((Date().timeIntervalSince1970 - secondsAgo) * 1000)
    }

    private static func session(_ id: String, cwd: String, status: String, name: String, branch: String,
                                cost: Double, context: Double, agoSeconds: Double,
                                tool: String? = nil) -> JSONValue {
        var o: [String: JSONValue] = [
            "id": .string(id), "cwd": .string(cwd), "status": .string(status), "name": .string(name),
            "model": "anthropic/claude-sonnet-4-5", "thinkingLevel": "medium", "gitBranch": .string(branch),
            "cost": .number(cost), "contextTokens": .number(context * 200_000), "contextWindow": 200_000,
            "lastActivityAt": ms(agoSeconds), "startedAt": ms(agoSeconds + 900), "tokensIn": 48_200,
            "tokensOut": 6_100, "piVersion": "demo",
        ]
        if let tool { o["currentTool"] = .string(tool) }
        return .object(o)
    }

    private static func event(_ sid: String, _ type: String, _ data: JSONValue, ago: Double = 0) -> JSONValue {
        let n = (seq[sid] ?? 0) + 1
        seq[sid] = n
        return ["type": "event", "sessionId": .string(sid), "seq": .number(Double(n)),
                "event": ["eventType": .string(type), "timestamp": ms(ago), "data": data]]
    }

    private static func user(_ sid: String, _ text: String, ago: Double = 0) -> JSONValue {
        event(sid, "message_start", ["message": ["role": "user", "content": .string(text)]], ago: ago)
    }

    private static func assistant(_ sid: String, _ text: String, thinking: String = "", final: Bool = true,
                                  ago: Double = 0) -> JSONValue {
        var content: [JSONValue] = []
        if !thinking.isEmpty { content.append(["type": "thinking", "thinking": .string(thinking)]) }
        if !text.isEmpty { content.append(["type": "text", "text": .string(text)]) }
        return event(sid, final ? "message_end" : "message_update",
                     ["message": ["role": "assistant", "content": .array(content)]], ago: ago)
    }

    private static func tool(_ sid: String, id: String, name: String, args: JSONValue, output: String,
                             ms duration: Double, ago: Double = 0, isError: Bool = false) -> [JSONValue] {
        [event(sid, "tool_execution_start", ["toolCallId": .string(id), "toolName": .string(name), "args": args], ago: ago),
         event(sid, "tool_execution_end", ["toolCallId": .string(id), "toolName": .string(name), "isError": .bool(isError),
                                           "durationMs": .number(duration),
                                           "result": ["content": [["type": "text", "text": .string(output)]]]], ago: ago)]
    }

    // MARK: - Seed

    static func seed(_ store: DashboardStore) {
        seq = [:]
        let done = "demo-dark-mode", running = "demo-flaky-test", asking = "demo-release-notes", ended = "demo-rate-limit"
        store.handle(["type": "sessions_snapshot", "sessions": [
            session(done, cwd: webProject, status: "idle", name: "Add dark mode", branch: "feature/dark-mode",
                    cost: 0.42, context: 0.18, agoSeconds: 120),
            session(running, cwd: webProject, status: "streaming", name: "Fix flaky login test", branch: "fix/login-test",
                    cost: 0.17, context: 0.09, agoSeconds: 4, tool: "bash"),
            session(asking, cwd: apiProject, status: "idle", name: "Release notes", branch: "main",
                    cost: 0.06, context: 0.05, agoSeconds: 30, tool: "ask_user"),
            session(ended, cwd: apiProject, status: "ended", name: "Rate-limit middleware", branch: "feature/rate-limit",
                    cost: 1.12, context: 0.64, agoSeconds: 7200),
        ]])
        store.handle(["type": "models_list", "models": [
            ["provider": "anthropic", "id": "claude-sonnet-4-5"], ["provider": "anthropic", "id": "claude-opus-4-1"],
            ["provider": "openai", "id": "gpt-5"]]])

        // A finished turn: read → edit → test → summary.
        var frames: [JSONValue] = [user(done, "Add a dark mode toggle to the settings screen and make sure the tests pass.", ago: 300)]
        frames += tool(done, id: "t1", name: "read", args: ["path": "src/settings/SettingsScreen.tsx"],
                       output: "export function SettingsScreen() { … }", ms: 6, ago: 290)
        frames += tool(done, id: "t2", name: "edit", args: [
            "path": "src/settings/SettingsScreen.tsx",
            "oldText": "      <UnitsPicker />\n    </Section>",
            "newText": "      <UnitsPicker />\n      <Toggle label=\"Dark mode\" value={dark} onChange={setDark} />\n    </Section>"],
                       output: "Edited src/settings/SettingsScreen.tsx", ms: 4, ago: 280)
        frames += tool(done, id: "t3", name: "edit", args: [
            "path": "src/theme.ts",
            "oldText": "export const theme = light",
            "newText": "export const theme = (dark: boolean) => (dark ? darkPalette : light)"],
                       output: "Edited src/theme.ts", ms: 3, ago: 270)
        frames += tool(done, id: "t4", name: "bash", args: ["command": "npm test"],
                       output: "PASS src/settings/SettingsScreen.test.tsx\nPASS src/theme.test.ts\n\nTests: 42 passed, 42 total\nTime: 3.8 s",
                       ms: 4100, ago: 260)
        frames.append(assistant(done, """
            Dark mode is in, and all **42 tests pass**.

            ## What changed
            - Added a **Dark mode** toggle under *Settings ▸ Display*.
            - `theme` is now a function of the user's choice, so every screen follows it.
            - The choice is saved and restored on launch.

            | File | Change |
            |---|---|
            | `SettingsScreen.tsx` | new toggle |
            | `theme.ts` | light / dark palettes |

            Want me to follow the system setting by default too?
            """, thinking: "Read the settings screen first, then wire the toggle into the theme.", ago: 250))

        // A turn still running, with live output.
        frames.append(user(running, "The login test fails about one run in five. Find out why and fix it.", ago: 60))
        frames.append(assistant(running, "I'll run the test in a loop to reproduce the failure first.", ago: 55))
        frames.append(event(running, "tool_execution_start", ["toolCallId": "r1", "toolName": "bash",
                            "args": ["command": "for i in $(seq 1 20); do npm test -- login; done"]], ago: 50))
        frames.append(event(running, "tool_execution_update", ["toolCallId": "r1", "partialResult": ["content": [
            ["type": "text", "text": "run 11: PASS\nrun 12: PASS\nrun 13: FAIL  expected token, got undefined\nrun 14: PASS\nrun 15: PASS"]]]], ago: 3))

        // Waiting on the user.
        frames.append(user(asking, "Draft the release notes for the next version.", ago: 40))
        frames.append(assistant(asking, "", thinking: "There are two candidate versions in the changelog; ask which one.", final: false, ago: 35))
        // An older finished session.
        frames.append(user(ended, "Add a rate-limit middleware to the public API.", ago: 7800))
        frames.append(assistant(ended, "Done: 100 requests per minute per key, with `429` and a `Retry-After` header.", ago: 7300))

        for f in frames { store.handle(f) }
        store.handle(["type": "prompt_request", "sessionId": .string(asking), "promptId": "demo-q1", "prompt": [
            "type": "select", "question": "Which version should the release notes cover?",
            "options": ["1.4.0 (unreleased)", "1.3.2 (patch)"]]])
        store.markDemoReplayed([done, running, asking, ended])
        // The demo shows the model's reasoning, so its thoughts are part of the tour.
        store.handle(["type": "display_prefs_updated", "prefs": ["reasoning": true]])
    }

    // MARK: - Commands

    /// Plays out a plausible reply to what the user did in the demo.
    static func respond(to message: JSONValue, in store: DashboardStore) {
        guard let type = message["type"]?.string, let sid = message["sessionId"]?.string else {
            if message["type"]?.string == "spawn_session" { spawn(message, in: store) }
            return
        }
        switch type {
        case "send_prompt":
            let text = message["text"]?.string ?? ""
            store.handle(user(sid, text))
            store.handle(["type": "session_updated", "sessionId": .string(sid),
                          "updates": ["status": "streaming", "lastActivityAt": ms(0)]])
            Task { await streamReply(to: text, sid: sid, store: store) }
        case "prompt_response":
            let answer = message["answer"]?.string ?? "nothing"
            store.handle(["type": "prompt_dismiss", "sessionId": .string(sid), "promptId": message["promptId"] ?? .null])
            store.handle(["type": "session_updated", "sessionId": .string(sid), "updates": ["currentTool": .null]])
            store.handle(assistant(sid, "Got it — release notes for **\(answer)**:\n\n- Dark mode\n- Faster sign-in\n- Rate-limited public API"))
        case "abort", "force_kill":
            store.handle(event(sid, "agent_end", [:]))
            store.handle(["type": "session_updated", "sessionId": .string(sid),
                          "updates": ["status": "idle", "currentTool": .null]])
        default:
            break
        }
    }

    /// A reply that streams the way a real agent does: reasoning, a tool call, more
    /// reasoning, then the answer word by word.
    private static func streamReply(to text: String, sid: String, store: DashboardStore) async {
        func stream(_ full: String, step: Int = 2, every: Int = 30, _ make: (String) -> JSONValue) async {
            let words = full.split(separator: " ", omittingEmptySubsequences: false)
            var shown = 0
            while shown < words.count {
                shown = min(words.count, shown + step)
                store.handle(make(words[..<shown].joined(separator: " ")))
                try? await Task.sleep(for: .milliseconds(every))
            }
        }
        try? await Task.sleep(for: .milliseconds(400))
        let plan = """
            The user wants me to look at this. Let me pick a sensible first step: read the README to see what the project is.

            Things worth checking:
            - what the app does and who it is for
            - how it is built and tested
            - whether there are open TODOs in the docs
            - which parts changed most recently

            Reading the README first is cheapest; it usually answers the first two. Then I can decide whether to look at the source or the tests next, and keep the answer short.
            """
        // Reasoning streams at a model's pace (a few seconds), like the real thing.
        await stream(plan, step: 2, every: 70) { assistant(sid, "", thinking: $0, final: false) }
        store.handle(assistant(sid, "", thinking: plan))
        let id = "d\(Int.random(in: 1000...9999))"
        store.handle(event(sid, "tool_execution_start", ["toolCallId": .string(id), "toolName": "read",
                                                         "args": ["path": "README.md"]]))
        try? await Task.sleep(for: .milliseconds(600))
        store.handle(event(sid, "tool_execution_end", ["toolCallId": .string(id), "toolName": "read",
                                                       "isError": false, "durationMs": 5,
                                                       "result": ["content": [["type": "text", "text": "# weather-app"]]]]))
        let think = "It's the weather app. In the demo nothing really runs, so I'll explain that."
        await stream(think, step: 1, every: 90) { assistant(sid, "", thinking: $0, final: false) }
        let reply = "This is the **demo**, so nothing really ran. Connected to your own pi-dashboard, " +
            "the agent would now work on:\n\n> \(text)"
        await stream(reply, step: 1, every: 35) { assistant(sid, $0, thinking: think, final: false) }
        store.handle(assistant(sid, reply, thinking: think))
        store.handle(["type": "session_updated", "sessionId": .string(sid),
                      "updates": ["status": "idle", "currentTool": .null]])
    }

    private static func spawn(_ message: JSONValue, in store: DashboardStore) {
        let id = "demo-new-\(Int.random(in: 100...999))"
        let cwd = message["cwd"]?.string ?? webProject
        Task {
            // A real pi takes a few seconds to start; the demo does too.
            // UI tests can slow this down (-PiDemoSpawnDelay <ms>) to look at the starting card.
            let args = ProcessInfo.processInfo.arguments
            let delay = args.firstIndex(of: "-PiDemoSpawnDelay").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1]) : nil } ?? 2500
            try? await Task.sleep(for: .milliseconds(delay))
            if args.contains("-PiDemoSpawnFail") {   // UI tests: the dashboard gave up on pi
                store.handle(["type": "spawn_register_timeout", "cwd": .string(cwd), "timeoutMs": 30000,
                              "stderrTail": "worktreeInit: pnpm install…"])
                return
            }
            store.handle(["type": "session_added", "spawnRequestId": message["requestId"] ?? .null,
                          "session": session(id, cwd: cwd, status: "active", name: "New session",
                                             branch: "main", cost: 0, context: 0.01, agoSeconds: 0)])
            store.markDemoReplayed([id])
        }
    }
}
