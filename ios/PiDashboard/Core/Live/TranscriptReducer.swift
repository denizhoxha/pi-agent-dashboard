import Foundation

/// Folds the server's per-session event stream (`event` / `event_replay`
/// frames, each `{seq, event: {eventType, timestamp, data}}`) into chat rows.
///
/// Mirrors the parts of upstream `packages/client/src/lib/chat/event-reducer.ts`
/// a phone needs: user / assistant messages with streaming + thinking, tool
/// executions with output, errors. `message_update` carries the full partial
/// message, so streaming is "replace the current assistant row".
struct TranscriptReducer: Sendable {
    private(set) var items: [ChatItem] = []
    private(set) var lastSeq: Int = 0
    private(set) var stats = SessionStats()
    /// Set while pi waits between automatic retries.
    private(set) var retry: RetryState?
    /// Events the server left out between `headMaxSeq` and `tailMinSeq`.
    var gap: (headMaxSeq: Int, tailMinSeq: Int, count: Int)?

    private var indexById: [String: Int] = [:]
    private var openAssistantId: String?
    /// Row of a slash command still waiting for its final status, by command.
    private var openCommand: [String: String] = [:]
    /// Last `!command`; pi echoes it (with its output) as a user message, which is already shown as a bash row.
    private var lastShellCommand: String?
    /// Assistant row closed early because its tool call was announced before
    /// the message ended; later snapshots of that message still belong to it.
    private var toolClosedAssistantId: String?
    private var counter = 0

    /// The latest turn ended in an error (so "Retry" makes sense).
    var lastTurnFailed: Bool {
        for item in items.reversed() {
            switch item {
            case .notice(let n): if n.kind == .error { return true }
            case .assistant(let m): return m.errorMessage != nil
            case .user: return false
            case .tool: continue
            }
        }
        return false
    }

    /// Notifications from extensions. They aren't part of the event history (the server
    /// re-sends them on reconnect), so they are kept apart and placed by their own time.
    var notifies: [TimedNotice] = []

    /// A `notify`, placed by its timestamp. Repeats of the same id are ignored.
    mutating func addNotify(id: String, kind: Notice.Kind, text: String, at: Date?) {
        let key = "notify-" + id
        guard !text.isEmpty, !notifies.contains(where: { $0.notice.id == key }) else { return }
        notifies.append(TimedNotice(notice: Notice(id: key, kind: kind, text: text), at: at))
    }

