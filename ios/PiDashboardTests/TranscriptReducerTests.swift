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

    /// The server announces a tool call before the assistant message that
    /// requested it has ended; the late `message_end` must not add a second copy.
    func testMessageEndAfterToolCallDoesNotDuplicateAssistant() {
        var r = TranscriptReducer()
        let partial: JSONValue = ["message": ["role": "assistant", "content": [["type": "text", "text": "Let me check"]]]]
        let full: JSONValue = ["message": ["role": "assistant", "content": [
            ["type": "text", "text": "Let me check"], ["type": "toolCall", "id": "t1", "name": "bash"]]]]
        r.apply(seq: 1, event: ev("message_start", partial))
        r.apply(seq: 2, event: ev("message_update", partial))
        r.apply(seq: 3, event: ev("tool_call", ["toolCallId": "t1", "toolName": "bash", "input": ["command": "ls"]]))
        r.apply(seq: 4, event: ev("message_end", full))
        r.apply(seq: 5, event: ev("tool_execution_end", ["toolCallId": "t1", "toolName": "bash", "isError": false]))
        XCTAssertEqual(r.items.map(\.id), ["a1", "tool-t1"])
        guard case .assistant(let a) = r.items[0] else { return XCTFail() }
        XCTAssertFalse(a.streaming)

        // A genuinely new assistant message after the tool still gets its own row.
        r.apply(seq: 6, event: ev("message_start", ["message": ["role": "assistant", "content": [["type": "text", "text": "Done"]]]]))
        XCTAssertEqual(r.items.count, 3)
    }

    /// A snapshot of the message that was just closed must update it, not add a copy.
    func testRepeatedSnapshotOfClosedAssistantDoesNotDuplicate() {
        var r = TranscriptReducer()
        let partial: JSONValue = ["message": ["role": "assistant", "content": [["type": "text", "text": "All do"]]]]
        let full: JSONValue = ["message": ["role": "assistant", "content": [["type": "text", "text": "All done"]]]]
        r.apply(seq: 1, event: ev("message_start", partial))
        r.apply(seq: 2, event: ev("message_end", full))
        r.apply(seq: 3, event: ev("message_end", full))
        r.apply(seq: 4, event: ev("message_start", full))
        r.apply(seq: 5, event: ev("message_end", full))
        XCTAssertEqual(r.items.count, 1)
        guard case .assistant(let a) = r.items[0] else { return XCTFail() }
        XCTAssertEqual(a.text, "All done")
        XCTAssertFalse(a.streaming)

        // Different text right after is a new message.
        r.apply(seq: 6, event: ev("message_start", ["message": ["role": "assistant", "content": [["type": "text", "text": "Next"]]]]))
        XCTAssertEqual(r.items.count, 2)
    }

    /// Compacted history (the head of a long session) carries only whole messages:
    /// tool calls live as `toolCall` blocks in the assistant message and their output
    /// in a `toolResult` message — no tool_execution events.
    func testToolCallsAreRebuiltFromCompactedMessages() {
        func e(_ type: String, _ message: JSONValue) -> JSONValue {
            ["eventType": .string(type), "timestamp": 1_700_000_000_000, "data": ["message": message]]
        }
        var r = TranscriptReducer()
        let assistant: JSONValue = ["role": "assistant", "content": [
            ["type": "text", "text": "Let me read it."],
            ["type": "toolCall", "id": "c1", "name": "read", "arguments": ["path": "docs/a.md"]]]]
        r.apply(seq: 1, event: e("message_start", assistant))
        r.apply(seq: 2, event: e("message_end", assistant))
        let result: JSONValue = ["role": "toolResult", "toolCallId": "c1", "toolName": "read", "durationMs": 6,
                                 "isError": false, "content": [["type": "text", "text": "# A"]]]
        r.apply(seq: 3, event: e("message_start", result))
        r.apply(seq: 4, event: e("message_end", result))
        XCTAssertEqual(r.items.map(\.id).count, 2)
        guard case .tool(let t) = r.items.last else { return XCTFail("tool row expected") }
        XCTAssertEqual(t.name, "read")
        XCTAssertEqual(t.args?["path"]?.string, "docs/a.md")
        XCTAssertEqual(t.output, "# A")
        XCTAssertEqual(t.durationMs, 6)
        XCTAssertFalse(t.running)

        // Live: the execution event that follows re-uses the row and marks it running.
        var live = TranscriptReducer()
        live.apply(seq: 1, event: e("message_end", assistant))
        live.apply(seq: 2, event: ["eventType": "tool_execution_start", "timestamp": 1_700_000_000_000,
                                   "data": ["toolCallId": "c1", "toolName": "read", "args": ["path": "docs/a.md"]]])
        XCTAssertEqual(live.items.count, 2)
        guard case .tool(let lt) = live.items.last else { return XCTFail() }
        XCTAssertTrue(lt.running)
    }

}
