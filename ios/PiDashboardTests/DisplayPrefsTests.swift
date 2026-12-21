import XCTest
@testable import PiDashboard

@MainActor
final class DisplayPrefsTests: XCTestCase {
    private func store() -> (DashboardStore, () -> [JSONValue]) {
        let s = DashboardStore(profile: ServerProfile(id: "x", label: "p", urls: [], pinnedPublicKey: "",
                                                      pairedAt: .now, lastURL: nil))
        var sent: [JSONValue] = []
        s.outbox = { sent.append($0) }
        return (s, { sent })
    }

    func testMergeReplacesScalarsAndMergesToolCallsPerKey() {
        let global = DisplayPrefs.standard
        let eff = global.merged(with: ["reasoning": true, "toolCalls": ["bash": false], "notifyMinLevel": .null])
        XCTAssertTrue(eff.bool("reasoning"))
        XCTAssertFalse(eff.toolCall("bash"))
        XCTAssertTrue(eff.toolCall("read"))
        XCTAssertEqual(eff.notifyMinLevel, "all")
        XCTAssertEqual(global.merged(with: nil), global)
    }

    func testSessionOverrideIsSentWholeAndGlobalComesFromServer() {
        let (s, sent) = store()
        s.handle(["type": "sessions_snapshot", "sessions": [["id": "a", "cwd": "/w", "status": "idle"]]])
        s.handle(["type": "display_prefs_updated", "prefs": ["reasoning": true, "turnMetadata": false]])
        XCTAssertTrue(s.displayPrefs("a").bool("reasoning"))
        XCTAssertFalse(s.displayPrefs("a").bool("turnMetadata"))

        s.setSessionDisplayPref("a", key: "toolCalls", sub: "read", to: false)
        s.setSessionDisplayPref("a", key: "chatMotion", to: false)
        let last = sent().last
        XCTAssertEqual(last?["type"]?.string, "setSessionDisplayPrefs")
        XCTAssertEqual(last?["override"]?["toolCalls"]?["read"]?.bool, false)
        XCTAssertEqual(last?["override"]?["chatMotion"]?.bool, false)   // builds on the previous change
        XCTAssertFalse(s.displayPrefs("a").toolCall("read"))

        s.resetSessionDisplayPrefs("a")
        XCTAssertEqual(sent().last?["override"], .null)
        XCTAssertTrue(s.displayPrefs("a").toolCall("read"))
    }

    func testToolCategoriesAndNotifyFloor() {
        let p = DisplayPrefs.standard.merged(with: ["toolCalls": ["edit": false, "generic": false],
                                                    "notifyMinLevel": "warnings"])
        XCTAssertFalse(p.showsTool("write"))
        XCTAssertFalse(p.showsTool("grep"))
        XCTAssertTrue(p.showsTool("bash"))
        XCTAssertTrue(p.showsTool("ask_user"))   // never hidden
        XCTAssertFalse(p.showsNotify(.info))
        XCTAssertFalse(p.showsNotify(.success))
        XCTAssertTrue(p.showsNotify(.warning))
        XCTAssertTrue(p.showsNotify(.error))
    }

    private func edit(_ id: String, _ path: String) -> ChatItem {
        .tool(ToolCall(id: id, name: "edit", args: ["path": .string(path), "oldText": "a\nb", "newText": "a\nc\nd"],
                       output: "", isError: false, running: false, durationMs: 10, startedAt: nil))
    }

    func testRowsHonourToolSwitchesNotifyFloorAndTurnSummary() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let items: [ChatItem] = [
            .user(UserMessage(id: "u1", text: "go", imageCount: 0, timestamp: t0)),
            .tool(ToolCall(id: "b", name: "bash", args: ["command": "ls"], output: "", isError: false, running: false,
                           durationMs: 5, startedAt: nil)),
            edit("e1", "/w/src/a.go"), edit("e2", "/tmp/scratch.txt"),
            .notice(Notice(id: "notify-1", kind: .info, text: "fyi")),
            .assistant(AssistantMessage(id: "a1", text: "done", thinking: "", model: "qwen", streaming: false,
                                        errorMessage: nil, timestamp: t0.addingTimeInterval(125))),
        ]
        var prefs = DisplayPrefs.standard.merged(with: ["toolCalls": ["bash": false], "notifyMinLevel": "errors"])
        var rows = ChatRow.build(from: items, prefs: prefs, cwd: "/w")
        guard case .activity(_, let steps)? = rows.first(where: { if case .activity = $0 { return true }; return false })
        else { return XCTFail() }
        XCTAssertEqual(steps.map(\.id), ["tool-e1", "tool-e2"])            // bash hidden
        XCTAssertFalse(rows.contains { $0.id == "notify-1" })               // below the floor
        guard case .turnEnd(_, let meta, let files)? = rows.last else { return XCTFail("turn summary expected") }
        XCTAssertEqual(meta, "qwen · 2m 5s")
        XCTAssertEqual(files.map(\.path), ["/w/src/a.go"])                  // out-of-workspace left out
        XCTAssertEqual(files.first?.added, 2)

