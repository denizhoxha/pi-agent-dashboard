import XCTest
@testable import PiDashboard

@MainActor
final class QueueTests: XCTestCase {
    func testQueueUpdateAndActions() {
        let store = DashboardStore(profile: ServerProfile(id: "x", label: "p", urls: [], pinnedPublicKey: "",
                                                          pairedAt: .now, lastURL: nil))
        var sent: [JSONValue] = []
        store.outbox = { sent.append($0) }
        store.handle(["type": "queue_update", "sessionId": "s",
                      "steering": [["id": "st1", "text": "go left", "imageCount": 0], "legacy string"],
                      "followUp": [["text": "then test", "imageCount": 1], ["text": "then push", "imageCount": 0]]])
        let q = store.queue("s")
        XCTAssertEqual(q.count, 4)
        XCTAssertEqual(q.steering.map(\.steerId), ["st1", nil])
        XCTAssertEqual(q.followUp.map(\.text), ["then test", "then push"])
        XCTAssertEqual(q.followUp[0].imageCount, 1)

        store.editFollowUp("s", index: 1, text: " then deploy ")
        store.editFollowUp("s", index: 0, text: "   ")          // empty edit = remove
        store.promoteFollowUp("s", index: 0)
        store.removeSteer("s", id: "st1")
        store.clearQueue("s")
        XCTAssertEqual(sent.map { $0["type"]?.string }, ["edit_followup_entry", "remove_followup_entry",
            "promote_followup_entry", "remove_steering_entry", "clear_followup_entries", "clear_steering_entries"])
        XCTAssertEqual(sent[0]["text"]?.string, "then deploy")
        XCTAssertEqual(sent[0]["index"]?.int, 1)
        XCTAssertEqual(sent[4]["indices"]?.string, "all")

        store.handle(["type": "queue_update", "sessionId": "s", "steering": [], "followUp": []])
        XCTAssertTrue(store.queue("s").isEmpty)
    }

    func testQueueFromSessionPendingQueues() {
        let store = DashboardStore(profile: ServerProfile(id: "x", label: "p", urls: [], pinnedPublicKey: "",
                                                          pairedAt: .now, lastURL: nil))
        store.handle(["type": "session_added", "session": ["id": "s", "cwd": "/w", "status": "streaming"]])
        store.handle(["type": "session_updated", "sessionId": "s", "updates": ["pendingQueues": [
            "followUp": [["imageCount": 0, "text": "after this"]], "steering": []]]])
        XCTAssertEqual(store.queue("s").followUp.map(\.text), ["after this"])
        store.handle(["type": "session_updated", "sessionId": "s", "updates": ["pendingQueues": [
            "followUp": [], "steering": []]]])
        XCTAssertTrue(store.queue("s").isEmpty)
    }

    func testSendNowRemovesTheEntryAndSteersItsText() {
        let store = DashboardStore(profile: ServerProfile(id: "x", label: "p", urls: [], pinnedPublicKey: "",
                                                          pairedAt: .now, lastURL: nil))
        var sent: [JSONValue] = []
        store.outbox = { sent.append($0) }
        store.sendFollowUpNow("s", entry: QueuedMessage(steerId: nil, index: 2, text: "do it now", imageCount: 0))
        XCTAssertEqual(sent.map { $0["type"]?.string }, ["remove_followup_entry", "send_prompt"])
        XCTAssertEqual(sent[0]["index"]?.int, 2)
        XCTAssertEqual(sent[1]["delivery"]?.string, "steer")
        XCTAssertEqual(sent[1]["text"]?.string, "do it now")
    }
}
