import XCTest
@testable import PiDashboard

/// "New session here" runs the folder's first-run setup as its own step before starting pi.
@MainActor
final class ProjectSetupTests: XCTestCase {
    final class FakeSetup: ProjectSetupAPI {
        var status = SetupStatus()
        var statusFails = false
        var results: [SetupRunResult] = []
        var runs: [String?] = []            // confirmHash of each run
        var hold = false                    // keep a run going until released
        var release: CheckedContinuation<Void, Never>?

        func status(cwd: String) async throws -> SetupStatus {
            if statusFails { throw APIError.badResponse(404) }
            return status
        }
        func run(cwd: String, requestId: String, confirmHash: String?) async -> SetupRunResult {
            runs.append(confirmHash)
            if hold { await withCheckedContinuation { release = $0 } }
            return results.isEmpty ? .done : results.removeFirst()
        }
    }

    private func store(_ api: FakeSetup) -> (DashboardStore, () -> [JSONValue]) {
        let s = DashboardStore(profile: ServerProfile(id: "setup-\(UUID().uuidString)", label: "p", urls: [],
                                                      pinnedPublicKey: "", pairedAt: .now, lastURL: nil))
        s.hiddenFolderStore = UserDefaults(suiteName: "setup-test-\(UUID().uuidString)")!
        s.setupAPI = api
        var sent: [JSONValue] = []
        s.outbox = { sent.append($0) }
        return (s, { sent })
    }

    private func settle() async { for _ in 0..<20 { await Task.yield() } }
    private func spawns(_ sent: [JSONValue]) -> Int { sent.filter { $0["type"]?.string == "spawn_session" }.count }

    func testFolderWithoutSetupStartsAtOnce() async {
        let api = FakeSetup()
        let (s, sent) = store(api)
        s.spawnSession(cwd: "/w/plain")
        XCTAssertEqual(s.spawningCwd, "/w/plain", "shows starting while it checks")
        await settle()
        XCTAssertNil(s.projectSetup)
        XCTAssertEqual(spawns(sent()), 1)
        XCTAssertTrue(api.runs.isEmpty)
    }

    func testAlreadySetUpFolderStartsAtOnce() async {
        let api = FakeSetup()
        api.status = SetupStatus(hasHook: true, trusted: true, needsInit: false)
        let (s, sent) = store(api)
        s.spawnSession(cwd: "/w/ready")
        await settle()
        XCTAssertEqual(spawns(sent()), 1)
        XCTAssertTrue(api.runs.isEmpty)
    }

    func testDashboardThatCannotAnswerNeverBlocksAStart() async {
        let api = FakeSetup()
        api.statusFails = true
        let (s, sent) = store(api)
        s.spawnSession(cwd: "/w/old-server")
        await settle()
        XCTAssertEqual(spawns(sent()), 1)
    }

    func testSetupRunsFirstShowsItsOutputThenStartsPi() async {
        let api = FakeSetup()
        api.status = SetupStatus(hasHook: true, trusted: true, needsInit: true)
        api.hold = true
        let (s, sent) = store(api)
        s.spawnSession(cwd: "/w/repo")
        await settle()
        XCTAssertEqual(s.projectSetup?.phase, .running)
        XCTAssertEqual(spawns(sent()), 0, "pi waits for the setup")
        XCTAssertEqual(sent().last?["type"]?.string, "worktree_init_subscribe")
        XCTAssertEqual(s.spawningCwd, "/w/repo")

        let rid = s.projectSetup?.requestId ?? ""
        s.handle(["type": "worktree_init_progress", "requestId": .string(rid), "cwd": "/w/repo",
                  "line": "> pnpm install\nPackages: +812\n\nProgress: resolved 812\n"])
        XCTAssertEqual(s.projectSetup?.output, ["> pnpm install", "Packages: +812", "Progress: resolved 812"])

        api.release?.resume()
        await settle()
        XCTAssertNil(s.projectSetup)
        XCTAssertEqual(spawns(sent()), 1)
        XCTAssertTrue(sent().contains { $0["type"]?.string == "worktree_init_unsubscribe" })
    }

    func testUnapprovedSetupAsksFirstThenRunsWithTheApproval() async {
        let api = FakeSetup()
        api.status = SetupStatus(hasHook: true, trusted: false)
        api.results = [.untrusted(command: "pnpm install", hash: "h1"), .done]
        let (s, sent) = store(api)
        s.spawnSession(cwd: "/w/new")
        await settle()
        XCTAssertEqual(s.projectSetup?.phase, .needsApproval(command: "pnpm install", hash: "h1"))
        XCTAssertEqual(spawns(sent()), 0)

        s.approveSetup()
        await settle()
        XCTAssertEqual(api.runs, [nil, "h1"], "the approval is sent with the run")
        XCTAssertNil(s.projectSetup)
        XCTAssertEqual(spawns(sent()), 1)
    }