    /// Transcript items with notifications slotted in by time: each goes right before the
    /// first timed item that is newer than it. Untimed notifications go last.
    var timeline: [ChatItem] {
        guard !notifies.isEmpty else { return items }
        var pending = notifies.enumerated().sorted { a, b in
            switch (a.element.at, b.element.at) {
            case let (x?, y?): return x == y ? a.offset < b.offset : x < y
            case (nil, _?): return false
            case (_?, nil): return true
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)
        var out: [ChatItem] = []
        out.reserveCapacity(items.count + pending.count)
        for item in items {
            if let t = Self.time(of: item) {
                while let first = pending.first, let at = first.at, at < t {
                    out.append(.notice(first.notice)); pending.removeFirst()
                }
            }
            out.append(item)
        }
        out.append(contentsOf: pending.map { .notice($0.notice) })
        return out
    }

    static func time(of item: ChatItem) -> Date? {
        switch item {
        case .user(let m): m.timestamp
        case .assistant(let m): m.timestamp
        case .tool(let t): t.startedAt
        case .notice: nil
        }
    }

    mutating func reset() {
        self = TranscriptReducer()
    }

    /// Rebuild from raw events (used after older history is backfilled into the gap).
    static func rebuild(from events: [(seq: Int, event: JSONValue)],
                        gap: (headMaxSeq: Int, tailMinSeq: Int, count: Int)?) -> TranscriptReducer {
        var r = TranscriptReducer()
        r.gap = gap
        for e in events.sorted(by: { $0.seq < $1.seq }) { r.apply(seq: e.seq, event: e.event) }
        return r
    }

    /// Apply one event. Returns false when it was a duplicate (seq already seen).
    @discardableResult
    mutating func apply(seq: Int?, event: JSONValue) -> Bool {
        if let seq {
            if seq <= lastSeq { return false }
            if let gap, gap.count > 0, lastSeq <= gap.headMaxSeq, seq >= gap.tailMinSeq, indexById["gap"] == nil {
                append(.notice(Notice(id: "gap", kind: .gap, text: String(gap.count))))
            }
            lastSeq = seq
        }
        guard let type = event["eventType"]?.string else { return true }
        let data = event["data"] ?? .null
        // Oversized events arrive as a stub; the `toolResult` message that follows carries the result.
        if data["__truncated"]?.bool == true { return true }
        let ts = event["timestamp"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) }

        switch type {
        case "message_start":
            handleMessage(data["message"], timestamp: ts, final: false, start: true)
        case "message_update":
            handleMessage(data["message"], timestamp: ts, final: false)
        case "message_end":
            handleMessage(data["message"], timestamp: ts, final: true)
        case "tool_execution_start", "tool_call":
            let id = data["toolCallId"]?.string ?? nextId("tc")
            let name = data["toolName"]?.string ?? "tool"
            let args = data["args"] ?? data["input"]
            upsertTool(id: id) { t in
                t.name = name
                if t.args == nil { t.args = args }
                if t.startedAt == nil { t.startedAt = ts }
                // A row made from the message's toolCall block is now actually executing.
                if t.durationMs == nil, t.output.isEmpty { t.running = true }
            } create: {
                ToolCall(id: id, name: name, args: args, output: "", isError: false, running: true,
                         durationMs: nil, startedAt: ts)
            }
        case "tool_execution_update":
            let id = data["toolCallId"]?.string ?? ""
            if let partial = Self.text(of: data["partialResult"]?["content"]), !partial.isEmpty {
                upsertTool(id: id) { $0.output = partial } create: { nil }
            }
        case "tool_execution_end", "tool_result":
            let id = data["toolCallId"]?.string ?? ""
            // Live events carry `result.content[]`; replayed history has `result` as text.
            let output = data["result"]?.string
                ?? Self.text(of: data["result"]?["content"] ?? data["content"])
                ?? data["result"]?["structuredContent"]?["output"]?.string
                ?? data["structuredContent"]?["output"]?.string
                ?? ""
            let isError = data["isError"]?.bool ?? false
            let duration = data["durationMs"]?.double
            let diff = (data["result"]?["details"] ?? data["details"])?["diff"]?.string
            // …and replayed history lists images separately as `{data, mimeType}`.
            var images = ToolImage.list(from: data["result"]?["content"] ?? data["content"])
            if images.isEmpty, let replayed = data["images"]?.array {
                images = replayed.compactMap { img in
                    guard let d = img["data"]?.string, !d.isEmpty, let mime = img["mimeType"]?.string else { return nil }
                    return ToolImage(mimeType: mime, data: d)
                }
            }
            upsertTool(id: id) { t in
                if !output.isEmpty { t.output = output }
                if let diff, !diff.isEmpty { t.diff = diff }
                if !images.isEmpty { t.images = images }
                t.isError = t.isError || isError
                t.running = false
                if let duration { t.durationMs = duration }
            } create: {
                ToolCall(id: id, name: data["toolName"]?.string ?? "tool", args: data["input"],
                         output: output, isError: isError, running: false, durationMs: duration, startedAt: ts,
                         diff: diff, images: images)
            }
        case "attachment_fitted":
            guard let id = data["attachmentId"]?.string, let bytes = data["data"]?.string, !bytes.isEmpty else { break }
            let mime = data["mimeType"]?.string
            for (i, item) in items.enumerated() {
                guard case .tool(var t) = item, t.images.contains(where: { $0.attachmentId == id }) else { continue }
                t.images = t.images.map { img in
                    guard img.attachmentId == id else { return img }
                    return ToolImage(mimeType: mime ?? img.mimeType, data: bytes, attachmentId: id)
                }
                items[i] = .tool(t)
            }
        case "agent_start":
            retry = nil
        case "agent_end":
            closeAssistant()
            toolClosedAssistantId = nil
            markRunningToolsDone()
            if let err = data["error"]?.string ?? data["error"]?["message"]?.string {
                append(.notice(Notice(id: nextId("n"), kind: .error, text: err)))
            }
        case "stats_update":
            if let v = data["tokensIn"]?.double { stats.tokensIn = v }
            if let v = data["tokensOut"]?.double { stats.tokensOut = v }
            if let v = data["cost"]?.double { stats.cost = v }
            if let cu = data["contextUsage"] {
                if let t = cu["tokens"]?.double { stats.contextTokens = t }
                if let w = cu["contextWindow"]?.double ?? cu["window"]?.double { stats.contextWindow = w }
            }
        case "session_compact":
            let reason: String? = switch data["reason"]?.string {
            case "threshold": "context was nearly full"
            case "overflow": "context overflowed"
            case "manual": "requested"
            default: nil
            }
            settleCommand("/compact", with: Notice(id: nextId("n"), kind: .marker,
                                                   text: reason.map { "Context compacted · \($0)" } ?? "Context compacted"))
        case "bash_output":
            // A `!command` the user ran directly: shown like a bash tool call.
            let command = data["command"]?.string ?? ""
            lastShellCommand = command
            let exit = data["exitCode"]?.int ?? 0
            var output = data["output"]?.string ?? ""
            if exit != 0 { output += (output.isEmpty || output.hasSuffix("\n") ? "" : "\n") + "exit code \(exit)" }
            let id = nextId("sh")
            closeAssistant()
            append(.tool(ToolCall(id: id, name: "bash", args: ["command": .string(command)], output: output,
                                  isError: exit != 0, running: false, durationMs: nil, startedAt: ts)))
        case "session_compact_failed":
            let msg = data["errorMessage"]?.string ?? "Compaction failed"
            settleCommand("/compact", with: Notice(id: nextId("n"), kind: .warning, text: msg))
        case "command_feedback":
            guard let command = data["command"]?.string else { break }
            let status = data["status"]?.string ?? ""
            let message = data["message"]?.string
            let (kind, text): (Notice.Kind, String) = switch status {
            case "started", "deferred": (.info, "Running \(command)…")
            case "error": (.error, message.map { "\(command) failed: \($0)" } ?? "\(command) failed")
            default: (.success, message.map { "\(command): \($0)" } ?? "\(command) done")
            }
            if let id = openCommand[command], let idx = indexById[id] {
                items[idx] = .notice(Notice(id: id, kind: kind, text: text))
            } else {
                let id = nextId("cmd")
                append(.notice(Notice(id: id, kind: kind, text: text)))
                openCommand[command] = id
            }
            if status != "started" && status != "deferred" { openCommand[command] = nil }
        case "auto_retry_start", "auto_retry_waiting":
            retry = RetryState(
                attempt: data["attempt"]?.int ?? 1,
                maxAttempts: data["maxAttempts"]?.int ?? 0,
                nextAttemptAt: data["nextAttemptAt"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) },
                reason: data["errorMessage"]?.string ?? "Provider error")
        case "auto_retry_end":
            retry = nil
            if data["success"]?.bool == false, let err = data["finalError"]?.string, !err.isEmpty {
                append(.notice(Notice(id: nextId("n"), kind: .error, text: "Gave up retrying: \(err)")))
            }
        default:
            break
        }
        return true
    }

    // MARK: - Messages

    private mutating func handleMessage(_ message: JSONValue?, timestamp: Date?, final: Bool, start: Bool = false) {
        guard let message, let role = message["role"]?.string else { return }
        switch role {
        case "user":
            // Only add on start; message_end repeats the same user message.
            if final { return }
            let (text, images) = Self.userContent(message["content"])
            if let cmd = lastShellCommand, images == 0, text.hasPrefix("$ " + cmd) { return }
            append(.user(UserMessage(id: nextId("u"), text: text, imageCount: images,
                                     timestamp: timestamp)))
        case "assistant":
            let content = message["content"]
            let text = Self.joined(content, kind: "text", field: "text")
            let thinking = Self.joined(content, kind: "thinking", field: "thinking")
            let err = message["stopReason"]?.string == "error" ? message["errorMessage"]?.string : nil
            let model = message["model"]?.string
            if openAssistantId == nil {
                // The same message can arrive again after its row was closed: a tool call is
                // announced before `message_end`, or the server repeats the final snapshot.
                func compatible(_ m: AssistantMessage) -> Bool {
                    (text.hasPrefix(m.text) || m.text.hasPrefix(text))
                        && (thinking.hasPrefix(m.thinking) || m.thinking.hasPrefix(thinking))
                }
                if !start, let id = toolClosedAssistantId, let idx = indexById[id],
                   case .assistant(let m) = items[idx], compatible(m) {
                    openAssistantId = id
                } else if case .assistant(let last)? = items.last {
                    let hasContent = !text.isEmpty || !thinking.isEmpty
                    let same = start ? (!text.isEmpty && text == last.text && thinking == last.thinking)
                                     : (hasContent && compatible(last))
                    if same { openAssistantId = last.id }
                }
            }
            toolClosedAssistantId = nil
            if let id = openAssistantId, let idx = indexById[id], case .assistant(var m) = items[idx] {
                // Never let a shorter snapshot erase streamed text.
                if !text.isEmpty { m.text = text }
                if !thinking.isEmpty { m.thinking = thinking }
                m.model = model ?? m.model
                m.errorMessage = err ?? m.errorMessage
                m.streaming = !final
                items[idx] = .assistant(m)
            } else {
                let id = nextId("a")
                append(.assistant(AssistantMessage(id: id, text: text, thinking: thinking, model: model,
                                                   streaming: !final, errorMessage: err,
                                                   timestamp: timestamp)))
                openAssistantId = id
            }
            if final {
                openAssistantId = nil
                // Compacted history has no tool events: the calls live in the message.
                for block in content?.array ?? [] where block["type"]?.string == "toolCall" {
                    guard let callId = block["id"]?.string, !callId.isEmpty else { continue }
                    let name = block["name"]?.string ?? "tool"
                    let args = block["arguments"] ?? block["input"]
                    upsertTool(id: callId) { t in if t.args == nil { t.args = args } } create: {
                        ToolCall(id: callId, name: name, args: args, output: "", isError: false, running: false,
                                 durationMs: nil, startedAt: timestamp)
                    }
                }
            }
        case "toolResult":
            // The result as the model sees it. Also the only copy when the
            // `tool_execution_end` event was too large to send.
            guard let id = message["toolCallId"]?.string, !id.isEmpty else { return }
            let text = Self.text(of: message["content"]) ?? ""
            let images = ToolImage.list(from: message["content"])
            let isError = message["isError"]?.bool ?? false
            let duration = message["durationMs"]?.double
            upsertTool(id: id) { t in
                if t.output.isEmpty, !text.isEmpty { t.output = text }
                if t.images.isEmpty, !images.isEmpty { t.images = images }
                t.isError = t.isError || isError
                t.running = false
                if t.durationMs == nil { t.durationMs = duration }
            } create: { nil }
        default:
            // custom / system roles have no row of their own.
            break
        }
    }

    private mutating func closeAssistant() {
        guard let id = openAssistantId, let idx = indexById[id], case .assistant(var m) = items[idx] else {
            openAssistantId = nil
            return
        }
        m.streaming = false
        items[idx] = .assistant(m)
        openAssistantId = nil
    }

    private mutating func markRunningToolsDone() {
        for (i, item) in items.enumerated() {
            if case .tool(var t) = item, t.running {
                t.running = false
                items[i] = .tool(t)
            }
        }
    }

    // MARK: - Tools

    private mutating func upsertTool(id: String, update: (inout ToolCall) -> Void, create: () -> ToolCall?) {
        guard !id.isEmpty else { return }
        let key = "tool-" + id
        if let idx = indexById[key], case .tool(var t) = items[idx] {
            update(&t)
            items[idx] = .tool(t)
        } else if let t = create() {
            let closing = openAssistantId
            closeAssistant()
            if let closing { toolClosedAssistantId = closing }
            append(.tool(t))
        }
    }

    // MARK: - Helpers

    /// Replace a still-running slash command's row with its outcome (or append it).
    private mutating func settleCommand(_ command: String, with notice: Notice) {
        if let id = openCommand.removeValue(forKey: command), let idx = indexById[id] {
            items[idx] = .notice(Notice(id: id, kind: notice.kind, text: notice.text))
        } else {
            append(.notice(notice))
        }
    }

    private mutating func append(_ item: ChatItem) {
        indexById[item.id] = items.count
        items.append(item)
    }

    private mutating func nextId(_ prefix: String) -> String {
        counter += 1
        return "\(prefix)\(counter)"
    }

    static func joined(_ content: JSONValue?, kind: String, field: String) -> String {
        if let s = content?.string { return kind == "text" ? s : "" }
        guard let parts = content?.array else { return "" }
        return parts.compactMap { p -> String? in
            guard p["type"]?.string == kind else { return nil }
            return p[field]?.string
        }.joined(separator: "\n")
    }

    static func userContent(_ content: JSONValue?) -> (String, Int) {
        if let s = content?.string { return (s, 0) }
        let parts = content?.array ?? []
        let text = parts.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }
            .joined(separator: "\n")
        let images = parts.filter { $0["type"]?.string == "image" }.count
        return (text, images)
    }

    static func text(of content: JSONValue?) -> String? {
        if let s = content?.string { return s }
        guard let parts = content?.array else { return nil }
        let text = parts.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }
            .joined(separator: "\n")
        return text
    }
}
