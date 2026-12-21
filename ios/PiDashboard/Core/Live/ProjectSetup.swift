import Foundation

/// A project's first-run setup (`worktreeInit` in its `.pi/settings.json`: installing
/// packages, building), run by the dashboard before a new session starts. Running it as
/// its own step keeps it out of the session's start time limit and lets the app show it.
struct ProjectSetup: Equatable {
    enum Phase: Equatable {
        case checking
        /// The dashboard won't run a project's script until you allow it once.
        case needsApproval(command: String, hash: String)
        case running
        case failed(message: String, output: String)
    }

    let cwd: String
    var phase: Phase
    let requestId: String
    var startedAt: Date = .now
    /// The last lines the setup printed.
    var output: [String] = []

    static let shownLines = 8

    /// The dashboard sends the latest few KB of output each time; keep the last lines.
    /// Stack-trace frames (`at …`) are dropped so the error line itself stays in view.
    static func tail(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("at ") }
            .suffix(shownLines)
            .map { String($0) }
    }

    /// The dashboard's failure hint in words (its fallback is a code like
    /// `init failed (script_nonzero_exit)`).
    static func describe(failure message: String) -> String {
        guard message.hasPrefix("init failed") else { return message }
        if message.contains("spawn_error") { return "The setup script couldn't be started on your computer." }
        return "The setup script stopped with an error. Its last output is below."
    }
}

/// What the dashboard says about a folder's setup (`GET /api/git/worktree/init-status`).
struct SetupStatus: Equatable {
    var hasHook = false
    var trusted = false
    var needsInit = false

    init(hasHook: Bool = false, trusted: Bool = false, needsInit: Bool = false) {
        self.hasHook = hasHook; self.trusted = trusted; self.needsInit = needsInit
    }

    init(json: JSONValue) {
        hasHook = json["hasHook"]?.bool ?? false
        trusted = json["trusted"]?.bool ?? false
        needsInit = json["needsInit"]?.bool ?? false
    }
}

/// How a run ended (`POST /api/git/worktree/init`).
enum SetupRunResult: Equatable {
    case done
    case untrusted(command: String, hash: String)
    case failed(message: String, output: String)
    /// No answer (dropped connection, proxy time limit): wait for the live events instead.
    case unknown
}

@MainActor
protocol ProjectSetupAPI {
    func status(cwd: String) async throws -> SetupStatus
    func run(cwd: String, requestId: String, confirmHash: String?) async -> SetupRunResult
}

struct LiveProjectSetupAPI: ProjectSetupAPI {
    let client: APIClient

    func status(cwd: String) async throws -> SetupStatus {
        var c = URLComponents()
        c.queryItems = [URLQueryItem(name: "cwd", value: cwd)]
        let query = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") ?? ""
        return SetupStatus(json: try await client.get("/api/git/worktree/init-status?\(query)"))
    }

    func run(cwd: String, requestId: String, confirmHash: String?) async -> SetupRunResult {
        var body: [String: JSONValue] = ["cwd": .string(cwd), "requestId": .string(requestId)]
        if let confirmHash { body["confirmHash"] = .string(confirmHash); body["scope"] = "project" }
        guard let json = try? await client.postEnvelope("/api/git/worktree/init", body: .object(body), timeout: 900)
        else { return .unknown }
        return Self.result(json)
    }

    static func result(_ json: JSONValue) -> SetupRunResult {
        if json["success"]?.bool == true { return .done }
        switch json["code"]?.string {
        case "init_untrusted":
            let hook = json["data"]?["hook"]
            let command = hook?["run"]?["command"]?.string ?? hook?["run"]?["prompt"]?.string ?? "(the project's setup)"
            return .untrusted(command: command, hash: json["data"]?["hash"]?.string ?? "")
        case "init_failed":
            return .failed(message: json["error"]?.string ?? "The setup failed.", output: json["stderr"]?.string ?? "")
        default:
            return .failed(message: json["error"]?.string ?? "The dashboard couldn't run the setup.", output: "")
        }
    }
}

/// The demo's project setup. UI tests pick the case with `-PiDemoSetup approve|run|fail`;
/// without it, demo folders have no setup.
@MainActor
struct DemoProjectSetupAPI: ProjectSetupAPI {
    weak var store: DashboardStore?

    static var mode: String? {
        let args = ProcessInfo.processInfo.arguments
        return args.firstIndex(of: "-PiDemoSetup").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
    }
    static let command = "pnpm install && pnpm run build"
    static let hash = "demo-hook"

    func status(cwd: String) async throws -> SetupStatus {
        guard let mode = Self.mode else { return SetupStatus() }
        return SetupStatus(hasHook: true, trusted: mode != "approve", needsInit: true)
    }

    func run(cwd: String, requestId: String, confirmHash: String?) async -> SetupRunResult {
        if Self.mode == "approve", confirmHash != Self.hash { return .untrusted(command: Self.command, hash: Self.hash) }
        var log = "> \(Self.command)\n"
        for line in ["Lockfile is up to date, resolution step is skipped", "Packages: +812",
                     "Progress: resolved 812, reused 812, downloaded 0, added 812, done",
                     "node_modules/esbuild postinstall: Done", "> build", "vite v6 building for production…"] {
            try? await Task.sleep(for: .milliseconds(450))
            log += line + "\n"
            store?.handle(["type": "worktree_init_progress", "requestId": .string(requestId), "cwd": .string(cwd),
                           "line": .string(log)])
        }
        try? await Task.sleep(for: .milliseconds(450))
        if Self.mode == "fail" {
            return .failed(message: "The setup script exited with an error (exit 1).",
                           output: log + "TypeError: commander.version is not a function\n    at kb/bin/main.js:8:6")
        }
        return .done
    }
}
