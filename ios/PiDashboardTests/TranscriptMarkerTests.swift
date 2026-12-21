import XCTest
@testable import PiDashboard

@MainActor
final class TranscriptMarkerTests: XCTestCase {
    private func ev(_ type: String, _ data: JSONValue) -> JSONValue {
        ["eventType": .string(type), "timestamp": 1_700_000_000_000, "data": data]
    }
    private func user(_ text: String) -> JSONValue {
        ev("message_start", ["message": ["role": "user", "content": .string(text)]])
    }
    private func store() -> (DashboardStore, () -> [JSONValue]) {
        let s = DashboardStore(profile: ServerProfile(id: "x", label: "p", urls: [], pinnedPublicKey: "",
                                                      pairedAt: .now, lastURL: nil))
        var sent: [JSONValue] = []
        s.outbox = { sent.append($0) }
        return (s, { sent })
    }

    func testCompactionIsAMarkerWithItsReason() {
        var r = TranscriptReducer()
        r.apply(seq: 1, event: ev("session_compact", ["reason": "threshold"]))
        guard case .notice(let n) = r.items[0] else { return XCTFail() }
        XCTAssertEqual(n.kind, .marker)
        XCTAssertEqual(n.text, "Context compacted · context was nearly full")
    }

    func testAutoRetryStateAndFinalFailure() {
        var r = TranscriptReducer()
        r.apply(seq: 1, event: ev("auto_retry_waiting", ["attempt": 2, "maxAttempts": 5, "delayMs": 4000,
                                                         "nextAttemptAt": 1_700_000_004_000, "errorMessage": "429 rate limited"]))
        XCTAssertEqual(r.retry?.attempt, 2)
        XCTAssertEqual(r.retry?.maxAttempts, 5)
        XCTAssertEqual(r.retry?.reason, "429 rate limited")
        r.apply(seq: 2, event: ev("auto_retry_end", ["success": false, "finalError": "still rate limited"]))
        XCTAssertNil(r.retry)
        guard case .notice(let n) = r.items.last else { return XCTFail() }
        XCTAssertEqual(n.kind, .error)
        XCTAssertTrue(r.lastTurnFailed)
    }

    func testHeadTailWindowShowsAGapThatBackfillFills() {
        let (s, sent) = store()
        s.handle(["type": "history_window", "sessionId": "a", "headMaxSeq": 2, "tailMinSeq": 10,
                  "gapCount": 7, "oldestGapSeq": 3, "windowShape": "head-tail"])
        s.handle(["type": "event_replay", "sessionId": "a", "events": [
            ["seq": 1, "event": user("first")], ["seq": 10, "event": user("latest")]]])
        var ids = s.transcript("a").items.map(\.id)
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(ids[1], "gap")

        s.loadEarlier("a", chunk: 4)
        XCTAssertEqual(sent().last?["type"]?.string, "history_backfill")
        XCTAssertEqual(sent().last?["fromSeq"]?.int, 6)
        XCTAssertEqual(sent().last?["toSeq"]?.int, 9)
        XCTAssertTrue(s.loadingEarlier.contains("a"))

        s.handle(["type": "history_backfill_result", "sessionId": "a", "servedFrom": 6, "servedTo": 9,
                  "remainingGapCount": 3, "events": [["seq": 7, "event": user("middle")]]])
        XCTAssertFalse(s.loadingEarlier.contains("a"))
        var texts = s.transcript("a").items.compactMap { item -> String? in
            if case .user(let m) = item { return m.text }
            if case .notice(let n) = item, n.kind == .gap { return "gap:" + n.text }
            return nil
        }
        XCTAssertEqual(texts, ["first", "gap:3", "middle", "latest"])

        s.handle(["type": "history_backfill_result", "sessionId": "a", "servedFrom": 3, "servedTo": 5,
                  "remainingGapCount": 0, "events": [["seq": 4, "event": user("early")]]])
        texts = s.transcript("a").items.compactMap { item -> String? in
            if case .user(let m) = item { return m.text }
            return "other"
        }
        XCTAssertEqual(texts, ["first", "early", "middle", "latest"])
        ids = s.transcript("a").items.map(\.id)
        XCTAssertFalse(ids.contains("gap"))
    }

