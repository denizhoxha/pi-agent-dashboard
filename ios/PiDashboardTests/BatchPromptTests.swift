import XCTest
@testable import PiDashboard

@MainActor
final class BatchPromptTests: XCTestCase {
    func testBatchPromptParsesQuestionsAndEncodesAnswersInOrder() throws {
        let frame: JSONValue = ["type": "prompt_request", "sessionId": "s", "promptId": "p",
            "prompt": ["type": "batch", "question": "Setup", "metadata": ["questions": [
                ["method": "confirm", "title": "Proceed?"],
                ["method": "select", "title": "Colour", "options": ["red", "green"], "allowOther": true],
                ["method": "multiselect", "title": "Days", "options": [["label": "Mon"], ["label": "Tue"]]],
                ["method": "input", "title": "Name", "placeholder": "you"],
            ]]]]
        let p = try XCTUnwrap(PendingPrompt(frame: frame))
        XCTAssertEqual(p.type, "batch")
        XCTAssertEqual(p.questions.map(\.method), ["confirm", "select", "multiselect", "input"])
        XCTAssertEqual(p.questions[2].options, ["Mon", "Tue"])
        XCTAssertTrue(p.questions[1].allowOther)
        let encoded = PendingPrompt.encode(batch: [.confirmed(true), .value("green"), .values(["Tue"]), .value("Ada")])
        let decoded = try JSONDecoder().decode(JSONValue.self, from: Data(encoded.utf8))
        XCTAssertEqual(decoded, [["confirmed": true], ["value": "green"], ["values": ["Tue"]], ["value": "Ada"]])
    }

    func testNotifyAddsOneLevelledNoticeToTheSession() {
        let store = DashboardStore(profile: ServerProfile(id: "x", label: "p", urls: [], pinnedPublicKey: "",
                                                          pairedAt: .now, lastURL: nil))
        let frame: JSONValue = ["type": "notify", "sessionId": "s", "notifyId": "n1", "message": "Tests failed", "level": "warning"]
        store.handle(frame)
        store.handle(frame)
        let items = store.transcript("s").timeline
        XCTAssertEqual(items.count, 1)
        guard case .notice(let n) = items[0] else { return XCTFail() }
        XCTAssertEqual(n.kind, .warning)
        XCTAssertEqual(n.text, "Tests failed")
    }
}
