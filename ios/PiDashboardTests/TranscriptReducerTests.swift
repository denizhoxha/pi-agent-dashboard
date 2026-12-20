import XCTest
@testable import PiDashboard

final class TranscriptReducerTests: XCTestCase {
    private func ev(_ type: String, _ data: JSONValue) -> JSONValue {
        ["eventType": .string(type), "timestamp": 1_700_000_000_000, "data": data]
    }

    func testStreamingAssistantReplacesPartial() {
        var r = TranscriptReducer()
        r.apply(seq: 1, event: ev("message_start", ["message": ["role": "user", "content": [["type": "text", "text": "hi"]]]]))
        r.apply(seq: 2, event: ev("message_update", ["message": ["role": "assistant", "content": [["type": "thinking", "thinking": "hmm"]]]]))
        r.apply(seq: 3, event: ev("message_update", ["message": ["role": "assistant", "content": [["type": "thinking", "thinking": "hmm"], ["type": "text", "text": "Hel"]]]]))
        r.apply(seq: 4, event: ev("message_end", ["message": ["role": "assistant", "content": [["type": "text", "text": "Hello"]]]]))
        XCTAssertEqual(r.items.count, 2)
        guard case .assistant(let a) = r.items[1] else { return XCTFail() }
        XCTAssertEqual(a.text, "Hello")
        XCTAssertEqual(a.thinking, "hmm")
        XCTAssertFalse(a.streaming)
    }

    func testUserMessageEndDoesNotDuplicate() {
        var r = TranscriptReducer()
        let m: JSONValue = ["message": ["role": "user", "content": "do it"]]
        r.apply(seq: 1, event: ev("message_start", m))
        r.apply(seq: 2, event: ev("message_end", m))
        XCTAssertEqual(r.items.count, 1)
    }

    func testToolLifecycleAndDedupe() {
        var r = TranscriptReducer()
        r.apply(seq: 1, event: ev("tool_execution_start", ["toolCallId": "t1", "toolName": "bash", "args": ["command": "go test"]]))
        r.apply(seq: 2, event: ev("tool_call", ["toolCallId": "t1", "toolName": "bash", "input": ["command": "go test"]]))
        r.apply(seq: 3, event: ev("tool_execution_end", ["toolCallId": "t1", "toolName": "bash",
                                                          "result": ["content": [["type": "text", "text": "ok"]]],
                                                          "isError": false, "durationMs": 2300]))
        XCTAssertEqual(r.items.count, 1)
        guard case .tool(let t) = r.items[0] else { return XCTFail() }
        XCTAssertEqual(t.summary, "go test")
        XCTAssertEqual(t.output, "ok")
        XCTAssertFalse(t.running)
        XCTAssertEqual(t.durationMs, 2300)
    }

    func testDuplicateSeqIgnored() {
        var r = TranscriptReducer()
        let e = ev("message_start", ["message": ["role": "user", "content": "x"]])
        XCTAssertTrue(r.apply(seq: 5, event: e))
        XCTAssertFalse(r.apply(seq: 5, event: e))
        XCTAssertFalse(r.apply(seq: 4, event: e))
        XCTAssertEqual(r.items.count, 1)
        XCTAssertEqual(r.lastSeq, 5)
    }
}