        prefs = prefs.merged(with: ["showOutOfCwdSessionDiffs": true, "turnMetadata": false])
        rows = ChatRow.build(from: items, prefs: prefs, cwd: "/w")
        guard case .turnEnd(_, let meta2, let files2)? = rows.last else { return XCTFail() }
        XCTAssertNil(meta2)
        XCTAssertEqual(files2.count, 2)

        prefs = prefs.merged(with: ["turnMetadata": false, "changeSummaryTable": false])
        XCTAssertFalse(ChatRow.build(from: items, prefs: prefs, cwd: "/w").contains {
            if case .turnEnd = $0 { return true }; return false
        })
    }

    func testPinnedFoldersShowWithoutSessionsAndAddFolderSendsPinThenWorkspace() {
        let (s, sent) = store()
        s.handle(["type": "pinned_dirs_updated", "paths": ["/w/empty"]])
        s.handle(["type": "workspaces_updated", "workspaces": [["id": "ws1", "name": "Games", "collapsed": false,
                                                                 "folders": ["/w/game"]]]])
        XCTAssertEqual(Set(s.folders(showEnded: false, search: "").map(\.cwd)), ["/w/empty", "/w/game"])
        XCTAssertTrue(s.folders(showEnded: false, search: "zzz").isEmpty)
        XCTAssertEqual(s.workspaces.first?.name, "Games")

        s.addFolders(["/w/new"], workspaceId: "ws1", trust: true)
        XCTAssertEqual(sent().map { $0["type"]?.string }, ["pin_directory", "add_folder_to_workspace"])
        XCTAssertEqual(sent()[0]["piTrust"]?.bool, true)
        XCTAssertEqual(sent()[1]["id"]?.string, "ws1")

        s.createWorkspace("  Side projects ")
        XCTAssertEqual(sent().last?["name"]?.string, "Side projects")
        s.createWorkspace("   ")
        XCTAssertEqual(sent().count, 3)
    }

    func testContextRingTiersMatchTheWebCardBar() {
        XCTAssertEqual(ContextRing.tier(0.3), 0)
        XCTAssertEqual(ContextRing.tier(0.51), 1)
        XCTAssertEqual(ContextRing.tier(0.8), 1)
        XCTAssertEqual(ContextRing.tier(0.81), 2)
    }

    /// Plugin tool-call categories: bundled Subagents ("Agent") when that plugin is enabled,
    /// plus runtime plugins' own categories and tool claims from the server.
    func testPluginToolCategoriesFromBundledAndRuntimePlugins() {
        let (s, _) = store()
        s.applyPluginCategories(
            plugins: ["plugins": [["id": "subagents", "status": ["enabled": true]], ["id": "flows", "status": ["enabled": true]]]],
            runtime: ["plugins": [["id": "ext", "toolCallCategories": [["id": "web", "label": "Web fetch", "default": false]],
                                   "claims": [["slot": "tool-renderer", "toolName": "fetch_url", "displayCategory": "web"],
                                              ["slot": "settings-section", "component": "X"]]]]])
        XCTAssertEqual(s.toolCategories.map(\.id), ["agent", "web"])
        XCTAssertEqual(s.toolCategories.map(\.label), ["Agent", "Web fetch"])

        let prefs = s.displayPrefs(nil)
        XCTAssertTrue(prefs.showsTool("Agent"))             // plugin default: on
        XCTAssertFalse(prefs.showsTool("fetch_url"))        // plugin default: off
        XCTAssertTrue(prefs.showsTool("AgentControl"))      // no category claim → "Other"
        let off = prefs.merged(with: ["toolCalls": ["agent": false, "web": true]])
        XCTAssertFalse(off.showsTool("Agent"))
        XCTAssertTrue(off.showsTool("fetch_url"))

        // Disabled plugin → no row and no mapping.
        s.applyPluginCategories(plugins: ["plugins": [["id": "subagents", "status": ["enabled": false]]]], runtime: nil)
        XCTAssertTrue(s.toolCategories.isEmpty)
        XCTAssertTrue(s.displayPrefs(nil).merged(with: ["toolCalls": ["agent": false]]).showsTool("Agent"))
    }


    /// The View options preview must visibly react to every option that changes the phone's chat.
    func testPreviewSampleReactsToEachPhoneOption() {
        func ids(_ override: JSONValue) -> [String] {
            let rows = DisplayPrefsPreview.rows(DisplayPrefs.standard.merged(with: ["reasoning": true]).merged(with: override))
            return rows.flatMap { row -> [String] in
                switch row {
                case .activity(let id, let steps): return [id] + steps.map(\.id)
                case .turnEnd(let id, let meta, let files): return [id, "meta:\(meta ?? "-")"] + files.map(\.path)
                default: return [row.id]
                }
            }
        }
        let base = ids([:])
        for change: JSONValue in [["reasoning": false], ["turnMetadata": false], ["changeSummaryTable": false],
                                  ["showOutOfCwdSessionDiffs": true], ["notifyMinLevel": "errors"],
                                  ["toolCalls": ["read": false]], ["toolCalls": ["bash": false]],
                                  ["toolCalls": ["edit": false]], ["toolCalls": ["generic": false]]] {
            XCTAssertNotEqual(ids(change), base, "preview doesn't show \(change)")
        }
    }


    /// "Remove from sidebar": a folder with live sessions can't vanish by unpinning alone (the
    /// sessions keep it listed) — it is hidden on this device until a new session starts there.
    func testRemoveFolderHidesItEvenWithLiveSessions() {
        let (s, sent) = store()
        let defaults = UserDefaults(suiteName: "hide-test-\(UUID().uuidString)")!
        s.hiddenFolderStore = defaults
        s.handle(["type": "sessions_snapshot", "sessions": [
            ["id": "a", "cwd": "/w/pf-cron-test", "status": "idle", "startedAt": 1_000_000],
            ["id": "b", "cwd": "/w/simcity", "status": "idle", "startedAt": 1_000_000]]])
        s.handle(["type": "pinned_dirs_updated", "paths": ["/w/simcity"]])

        s.removeFolder("/w/pf-cron-test")
        XCTAssertEqual(s.folders(showEnded: false, search: "").map(\.cwd), ["/w/simcity"])
        XCTAssertFalse(sent().contains { $0["type"]?.string == "unpin_directory" }, "not pinned: nothing to unpin")

        s.removeFolder("/w/simcity")
        XCTAssertTrue(s.folders(showEnded: false, search: "").isEmpty)
        XCTAssertEqual(sent().last?["type"]?.string, "unpin_directory")
        XCTAssertEqual(s.hiddenFolders, ["/w/pf-cron-test", "/w/simcity"])

        // Still found by search, and the open session's folder stays visible.
        XCTAssertEqual(s.folders(showEnded: false, search: "pf-cron").map(\.cwd), ["/w/pf-cron-test"])
        XCTAssertEqual(s.folders(showEnded: false, search: "", keeping: "a").map(\.cwd), ["/w/pf-cron-test"])

        // A session started after hiding brings the folder back.
        s.handle(["type": "session_added", "session": ["id": "c", "cwd": "/w/simcity", "status": "active",
                                                        "startedAt": .number(Date().timeIntervalSince1970 * 1000 + 5000)]])
        XCTAssertEqual(s.folders(showEnded: false, search: "").map(\.cwd), ["/w/simcity"])

        s.showFolder("/w/pf-cron-test")
        XCTAssertEqual(Set(s.folders(showEnded: false, search: "").map(\.cwd)), ["/w/simcity", "/w/pf-cron-test"])
        // Remembered on this device.
        let again = DashboardStore(profile: s.profile)
        again.hiddenFolderStore = defaults
        XCTAssertEqual(again.hiddenFolders, ["/w/simcity"])
    }


    /// "New session here" must show it is starting, and say so when pi never connects
    /// (the server's spawn_register_timeout, which used to be dropped silently).
    func testNewSessionShowsStartingAndReportsRegisterTimeout() {
        let (s, sent) = store()
        s.hiddenFolderStore = UserDefaults(suiteName: "spawn-test-\(UUID().uuidString)")!
        s.handle(["type": "pinned_dirs_updated", "paths": ["/w/new-repo"]])
        s.removeFolder("/w/new-repo")
        s.spawnSession(cwd: "/w/new-repo")
        XCTAssertEqual(sent().last?["type"]?.string, "spawn_session")
        XCTAssertEqual(s.spawningCwd, "/w/new-repo")
        XCTAssertFalse(s.hiddenFolders.contains("/w/new-repo"), "starting a session shows the folder again")
        s.handle(["type": "spawn_result", "cwd": "/w/new-repo", "success": true])
        XCTAssertEqual(s.spawningCwd, "/w/new-repo", "still waiting for pi to connect")

        s.handle(["type": "spawn_register_timeout", "cwd": "/w/new-repo", "timeoutMs": 30000,
                  "stderrTail": "worktreeInit: running pnpm install…\n"])
        XCTAssertNil(s.spawningCwd)
        let text = s.toast?.text ?? ""
        XCTAssertTrue(text.contains("new-repo") && text.contains("never connected") && text.contains("30s"), text)
        XCTAssertTrue(text.contains("pnpm install"), "shows the last line of pi's output")
        XCTAssertEqual(s.toast?.isError, true)

        // A session that does arrive clears the starting state.
        s.spawnSession(cwd: "/w/new-repo")
        let rid = sent().last?["requestId"] ?? .null
        s.handle(["type": "session_added", "spawnRequestId": rid,
                  "session": ["id": "n1", "cwd": "/w/new-repo", "status": "active"]])
        XCTAssertNil(s.spawningCwd)
        XCTAssertEqual(s.spawnedSessionId, "n1")
    }


    /// If the server never answers a start (no session, no error), the card doesn't spin forever.
    func testStartingGivesUpWithAMessageWhenNothingComesBack() async throws {
        let (s, _) = store()
        s.spawnWaitOverride = 0.2
        s.spawnSession(cwd: "/w/repo")
        XCTAssertNotNil(s.spawnStartedAt)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertNil(s.spawningCwd)
        XCTAssertTrue((s.toast?.text ?? "").contains("didn't hear back"), s.toast?.text ?? "")
    }


    /// A failed start is kept so the starting page can say why and offer Try again.
    func testFailedStartIsKeptForTheStartingPage() {
        let (s, sent) = store()
        s.spawnSession(cwd: "/w/repo")
        s.handle(["type": "spawn_register_timeout", "cwd": "/w/repo", "timeoutMs": 30000])
        XCTAssertNil(s.spawningCwd)
        XCTAssertEqual(s.spawnFailure?.cwd, "/w/repo")
        XCTAssertTrue(s.spawnFailure?.message.contains("never connected") == true)
        s.retrySpawn()
        XCTAssertNil(s.spawnFailure)
        XCTAssertEqual(s.spawningCwd, "/w/repo")
        XCTAssertEqual(sent().filter { $0["type"]?.string == "spawn_session" }.count, 2)
    }


    /// A start that timed out under a short dashboard limit can be retried with more time;
    /// at the dashboard's maximum it is a plain retry. The app's own wait outlasts the dashboard's.
    func testTimedOutStartOffersMoreTimeAndAppWaitsLongerThanDashboard() {
        let (s, _) = store()
        s.spawnSession(cwd: "/w/repo")
        s.handle(["type": "spawn_register_timeout", "cwd": "/w/repo", "timeoutMs": 30000])
        XCTAssertEqual(s.spawnFailure?.timedOutAfterMs, 30000)
        XCTAssertTrue(s.canAllowMoreStartTime)

        s.spawnSession(cwd: "/w/repo")
        s.handle(["type": "spawn_register_timeout", "cwd": "/w/repo", "timeoutMs": 120000])
        XCTAssertFalse(s.canAllowMoreStartTime, "already at the dashboard's maximum")

        s.serverStartLimitMs = 120000
        XCTAssertGreaterThan(s.appStartWaitSeconds, 120, "the app never gives up before the dashboard does")
    }

}
