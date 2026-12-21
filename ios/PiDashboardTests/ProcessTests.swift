import XCTest
@testable import PiDashboard

@MainActor
final class ProcessTests: XCTestCase {
    func testProcessesFromSessionAndUpdatesAndKill() {
        let store = DashboardStore(profile: ServerProfile(id: "x", label: "p", urls: [], pinnedPublicKey: "",
                                                          pairedAt: .now, lastURL: nil))
        var sent: [JSONValue] = []
        store.outbox = { sent.append($0) }
        store.handle(["type": "session_added", "session": ["id": "s", "cwd": "/w", "status": "idle",
            "processes": [["pid": 10, "pgid": 9, "command": "npm run dev", "elapsedMs": 65000]]]])
        XCTAssertEqual(store.processes("s").map(\.command), ["npm run dev"])
        store.handle(["type": "process_list_update", "sessionId": "s", "processes": [
            ["pid": 11, "pgid": 11, "command": "sleep 600", "elapsedMs": 1000, "label": "sleeper"]]])
        XCTAssertEqual(store.processes("s").map(\.pid), [11])
        XCTAssertEqual(store.processes("s").first?.label, "sleeper")
        store.killProcess("s", pgid: 11)
        XCTAssertEqual(sent.last?["type"]?.string, "kill_process")
        XCTAssertEqual(sent.last?["pgid"]?.int, 11)
        XCTAssertEqual(ProcessesView.elapsed(3_725_000), "1h 2m")
    }
}
