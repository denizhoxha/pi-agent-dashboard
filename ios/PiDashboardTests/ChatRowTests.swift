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
        XCTAssertEqual(rows.map(\.id), ["u1", "activity-u1", "a3"])
        guard case .activity(_, let steps) = rows[1] else { return XCTFail() }
        XCTAssertEqual(steps.map(\.id), ["a1", "tool-t1", "tool-t2"])
    }

    /// Loading earlier history prepends steps; the group must keep its identity
    /// (and so its expanded state) instead of becoming a new row.
    func testActivityKeepsItsIdWhenEarlierStepsLoad() {
        let partial = [user("u1"), tool("t2"), assistant("a3", text: "done")]
        let full = [user("u1"), assistant("a1", text: "checking"), tool("t1"), tool("t2"), assistant("a3", text: "done")]
        XCTAssertEqual(ids(partial)[1], ids(full)[1])
    }

    /// Consecutive notes read as one block; dividers only separate notes from tool calls.
    func testConsecutiveNotesMergeIntoOneSegment() {
        let steps = [assistant("a1", text: "Let me look."), assistant("a2", text: "Now the tests."), tool("t1"),
                     assistant("a3", text: "Fixing.")]
        let segments = ActivityGroupView.segments(steps)
        XCTAssertEqual(segments.map(\.id), ["notes-a1", "tool-t1", "notes-a3"])
        guard case .notes(let notes) = segments[0] else { return XCTFail() }
        XCTAssertEqual(notes.map(\.id), ["a1", "a2"])
    }

    func testNoFinalAnswerWhileToolsAreLast() {
        XCTAssertEqual(ids([user("u1"), assistant("a1", text: "checking"), tool("t1")]), ["u1", "activity-u1"])
    }

    func testEachUserMessageStartsANewTurn() {
        let items = [user("u1"), tool("t1"), assistant("a1", text: "x"), user("u2"), tool("t2"), assistant("a2", text: "y")]
        XCTAssertEqual(ids(items), ["u1", "activity-u1", "a1", "u2", "activity-u2", "a2"])
    }

    func testReasoningOnlyMessagesAreNotSteps() {
        let items = [assistant("a1", thinking: "hmm"), tool("t1"), assistant("a2", text: "done", thinking: "sure")]
        let rows = ChatRow.build(from: items, showThinking: true, showTools: true)
        XCTAssertEqual(rows.map(\.id), ["activity-start", "a2"])
    }

    func testLiveReasoningIsShownUntilThereIsAnAnswer() {
        let thinking = ChatItem.assistant(AssistantMessage(id: "a1", text: "", thinking: "hmm", model: nil,
                                                          streaming: true, errorMessage: nil, timestamp: nil))
        // Reasoning after work is a step of the card (shown once), not a separate row.
        let rows = ChatRow.build(from: [user("u1"), tool("t1"), thinking], showThinking: true, showTools: true)
        XCTAssertEqual(rows.map(\.id), ["u1", "activity-u1"])
        guard case .activity(_, let steps) = rows[1] else { return XCTFail() }
        XCTAssertEqual(steps.map(\.id), ["tool-t1", "a1"])
        XCTAssertEqual(ids([user("u1"), tool("t1"), thinking], thinking: false), ["u1", "activity-u1"])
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

    /// While a turn runs, its notes stay in the live step list instead of flashing up as the
    /// answer and then folding away when the next tool starts. The answer moves out at the end.
    func testLiveTurnKeepsStreamingTextInsideTheActivity() {
        let streaming = ChatItem.assistant(AssistantMessage(id: "a2", text: "Now the tests", thinking: "", model: nil,
                                                            streaming: true, errorMessage: nil, timestamp: nil))
        let items = [user("u1"), tool("t1"), assistant("a1", text: "checked"), tool("t2"), streaming]
        let live = ChatRow.build(from: items, prefs: .standard, cwd: nil, live: true)
        XCTAssertEqual(live.map(\.id), ["u1", "activity-u1"])
        guard case .activity(_, let steps) = live[1] else { return XCTFail() }
        XCTAssertEqual(steps.last?.id, "a2")
        // Collapsed groups hide their live tail, so the text stays visible outside.
        let collapsed = DisplayPrefs.standard.merged(with: ["toolGroupDefaultCollapsed": true])
        XCTAssertEqual(ChatRow.build(from: items, prefs: collapsed, cwd: nil, live: true).last?.id, "a2")
        // Earlier turns and finished turns are unaffected.
        let done = ChatRow.build(from: items, prefs: .standard, cwd: nil, live: false)
        XCTAssertEqual(done.map(\.id).prefix(3), ["u1", "activity-u1", "a2"])
    }

    func testTableFitsTheAvailableWidthWithMeasuredColumns() {
        let header = ["Path", "What it is"]
        let rows = [["`REPORT.md`", "The evaluation write-up: how planning and build went, tokens, timing, milestones, and bugs found"],
                    ["`tools/`", "Helper scripts to drive the test"]]
        let phone = MarkdownTable.columnWidths(header: header, rows: rows, available: 360)
        let pad = MarkdownTable.columnWidths(header: header, rows: rows, available: 800)
        XCTAssertLessThanOrEqual(phone.reduce(0, +) + 2 * 24, 360.5)
        XCTAssertLessThan(phone[0], phone[1])                 // short code column stays narrow
        XCTAssertLessThan(pad[0], 140)
        XCTAssertGreaterThan(pad[1], phone[1])                // iPad gives prose room instead of wrapping
    }


    /// "Fold in-between messages" off: the model's own messages stay in the conversation;
    /// only the runs of tool calls between them are grouped (each run named after what precedes it).
    func testUnfoldedTurnKeepsMessagesInlineAndGroupsToolRuns() {
        var prefs = DisplayPrefs.standard
        prefs.foldInterim = false
        let items = [user("u1"), tool("t1"), assistant("a1", text: "checking"), tool("t2"), tool("t3"),
                     assistant("a2", text: "done")]
        let rows = ChatRow.build(from: items, prefs: prefs, cwd: nil)
        XCTAssertEqual(rows.map(\.id), ["u1", "activity-u1", "a1", "activity-a1", "a2"])
        guard case .activity(_, let second) = rows[3] else { return XCTFail() }
        XCTAssertEqual(second.map(\.id), ["tool-t2", "tool-t3"])
        // Live turns stay unfolded too (no special casing, nothing jumps).
        XCTAssertEqual(ChatRow.build(from: items, prefs: prefs, cwd: nil, live: true).map(\.id),
                       ["u1", "activity-u1", "a1", "activity-a1", "a2"])
    }


    /// Every row that would show this message's reasoning (as a step, a standalone block, or in a group).
    private func thoughtShows(_ rows: [ChatRow], _ id: String) -> Int {
        rows.reduce(0) { n, row in
            switch row {
            case .item(.assistant(let m)) where m.id == id: return n + 1
            case .activity(_, let steps): return n + steps.filter { $0.id == id }.count
            default: return n
            }
        }
    }

    /// The bug from the device: a turn that is still only thinking showed its reasoning twice —
    /// in a thought-only "Worked" card and again as the live thinking block.
    func testStreamingThoughtShowsOnceAndNeedsNoCard() {
        let thinking = ChatItem.assistant(AssistantMessage(id: "a1", text: "", thinking: "The user wants a joke",
                                                           model: nil, streaming: true, errorMessage: nil, timestamp: nil))
        let prefs = DisplayPrefs.standard.merged(with: ["reasoning": true])
        for fold in [true, false] {
            let rows = ChatRow.build(from: [user("u1"), thinking], prefs: prefs.folding(fold), cwd: nil, live: true)
            XCTAssertEqual(thoughtShows(rows, "a1"), 1, "fold=\(fold)")
            XCTAssertFalse(rows.contains { if case .activity = $0 { return true }; return false }, "fold=\(fold)")
        }
        // Once there is work, the thought belongs to the card — still exactly once.
        let withTool = [user("u1"), assistant("a0", thinking: "plan"), tool("t1"), thinking]
        let rows = ChatRow.build(from: withTool, prefs: prefs, cwd: nil, live: true)
        XCTAssertEqual(thoughtShows(rows, "a1"), 1)
        XCTAssertEqual(thoughtShows(rows, "a0"), 1)
        // Finished turn that only thought then answered: no card either.
        let answered = ChatItem.assistant(AssistantMessage(id: "a1", text: "Here's one", thinking: "The user wants a joke",
                                                           model: nil, streaming: false, errorMessage: nil, timestamp: nil))
        let done = ChatRow.build(from: [user("u1"), answered], prefs: prefs, cwd: nil)
        XCTAssertEqual(done.map(\.id), ["u1", "a1"])
    }

}
