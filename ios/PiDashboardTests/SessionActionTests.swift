import XCTest
@testable import PiDashboard

@MainActor
final class SessionActionTests: XCTestCase {
    private func makeStore() -> (DashboardStore, () -> [JSONValue]) {
        let store = DashboardStore(profile: ServerProfile(id: "sha256:x", label: "phone", urls: ["https://h.example"],
                                                          pinnedPublicKey: "", pairedAt: .now, lastURL: nil))
        var sent: [JSONValue] = []
        store.outbox = { sent.append($0) }
        return (store, { sent })
    }

    func testLifecycleCommandsMatchTheProtocol() {
        let (store, sent) = makeStore()
        store.resume("s1")
        store.resume("s1", fork: true)
        store.archive("s1")
        store.retry("s1")
        store.stopAfterTurn("s1")
        store.forceKill("s1")
        store.endSession("s1")
        let frames = sent()
        XCTAssertEqual(frames.map { $0["type"]?.string },
                       ["resume_session", "resume_session", "archive_session", "retry_session",
                        "stop_after_turn", "force_kill", "shutdown"])
        XCTAssertEqual(frames[0]["mode"]?.string, "continue")
        XCTAssertEqual(frames[1]["mode"]?.string, "fork")
        XCTAssertTrue(frames.allSatisfy { $0["sessionId"]?.string == "s1" })
        XCTAssertNotNil(frames[0]["requestId"]?.string)
    }

    func testResumeResultOpensTheResultingSession() {
        let (store, sent) = makeStore()
        store.resume("old", fork: true)
        let requestId = sent()[0]["requestId"]!
        store.handle(["type": "resume_result", "sessionId": "old", "success": true, "message": "ok",
                      "requestId": requestId, "newSessionId": "new"])
        XCTAssertEqual(store.spawnedSessionId, "new")
        XCTAssertNil(store.toast)
    }

    func testForkIsOpenedWhenItsSessionIsAnnounced() {
        let (store, sent) = makeStore()
        store.resume("old", fork: true)
        let requestId = sent()[0]["requestId"]!
        store.handle(["type": "resume_result", "sessionId": "old", "success": true, "requestId": requestId,
                      "code": "FORK_DEGRADED_TO_NEW", "message": "Started a fresh session"])
        XCTAssertNil(store.spawnedSessionId, "the source session must not be mistaken for the fork")
        XCTAssertEqual(store.toast?.text, "Started a fresh session")
        XCTAssertEqual(store.toast?.isError, false)
        store.handle(["type": "session_added", "session": ["id": "forked", "cwd": "/w", "status": "active"],
                      "spawnRequestId": requestId])
        XCTAssertEqual(store.spawnedSessionId, "forked")
    }

    func testSomeoneElsesResumeDoesNotStealFocus() {
        let (store, _) = makeStore()
        store.handle(["type": "resume_result", "sessionId": "old", "success": true, "message": "ok",
                      "requestId": "other", "newSessionId": "new"])
        XCTAssertNil(store.spawnedSessionId)
    }

    func testFailuresSurfaceAsToasts() {
        let (store, _) = makeStore()
        store.handle(["type": "resume_result", "sessionId": "old", "success": false, "message": "no such session"])
        XCTAssertEqual(store.toast?.text, "no such session")
        XCTAssertEqual(store.toast?.isError, true)
        store.handle(["type": "force_kill_result", "sessionId": "s", "success": true])
        XCTAssertEqual(store.toast?.isError, false)
        store.handle(["type": "archive_session_error", "sessionId": "s", "error": "still running"])
        XCTAssertEqual(store.toast?.text, "still running")
    }

    func testLastTurnFailedDrivesRetry() {
        var r = TranscriptReducer()
        let ev: (String, JSONValue) -> JSONValue = { ["eventType": .string($0), "timestamp": 1, "data": $1] }
        r.apply(seq: 1, event: ev("message_start", ["message": ["role": "user", "content": "go"]]))
        XCTAssertFalse(r.lastTurnFailed)
        r.apply(seq: 2, event: ev("message_end", ["message": ["role": "assistant", "content": [], "stopReason": "error",
                                                              "errorMessage": "model overloaded"]]))
        XCTAssertTrue(r.lastTurnFailed)
        r.apply(seq: 3, event: ev("message_start", ["message": ["role": "user", "content": "again"]]))
        XCTAssertFalse(r.lastTurnFailed)
    }

    func testOpenSessionStaysListedAfterItEnds() {
        let (store, _) = makeStore()
        store.handle(["type": "session_added", "session": ["id": "a", "cwd": "/w", "status": "ended"]])
        XCTAssertTrue(store.folders(showEnded: false, search: "").isEmpty)
        XCTAssertEqual(store.folders(showEnded: false, search: "", keeping: "a").first?.sessions.map(\.id), ["a"])
    }
}
