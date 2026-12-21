import XCTest
@testable import PiDashboard

final class DiffTests: XCTestCase {
    func testLineDiffMarksOnlyChangedLinesWithContext() {
        let old = (1...10).map { "line \($0)" }.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "line 5", with: "line five")
        let lines = LineDiff.unified(old: old, new: new, context: 1)
        XCTAssertEqual(lines.map(\.text), ["line 4", "line 5", "line five", "line 6"])
        XCTAssertEqual(lines.map(\.kind), [.context, .remove, .add, .context])
    }

    func testDistantChangesAreSeparatedByAHunkMarker() {
        let old = (1...20).map { "l\($0)" }.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "l2\n", with: "L2\n").replacingOccurrences(of: "l19", with: "L19")
        let kinds = LineDiff.unified(old: old, new: new, context: 1).map(\.kind)
        XCTAssertEqual(kinds, [.context, .remove, .add, .context, .hunk, .context, .remove, .add, .context])
    }

    func testParseUnifiedDiffDropsFileHeaders() {
        let lines = LineDiff.parse(unified: "--- a/x\n+++ b/x\n@@ -1,2 +1,2 @@\n keep\n-old\n+new")
        XCTAssertEqual(lines.map(\.kind), [.hunk, .context, .remove, .add])
        XCTAssertEqual(lines.map(\.text), ["@@ -1,2 +1,2 @@", "keep", "old", "new"])
    }

    func testToolCallDiffPrefersServerDiffThenArgs() {
        var t = ToolCall(id: "1", name: "edit", args: ["path": "a.txt", "oldText": "a\nb", "newText": "a\nc"],
                         output: "", isError: false, running: false, durationMs: nil, startedAt: nil)
        XCTAssertEqual(t.diffStats?.added, 1)
        XCTAssertEqual(t.diffStats?.removed, 1)
        t.diff = "@@ -1 +1,2 @@\n a\n+b\n+c"
        XCTAssertEqual(t.diffStats?.added, 2)
        XCTAssertEqual(t.diffStats?.removed, 0)

        let multi = ToolCall(id: "2", name: "edit",
                             args: ["path": "a.txt", "edits": [["oldText": "x", "newText": "y"], ["oldText": "p", "newText": "q"]]],
                             output: "", isError: false, running: false, durationMs: nil, startedAt: nil)
        XCTAssertEqual(multi.diffLines?.filter { $0.kind == .add }.count, 2)

        let bash = ToolCall(id: "3", name: "bash", args: ["command": "ls"], output: "", isError: false,
                            running: false, durationMs: nil, startedAt: nil)
        XCTAssertNil(bash.diffLines)
    }

    func testReducerKeepsResultDiffAndImages() {
        var r = TranscriptReducer()
        let ev: (String, JSONValue) -> JSONValue = { ["eventType": .string($0), "timestamp": 1, "data": $1] }
        r.apply(seq: 1, event: ev("tool_execution_start", ["toolCallId": "t1", "toolName": "edit", "args": ["path": "a"]]))
        r.apply(seq: 2, event: ev("tool_execution_end", ["toolCallId": "t1", "toolName": "edit", "isError": false,
            "result": ["content": [["type": "text", "text": "ok"], ["type": "image", "data": "QUJD", "mimeType": "image/png"]],
                       "details": ["diff": "@@ -1 +1 @@\n-a\n+b"]]]))
        guard case .tool(let t) = r.items[0] else { return XCTFail() }
        XCTAssertEqual(t.diff, "@@ -1 +1 @@\n-a\n+b")
        XCTAssertEqual(t.images, [ToolImage(mimeType: "image/png", data: "QUJD")])
        XCTAssertEqual(t.output, "ok")
    }

    /// Big results: the end event is replaced by a stub, the result comes in a
    /// `toolResult` message, and the image bytes follow in `attachment_fitted`.
    func testTruncatedToolEndIsFinishedByToolResultMessageAndAttachment() {
        var r = TranscriptReducer()
        let ev: (String, JSONValue) -> JSONValue = { ["eventType": .string($0), "timestamp": 1, "data": $1] }
        r.apply(seq: 1, event: ev("tool_execution_start", ["toolCallId": "t1", "toolName": "read", "args": ["path": "a.png"]]))
        r.apply(seq: 2, event: ev("tool_result", ["__truncated": true, "eventType": "tool_result"]))
        r.apply(seq: 3, event: ev("tool_execution_end", ["__truncated": true, "eventType": "tool_execution_end"]))
        XCTAssertEqual(r.items.count, 1, "a stub must not create an unnamed tool row")
        r.apply(seq: 4, event: ev("message_start", ["message": [
            "role": "toolResult", "toolCallId": "t1", "toolName": "read", "isError": false, "durationMs": 450,
            "content": [["type": "text", "text": "Read image file"],
                        ["type": "image", "attachmentId": "abc", "attachmentState": "pending", "data": "", "mimeType": "image/jpeg"]]]]))
        guard case .tool(let pending) = r.items[0] else { return XCTFail() }
        XCTAssertFalse(pending.running)
        XCTAssertEqual(pending.output, "Read image file")
        XCTAssertEqual(pending.durationMs, 450)
        XCTAssertEqual(pending.images, [ToolImage(mimeType: "image/jpeg", data: "", attachmentId: "abc")])
        r.apply(seq: 5, event: ev("attachment_fitted", ["attachmentId": "abc", "data": "QUJD", "mimeType": "image/jpeg", "state": "ready"]))
        guard case .tool(let ready) = r.items[0] else { return XCTFail() }
        XCTAssertEqual(ready.images.first?.data, "QUJD")
        XCTAssertEqual(r.items.count, 1)
    }

    func testReplayedToolEndUsesTextResultAndSeparateImages() {
        var r = TranscriptReducer()
        let ev: (String, JSONValue) -> JSONValue = { ["eventType": .string($0), "timestamp": 1, "data": $1] }
        r.apply(seq: 1, event: ev("tool_execution_start", ["toolCallId": "t1", "toolName": "read", "args": ["path": "a.png"]]))
        r.apply(seq: 2, event: ev("tool_execution_end", ["toolCallId": "t1", "toolName": "read", "isError": false,
                                                         "durationMs": 450, "result": "Read image file",
                                                         "images": [["data": "QUJD", "mimeType": "image/jpeg"]]]))
        guard case .tool(let t) = r.items[0] else { return XCTFail() }
        XCTAssertEqual(t.output, "Read image file")
        XCTAssertEqual(t.images, [ToolImage(mimeType: "image/jpeg", data: "QUJD")])
    }
}