    func testStartWithoutSetupSkipsIt() async {
        let api = FakeSetup()
        api.status = SetupStatus(hasHook: true, trusted: false)
        api.results = [.untrusted(command: "make", hash: "h")]
        let (s, sent) = store(api)
        s.spawnSession(cwd: "/w/new")
        await settle()
        s.startWithoutSetup()
        XCTAssertNil(s.projectSetup)
        XCTAssertEqual(spawns(sent()), 1)
    }

    /// A broken setup (e.g. an optional last step) must not lock you out of the folder.
    func testFailedSetupCanBeStartedPastAndIsRememberedForTheFolder() async {
        let api = FakeSetup()
        api.status = SetupStatus(hasHook: true, trusted: true, needsInit: true)
        api.results = [.failed(message: "exit 1", output: "> kb index\nTypeError: commander.version is not a function\n")]
        let (s, sent) = store(api)
        s.spawnSession(cwd: "/w/repo")
        await settle()
        XCTAssertEqual(s.projectSetup?.phase, .failed(message: "exit 1",
                                                      output: "> kb index\nTypeError: commander.version is not a function\n"))
        XCTAssertEqual(s.projectSetup?.output.last, "TypeError: commander.version is not a function")
        XCTAssertEqual(spawns(sent()), 0)

        s.startWithoutSetup()
        XCTAssertEqual(spawns(sent()), 1)

        // Next time it still runs the setup, and on the same failure starts anyway and says so.
        api.results = [.failed(message: "exit 1", output: "")]
        s.spawnSession(cwd: "/w/repo")
        await settle()
        XCTAssertNil(s.projectSetup)
        XCTAssertEqual(spawns(sent()), 2)
        XCTAssertTrue((s.toast?.text ?? "").contains("started the session anyway"), s.toast?.text ?? "")

        // Another folder is not affected.
        api.results = [.failed(message: "exit 1", output: "")]
        s.spawnSession(cwd: "/w/other")
        await settle()
        if case .failed = s.projectSetup?.phase {} else { XCTFail("other folders still stop on a failed setup") }
    }

    /// A long setup can outlive the request (a proxy's time limit): the live events finish it.
    func testLiveEventsFinishASetupWhoseRequestDropped() async {
        let api = FakeSetup()
        api.status = SetupStatus(hasHook: true, trusted: true, needsInit: true)
        api.results = [.unknown]
        let (s, sent) = store(api)
        s.spawnSession(cwd: "/w/repo")
        await settle()
        XCTAssertEqual(s.projectSetup?.phase, .running, "keeps waiting")
        s.handle(["type": "worktree_init_done", "requestId": "", "cwd": "/private/w/repo", "durationMs": 31000])
        XCTAssertEqual(spawns(sent()), 1)

        api.results = [.unknown]
        s.spawnSession(cwd: "/w/repo2")
        await settle()
        s.handle(["type": "worktree_init_failed", "requestId": "", "cwd": "/w/repo2", "code": "script_nonzero_exit",
                  "message": "pnpm install failed", "stderr": "ERR_PNPM_FETCH_404\n"])
        XCTAssertEqual(s.projectSetup?.phase, .failed(message: "pnpm install failed", output: "ERR_PNPM_FETCH_404\n"))
    }

    func testBackLeavesTheSetupWithoutStarting() async {
        let api = FakeSetup()
        api.status = SetupStatus(hasHook: true, trusted: false)
        api.results = [.untrusted(command: "make", hash: "h")]
        let (s, sent) = store(api)
        s.spawnSession(cwd: "/w/new")
        await settle()
        s.cancelSetup()
        XCTAssertNil(s.projectSetup)
        XCTAssertNil(s.spawningCwd)
        XCTAssertEqual(spawns(sent()), 0)
    }

    func testFailureTextKeepsTheErrorLineAndIsReadable() {
        let out = "> kb index\nkb/bin/main.js:8\n    .version(conf.version)\nTypeError: commander.version is not a function\n"
            + "    at Object.<anonymous> (main.js:8:6)\n    at Module._compile (node:internal/modules/cjs/loader:1968:14)\n"
            + "Node.js v26.15.1\n"
        XCTAssertEqual(ProjectSetup.tail(out).suffix(2), ["TypeError: commander.version is not a function", "Node.js v26.15.1"])
        XCTAssertEqual(ProjectSetup.describe(failure: "init failed (script_nonzero_exit)"),
                       "The setup script stopped with an error. Its last output is below.")
        XCTAssertEqual(ProjectSetup.describe(failure: "pnpm not found on PATH"), "pnpm not found on PATH")
    }

    func testRunResultParsing() {
        XCTAssertEqual(LiveProjectSetupAPI.result(["success": true, "data": ["ran": true]]), .done)
        XCTAssertEqual(LiveProjectSetupAPI.result(["success": false, "code": "init_untrusted",
                                                   "data": ["hook": ["run": ["type": "script", "command": "pnpm i"]],
                                                            "hash": "abc"]]),
                       .untrusted(command: "pnpm i", hash: "abc"))
        XCTAssertEqual(LiveProjectSetupAPI.result(["success": false, "code": "init_failed", "error": "boom", "stderr": "x"]),
                       .failed(message: "boom", output: "x"))
    }
}
