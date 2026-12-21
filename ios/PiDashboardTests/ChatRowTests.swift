import XCTest
@testable import PiDashboard

final class ChatRowTests: XCTestCase {
    private func tool(_ id: String) -> ChatItem {
        .tool(ToolCall(id: id, name: "bash", args: nil, output: "", isError: false, running: false,
                       durationMs: 10, startedAt: nil))
    }
    private func assistant(_ id: String, text: String = "", thinking: String = "") -> ChatItem {
        .assistant(AssistantMessage(id: id, text: text, thinking: thinking, model: nil, streaming: false,
                                    errorMessage: nil, timestamp: nil))
    }
    private func user(_ id: String) -> ChatItem {
        .user(UserMessage(id: id, text: "hi", imageCount: 0, timestamp: nil))
    }

    private func ids(_ items: [ChatItem], thinking: Bool = true, tools: Bool = true) -> [String] {
        ChatRow.build(from: items, showThinking: thinking, showTools: tools).map(\.id)
    }

    func testIntermediateWorkFoldsIntoOneActivityBeforeTheFinalAnswer() {
        let items = [user("u1"), assistant("a1", text: "checking"), tool("t1"), assistant("a2"), tool("t2"),
                     assistant("a3", text: "done")]
        let rows = ChatRow.build(from: items, showThinking: true, showTools: true)
        XCTAssertEqual(rows.map(\.id), ["u1", "activity-a1", "a3"])
        guard case .activity(_, let steps) = rows[1] else { return XCTFail() }
        XCTAssertEqual(steps.map(\.id), ["a1", "tool-t1", "tool-t2"])
    }

    func testNoFinalAnswerWhileToolsAreLast() {
        XCTAssertEqual(ids([user("u1"), assistant("a1", text: "checking"), tool("t1")]), ["u1", "activity-a1"])
    }

    func testEachUserMessageStartsANewTurn() {
        let items = [user("u1"), tool("t1"), assistant("a1", text: "x"), user("u2"), tool("t2"), assistant("a2", text: "y")]
        XCTAssertEqual(ids(items), ["u1", "activity-tool-t1", "a1", "u2", "activity-tool-t2", "a2"])
    }

    func testReasoningOnlyMessagesAreNotSteps() {
        let items = [assistant("a1", thinking: "hmm"), tool("t1"), assistant("a2", text: "done", thinking: "sure")]
        let rows = ChatRow.build(from: items, showThinking: true, showTools: true)
        XCTAssertEqual(rows.map(\.id), ["activity-tool-t1", "a2"])
    }

    func testLiveReasoningIsShownUntilThereIsAnAnswer() {
        let thinking = ChatItem.assistant(AssistantMessage(id: "a1", text: "", thinking: "hmm", model: nil,
                                                          streaming: true, errorMessage: nil, timestamp: nil))
        XCTAssertEqual(ids([user("u1"), tool("t1"), thinking]), ["u1", "activity-tool-t1", "a1"])
        XCTAssertEqual(ids([user("u1"), tool("t1"), thinking], thinking: false), ["u1", "activity-tool-t1"])
    }

    func testToolLineDetailDropsCdPrefixAndShortensPaths() {
        let bash = ToolCall(id: "1", name: "bash", args: ["command": "cd /Users/me/proj && go test ./...\necho done"],
                            output: "", isError: false, running: false, durationMs: nil, startedAt: nil)
        XCTAssertEqual(ToolLine.detail(bash), "go test ./...")
        let read = ToolCall(id: "2", name: "read", args: ["path": "/Users/me/proj/internal/hub/rooms.go"],
                            output: "", isError: false, running: false, durationMs: nil, startedAt: nil)
        XCTAssertEqual(ToolLine.detail(read), "…/hub/rooms.go")
    }

    func testHidingToolsDropsThem() {
        XCTAssertEqual(ids([user("u1"), tool("t1"), assistant("a1", text: "x")], tools: false), ["u1", "a1"])
    }

    func testRunningToolsUsePresentTenseAndTailTheirOutput() {
        XCTAssertEqual(ToolLine.verb("bash", running: true), "Running")
        XCTAssertEqual(ToolLine.verb("bash"), "Ran")
        XCTAssertEqual(ToolLine.outputTail("a\n\nb\nc\nd", lines: 2), "c\nd")
    }

    func testRetryChainShowsOneErrorAndNoEmptyActivity() {
        func failed(_ id: String, _ err: String) -> ChatItem {
            .assistant(AssistantMessage(id: id, text: "", thinking: "", model: nil, streaming: false,
                                        errorMessage: err, timestamp: nil))
        }
        let items: [ChatItem] = [
            user("u1"), failed("a1", "ECONNREFUSED"), failed("a2", "ECONNRESET"),
            .notice(Notice(id: "w", kind: .warning, text: "factory: model did not answer")),
            .notice(Notice(id: "g", kind: .error, text: "Gave up retrying: ECONNRESET")),
            failed("a3", "ECONNRESET"),
        ]
        // The "gave up" notice replaces the attempts; the unrelated warning stays.
        XCTAssertEqual(ids(items), ["u1", "g", "w"])
        // A real answer afterwards starts a new run.
        let more = items + [user("u2"), failed("a4", "boom")]
        XCTAssertEqual(ids(more).suffix(2), ["u2", "a4"])
    }

    func testRetryTargetIsOnlyATrailingError() {
        let err = ChatItem.notice(Notice(id: "e", kind: .error, text: "Gave up retrying: x"))
        XCTAssertEqual(ChatRow.retryTarget(ChatRow.build(from: [user("u1"), err], showThinking: true, showTools: true)), "e")
        XCTAssertNil(ChatRow.retryTarget(ChatRow.build(from: [user("u1"), err, user("u2")], showThinking: true, showTools: true)))
        XCTAssertNil(ChatRow.retryTarget(ChatRow.build(from: [user("u1"), assistant("a", text: "ok")], showThinking: true, showTools: true)))
        let warn = ChatItem.notice(Notice(id: "w", kind: .warning, text: "factory: model did not answer"))
        XCTAssertEqual(ChatRow.retryTarget(ChatRow.build(from: [user("u1"), err, warn], showThinking: true, showTools: true)), "e")
    }
}