    /// The server caps each backfill page, and most raw events are streaming deltas,
    /// so one page can add almost nothing visible. Load keeps paging until an earlier
    /// turn start (a user message) arrives, the gap closes, or a page cap is hit.
    func testLoadEarlierKeepsPagingUntilAnEarlierTurnStarts() {
        let (s, sent) = store()
        s.handle(["type": "history_window", "sessionId": "a", "headMaxSeq": 1, "tailMinSeq": 100,
                  "gapCount": 98, "oldestGapSeq": 2, "windowShape": "head-tail"])
        s.handle(["type": "event_replay", "sessionId": "a", "events": [
            ["seq": 1, "event": user("first")], ["seq": 100, "event": user("latest")]]])
        s.loadEarlier("a", chunk: 10)
        XCTAssertEqual(sent().count, 1)

        // A page of tool work only: nothing that starts a turn → ask for the next page.
        s.handle(["type": "history_backfill_result", "sessionId": "a", "servedFrom": 95, "servedTo": 99,
                  "remainingGapCount": 93, "events": [["seq": 96, "event": ev("tool_execution_start", [
                      "toolCallId": "t1", "toolName": "bash", "args": ["command": "ls"]])]]])
        XCTAssertEqual(sent().count, 2)
        XCTAssertEqual(sent().last?["toSeq"]?.int, 94)
        XCTAssertTrue(s.loadingEarlier.contains("a"))

        // The page that brings the turn's user message ends the load.
        s.handle(["type": "history_backfill_result", "sessionId": "a", "servedFrom": 85, "servedTo": 94,
                  "remainingGapCount": 83, "events": [["seq": 90, "event": user("middle")]]])
        XCTAssertEqual(sent().count, 2)
        XCTAssertFalse(s.loadingEarlier.contains("a"))
    }

    func testSlashCommandFeedbackUpdatesOneRowAndCompactionFailureWarns() {
        var r = TranscriptReducer()
        r.apply(seq: 1, event: ev("command_feedback", ["command": "/compact", "status": "started"]))
        r.apply(seq: 2, event: ev("session_compact_failed", ["errorMessage": "Nothing to compact", "reason": "manual"]))
        r.apply(seq: 3, event: ev("command_feedback", ["command": "/compact", "status": "error", "message": "too small"]))
        let notices = r.items.compactMap { item -> Notice? in if case .notice(let n) = item { return n }; return nil }
        // The failure replaces the "Running /compact…" row; the later error gets its own.
        XCTAssertEqual(notices.map(\.kind), [.warning, .error])
        XCTAssertEqual(notices[0].text, "Nothing to compact")
        XCTAssertEqual(notices[1].text, "/compact failed: too small")
    }

    func testShellCommandOutputBecomesABashRow() {
        var r = TranscriptReducer()
        r.apply(seq: 1, event: ev("bash_output", ["command": "ls", "exitCode": 2, "output": "no such file\n"]))
        guard case .tool(let t) = r.items.first else { return XCTFail() }
        XCTAssertEqual(t.name, "bash")
        XCTAssertEqual(t.args?["command"]?.string, "ls")
        XCTAssertEqual(t.output, "no such file\nexit code 2")
        XCTAssertTrue(t.isError)
        // pi's echo of the same command as a user message is not shown twice.
        r.apply(seq: 2, event: ev("message_start", ["message": ["role": "user", "content": "$ ls\nno such file"]]))
        XCTAssertEqual(r.items.count, 1)
        r.apply(seq: 3, event: ev("message_start", ["message": ["role": "user", "content": "$ something else"]]))
        XCTAssertEqual(r.items.count, 2)
    }

    func testNotificationsArePlacedByTimeEvenWhenTheyArriveFirst() {
        let (s, _) = store()
        // After a reconnect the server re-sends the notify before the history replay.
        s.handle(["type": "notify", "sessionId": "a", "notifyId": "n1", "message": "templates listed",
                  "level": "info", "ts": 1_700_000_005_000])
        func msg(_ text: String, _ ts: Double) -> JSONValue {
            ["eventType": "message_start", "timestamp": .number(ts),
             "data": ["message": ["role": "user", "content": .string(text)]]]
        }
        s.handle(["type": "event_replay", "sessionId": "a", "events": [
            ["seq": 1, "event": msg("before", 1_700_000_000_000)],
            ["seq": 2, "event": msg("after", 1_700_000_009_000)]]])
        let order = s.transcript("a").timeline.map { item -> String in
            switch item {
            case .user(let m): return m.text
            case .notice(let n): return n.text
            default: return "?"
            }
        }
        XCTAssertEqual(order, ["before", "templates listed", "after"])
        XCTAssertEqual(s.transcript("a").items.count, 2, "notifications stay out of the event history")
    }
}
