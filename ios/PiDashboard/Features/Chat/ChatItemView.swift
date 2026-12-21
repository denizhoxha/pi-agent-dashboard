import SwiftUI
import UIKit

/// What the transcript actually draws. Each agent turn is split into the
/// work it did (thinking, interim notes, tool calls — folded into one
/// `activity` row) and its final answer, which is shown in full.
enum ChatRow: Identifiable, Hashable {
    case item(ChatItem)
    case activity(id: String, steps: [ChatItem])
    /// Under a finished turn: "model · duration" (turn metadata) and the files it changed.
    case turnEnd(id: String, meta: String?, files: [ChangedFile])

    var id: String {
        switch self {
        case .item(let i): i.id
        case .activity(let id, _): id
        case .turnEnd(let id, _, _): id
        }
    }

    struct ChangedFile: Hashable {
        let path: String
        let added: Int
        let removed: Int
    }

    static func build(from items: [ChatItem], showThinking: Bool, showTools: Bool) -> [ChatRow] {
        var prefs = DisplayPrefs.standard.merged(with: ["reasoning": .bool(showThinking),
                                                        "turnMetadata": false, "changeSummaryTable": false])
        if !showTools { prefs = prefs.merged(with: ["toolCalls": ["read": false, "bash": false, "edit": false, "generic": false]]) }
        return build(from: items, prefs: prefs, cwd: nil)
    }

    /// `live`: the last turn is still running.
    static func build(from items: [ChatItem], prefs: DisplayPrefs, cwd: String?, live: Bool = false) -> [ChatRow] {
        let showThinking = prefs.bool("reasoning")
        var rows: [ChatRow] = []
        var turn: [ChatItem] = []
        // A turn's group is named after the row that opens it (user message, notice or
        // the history gap), so loading earlier steps doesn't make it a new row.
        var anchor = "start"
        var turnStart: Date?

        func hasContent(_ m: AssistantMessage) -> Bool { !m.text.isEmpty || m.errorMessage != nil }
        /// Unfolded: the model's messages stay in the conversation; each run of tool calls
        /// between them becomes its own small group, named after what precedes it.
        func flushUnfolded() {
            var runAnchor = anchor
            var run: [ChatItem] = []
            func flushRun() {
                if !run.isEmpty { rows.append(.activity(id: "activity-" + runAnchor, steps: run)) }
                run = []
            }
            for item in turn {
                switch item {
                case .tool(let t):
                    if prefs.showsTool(t.name) { run.append(item) }
                case .assistant(let m) where hasContent(m):
                    flushRun()
                    rows.append(.item(item))
                    runAnchor = m.id
                case .assistant(let m) where showThinking && !m.thinking.isEmpty:
                    flushRun()
                    rows.append(.item(item))   // the model's reasoning reads as part of the conversation
                    runAnchor = m.id
                default:
                    break
                }
            }
            flushRun()
            if case .assistant(let last)? = turn.last, !last.streaming, hasContent(last),
               let end = turnEnd(turn, final: last, start: turnStart, prefs: prefs, cwd: cwd) {
                rows.append(end)
            }
        }

        func flushTurn(last: Bool = false) {
            defer { turn = [] }
            if !prefs.foldInterim { flushUnfolded(); return }
            // The final answer is the last assistant text with no tool call after it.
            var finalIndex: Int?
            for (i, item) in turn.enumerated().reversed() {
                if case .tool = item { break }
                if case .assistant(let m) = item, hasContent(m) { finalIndex = i; break }
            }
            let keepCollapsed = prefs.bool("toolGroupDefaultCollapsed")
            let doesWork = turn.contains { if case .tool(let t) = $0 { return prefs.showsTool(t.name) }; return false }
            if last, live, case .assistant(let m)? = turn.last, m.streaming {
                // While a turn runs, the message being written stays where it will be read:
                // inside the open Worked card once there is work (so notes don't flash up as the
                // answer and fold away at the next tool call), outside it when the card is kept
                // folded (so it can still be watched).
                finalIndex = doesWork && !keepCollapsed ? nil : turn.count - 1
            } else if last, live, doesWork, !keepCollapsed {
                finalIndex = nil
            }
            // Steps: tool calls, notes and reasoning. Error-only messages (failed attempts)
            // are left out; errors are shown once, below.
            let steps = turn[..<(finalIndex ?? turn.count)].filter { step in
                switch step {
                case .tool(let t): prefs.showsTool(t.name)
                case .assistant(let m): !m.text.isEmpty || (showThinking && !m.thinking.isEmpty)
                default: false
                }
            }
            // A card is for work. Thoughts and notes with no tool call are just messages.
            if steps.contains(where: { if case .tool = $0 { return true }; return false }) {
                rows.append(.activity(id: "activity-" + anchor, steps: Array(steps)))
            } else {
                rows.append(contentsOf: steps.map { .item($0) })
            }
            if let finalIndex {
                rows.append(contentsOf: turn[finalIndex...].filter { item in
                    guard case .assistant(let m) = item else { return false }
                    return hasContent(m) || (showThinking && !m.thinking.isEmpty)
                }.map { .item($0) })
                if case .assistant(let last)? = turn.last, !last.streaming,
                   let end = turnEnd(turn, final: last, start: turnStart, prefs: prefs, cwd: cwd) {
                    rows.append(end)
                }
            }
        }
        for item in items {
            switch item {
            case .notice(let n) where n.id.hasPrefix("notify-") && !prefs.showsNotify(n.kind):
                continue   // below the notification floor
            case .user(let u):
                flushTurn()
                anchor = item.id
                turnStart = u.timestamp
                rows.append(.item(item))
            case .notice:
                flushTurn()
                anchor = item.id
                rows.append(.item(item))
            default:
                turn.append(item)
            }
        }
        flushTurn(last: true)
        return collapseErrors(rows)
    }

    /// "Turn metadata" and "Per-turn change summary" for a finished turn.
    private static func turnEnd(_ turn: [ChatItem], final: AssistantMessage, start: Date?,
                                prefs: DisplayPrefs, cwd: String?) -> ChatRow? {
        var meta: String?
        if prefs.bool("turnMetadata") {
            var parts: [String] = []
            if let m = final.model { parts.append(SessionRow.shortModel(m)) }
            if let start, let end = final.timestamp, end > start {
                parts.append(ToolLine.duration(end.timeIntervalSince(start) * 1000))
            }
            if !parts.isEmpty { meta = parts.joined(separator: " · ") }
        }
        var files: [ChangedFile] = []
        if prefs.bool("changeSummaryTable") {
            var totals: [String: (Int, Int)] = [:]
            var order: [String] = []
            for case .tool(let t) in turn where !t.isError && DisplayPrefs.toolCategory(t.name) == "edit" {
                guard let path = t.filePath, let stats = t.diffStats else { continue }
                if let cwd, !cwd.isEmpty, path.hasPrefix("/"), !path.hasPrefix(cwd.hasSuffix("/") ? cwd : cwd + "/"),
                   !prefs.bool("showOutOfCwdSessionDiffs") { continue }
                if totals[path] == nil { order.append(path) }
                let prev = totals[path] ?? (0, 0)
                totals[path] = (prev.0 + stats.added, prev.1 + stats.removed)
            }
            files = order.map { ChangedFile(path: $0, added: totals[$0]!.0, removed: totals[$0]!.1) }
        }
        guard meta != nil || !files.isEmpty else { return nil }
        return .turnEnd(id: "turnend-" + final.id, meta: meta, files: files)
    }

    /// The error row a Retry button belongs on: the latest row, if it is an error.
    /// Non-error notices after it (warnings from extensions) don't count.
    static func retryTarget(_ rows: [ChatRow]) -> String? {
        for row in rows.reversed() {
            switch row {
            case .item(.assistant(let m)) where m.text.isEmpty && m.errorMessage != nil: return row.id
            case .item(.notice(let n)) where n.kind == .error: return row.id
            case .item(.notice): continue
            default: return nil
            }
        }
        return nil
    }

    /// A retry chain produces the same error once per attempt plus a "gave up" notice.
    /// Keep one error per run: the "gave up" notice if there is one, else the latest.
    /// Other notices (warnings, info) don't end a run; anything else does.
    static func collapseErrors(_ rows: [ChatRow]) -> [ChatRow] {
        func errorText(_ row: ChatRow) -> String? {
            switch row {
            case .item(.assistant(let m)) where m.text.isEmpty: return m.errorMessage
            case .item(.notice(let n)) where n.kind == .error: return n.text
            default: return nil
            }
        }
        var out: [ChatRow] = []
        var runIndex: Int?
        for row in rows {
            if let text = errorText(row) {
                if let i = runIndex, let previous = errorText(out[i]) {
                    let previousIsFinal = previous.hasPrefix("Gave up retrying")
                    if text.hasPrefix("Gave up retrying") || !previousIsFinal { out[i] = row }
                    continue
                }
                runIndex = out.count
                out.append(row)
            } else {
                if case .item(.notice) = row {} else { runIndex = nil }
                out.append(row)
            }
        }
        return out
    }
}

struct ChatRowView: View {
    let row: ChatRow
    let showThinking: Bool
    var live = false
    /// Part of the newest turn: its reasoning starts open…
    var latest = false
    /// …and so does its work, unless "Keep tool groups collapsed" is on.
    var expandWork = false
    var loadingEarlier = false
    var onLoadEarlier: () -> Void = {}
    /// Set on the failed turn's error row: shows a Retry button there.
    var onRetry: (() -> Void)? = nil
    /// Long-press "Send again" on the user's own messages.
    var onSendAgain: ((String) -> Void)? = nil

    var body: some View {
        switch row {
        case .activity(_, let steps):
            ActivityGroupView(steps: steps, live: live, showThinking: showThinking, startExpanded: expandWork)
        case .item(.user(let m)): UserBubble(message: m, onSendAgain: onSendAgain)
        case .item(.assistant(let m)):
            AssistantBlock(message: m, showThinking: showThinking, onRetry: onRetry)
        case .item(.tool(let t)):
            ActivityGroupView(steps: [.tool(t)], live: live, showThinking: showThinking, startExpanded: latest)
        case .item(.notice(let n)) where n.kind == .gap:
            GapRow(count: Int(n.text) ?? 0, loading: loadingEarlier, onLoad: onLoadEarlier)
        case .item(.notice(let n)) where n.kind == .marker:
            MarkerRow(text: n.text)
        case .item(.notice(let n)): NoticeRow(notice: n, onRetry: onRetry)
        case .turnEnd(_, let meta, let files): TurnEndView(meta: meta, files: files)
        }
    }
}

struct NoticeRow: View {
    let notice: Notice
    var onRetry: (() -> Void)? = nil

    var body: some View {
        let (icon, tint): (String, Color) = switch notice.kind {
        case .error: ("exclamationmark.octagon.fill", Theme.danger)
        case .warning: ("exclamationmark.triangle.fill", Theme.working)
        case .success: ("checkmark.circle.fill", Theme.ok)
        case .info, .marker, .gap: ("info.circle", .secondary)
        }
        let tinted = ![.info, .marker, .gap].contains(notice.kind)
        HStack(alignment: .center, spacing: 10) {
            Label(notice.text, systemImage: icon)
                .font(.footnote)
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let onRetry {
                Button(action: onRetry) {
                    Label("Retry", systemImage: "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .foregroundStyle(.white)
                        .background(tint, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(radius: 12, fill: tinted ? tint.opacity(0.08) : Theme.sunken,
                  stroke: tinted ? tint.opacity(0.25) : .clear)
    }
}

struct UserBubble: View {
    let message: UserMessage
    var onSendAgain: ((String) -> Void)? = nil

    var body: some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .leading, spacing: 6) {
                Text(message.text)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                if message.imageCount > 0 {
                    Label("\(message.imageCount) image\(message.imageCount == 1 ? "" : "s")", systemImage: "photo")
                        .font(.caption)
                        .foregroundStyle(Theme.onAccent.opacity(0.8))
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .foregroundStyle(Theme.onAccent)
            .tint(Theme.onAccent)
            .background(Theme.bubble, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
                if let onSendAgain, !message.text.isEmpty {
                    Button("Send again", systemImage: "arrow.clockwise") { onSendAgain(message.text) }
                }
            }
        }
        .padding(.top, 6)
    }
}

struct AssistantBlock: View {
    let message: AssistantMessage
    let showThinking: Bool
    var onRetry: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showThinking && !message.thinking.isEmpty {
                ThinkingView(message: message)
            }
            if !message.text.isEmpty {
                MarkdownText(text: message.text)
            }
            if let err = message.errorMessage {
                NoticeRow(notice: Notice(id: message.id + "-err", kind: .error, text: err), onRetry: onRetry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The model's reasoning. Folded by default; while it streams it shows in a small box of a
/// fixed height that stays on its newest line (the chat never moves with it), and folds again
/// by itself once it is complete — unless it was opened by hand.
struct ThinkingView: View {
    let message: AssistantMessage
    @State private var openedByHand = false
    @State private var contentHeight: CGFloat = 0
    @Environment(\.displayPrefs) private var prefs

    /// Height of the live box (about six lines) and of an opened finished thought.
    static let liveHeight: CGFloat = 112
    static let openHeight: CGFloat = 260

    init(message: AssistantMessage) { self.message = message }

    var body: some View {
        // "Keep reasoning open until turn ends" keeps it open while the answer streams too.
        let live = message.streaming && (message.text.isEmpty || prefs.bool("keepReasoningOpenUntilTurnEnds"))
        let open = openedByHand || live
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withChatMotion(prefs) { openedByHand.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkle").font(.caption)
                    Text(live ? "Thinking…" : "Thought").font(.subheadline)
                        .accessibilityIdentifier(live ? "chat-thinking" : "chat-thought")
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("thought-toggle")
            if open {
                HStack(alignment: .top, spacing: 12) {
                    Capsule().fill(Theme.stroke).frame(width: 3)
                    reasoning(cap: live ? Self.liveHeight : Self.openHeight)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("thought-body")
            }
        }
    }

    private var text: some View {
        Text(message.thinking)
            .font(.footnote)
            .lineSpacing(3)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Inline reasoning flow" shows a finished thought in full; a live one is always boxed.
    @ViewBuilder private func reasoning(cap: CGFloat) -> some View {
        if prefs.bool("reasoningInlineFlow") && !message.streaming {
            text
        } else {
            ScrollView {
                text.background {
                    GeometryReader { g in Color.clear.preference(key: ThoughtHeightKey.self, value: g.size.height) }
                }
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .frame(height: min(max(contentHeight, 18), cap))
            .onPreferenceChange(ThoughtHeightKey.self) { contentHeight = $0 }
        }
    }
}

private struct ThoughtHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: - Tools

/// The work behind one agent turn. A handful of tool calls is listed
/// inline; anything longer collapses behind a "Worked for …" header (the
/// latest steps stay visible while the agent is still going).
struct ActivityGroupView: View {
    let steps: [ChatItem]
    let live: Bool
    let showThinking: Bool
    @State private var expanded: Bool

    /// The newest turn's work starts open (unless "Keep tool groups collapsed"); older turns
    /// start folded. Steps are appended in place — no sliding window that makes rows jump.
    init(steps: [ChatItem], live: Bool, showThinking: Bool, startExpanded: Bool = false) {
        self.steps = steps
        self.live = live
        self.showThinking = showThinking
        _expanded = State(initialValue: startExpanded)
    }
    @State private var detailId: String?
    @Environment(\.displayPrefs) private var prefs

    private var tools: [ToolCall] {
        steps.compactMap { step -> ToolCall? in
            if case .tool(let t) = step { return t }
            return nil
        }
    }
    /// One row per tool call; consecutive notes share one row.
    enum Segment: Identifiable {
        case tool(ToolCall)
        case notes([AssistantMessage])
        var id: String {
            switch self {
            case .tool(let t): "tool-" + t.id
            case .notes(let n): "notes-" + (n.first?.id ?? "")
            }
        }
    }

    static func segments(_ steps: [ChatItem]) -> [Segment] {
        var out: [Segment] = []
        for step in steps {
            switch step {
            case .tool(let t): out.append(.tool(t))
            case .assistant(let m):
                if case .notes(let prev)? = out.last { out[out.count - 1] = .notes(prev + [m]) }
                else { out.append(.notes([m])) }
            default: break
            }
        }
        return out
    }

    private var collapsible: Bool { steps.count > 3 || tools.count != steps.count }
    private var visible: [Segment] {
        let all = Self.segments(steps)
        return !collapsible || expanded ? all : []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if collapsible {
                Button {
                    withChatMotion(prefs) { expanded.toggle() }
                } label: { header }
                .buttonStyle(.plain)
            }
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, segment in
                if index > 0 || collapsible { Rectangle().fill(Theme.stroke).frame(height: 1) }
                segmentView(segment)
            }
        }
        .card(radius: 14)
        .sheet(isPresented: Binding(get: { detailId != nil }, set: { if !$0 { detailId = nil } })) {
            if let tool = tools.first(where: { $0.id == detailId }) {
                ToolDetailView(tool: tool)
            }
        }
    }

    @ViewBuilder private func segmentView(_ segment: Segment) -> some View {
        switch segment {
        case .tool(let call):
            Button { detailId = call.id } label: {
                VStack(alignment: .leading, spacing: 0) {
                    ToolLine(tool: call)
                    if call.running, !call.output.isEmpty, prefs.bool("toolResults") {
                        Text(ToolLine.outputTail(call.output))
                            .font(.system(size: 12, design: .monospaced))
                            .lineSpacing(2)
                            .foregroundStyle(.secondary)
                            .lineLimit(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Theme.sunken, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(.horizontal, 12)
                            .padding(.bottom, 11)
                    }
                    if !call.images.isEmpty {
                        ToolImageStrip(images: call.images, height: 96)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 11)
                    }
                }
            }
            .buttonStyle(.plain)
        case .notes(let notes):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(notes, id: \.id) { m in
                    if showThinking, !m.thinking.isEmpty { ThinkingView(message: m) }
                    if !m.text.isEmpty { MarkdownText(text: m.text).font(.subheadline) }
                    if let err = m.errorMessage {
                        Label(err, systemImage: "exclamationmark.circle.fill")
                            .font(.footnote).foregroundStyle(Theme.danger)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
        }
    }

    private var header: some View {
        let failed = tools.filter(\.isError).count
        let total = tools.compactMap(\.durationMs).reduce(0, +)
        return HStack(spacing: 10) {
            Group {
                if live {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
                }
            }
            .frame(width: 20)
            Text(live ? "Working" : total >= 1000 ? "Worked for \(ToolLine.duration(total))" : "Worked")
                .font(.subheadline.weight(.medium))
            if !tools.isEmpty {
                Text("\(tools.count) step\(tools.count == 1 ? "" : "s")")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if failed > 0 {
                Text("\(failed) failed").font(.footnote).foregroundStyle(Theme.danger)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

struct ToolLine: View {
    let tool: ToolCall

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 20)
            Text(Self.verb(tool.name, running: tool.running)).font(.subheadline.weight(.medium)).layoutPriority(1)
            Text(Self.detail(tool))
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            if let stats = tool.diffStats, stats.added + stats.removed > 0 {
                DiffStatsLabel(added: stats.added, removed: stats.removed)
            }
            if tool.running, let start = tool.startedAt {
                Text(start, style: .timer).font(.footnote.monospacedDigit()).foregroundStyle(Theme.working)
            } else if let ms = tool.durationMs {
                Text(Self.duration(ms)).font(.footnote.monospacedDigit()).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        if tool.running {
            ProgressView().controlSize(.small)
        } else if tool.isError {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.danger)
        } else {
            Image(systemName: Self.symbol(tool.name)).foregroundStyle(.secondary)
        }
    }

    /// One-line description: commands lose their leading `cd … &&`, paths keep their last two components.
    static func detail(_ tool: ToolCall) -> String {
        if let command = tool.args?["command"]?.string {
            var line = firstLine(command)
            if line.hasPrefix("cd "), let r = line.range(of: " && ") ?? line.range(of: "; ") {
                let rest = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { line = rest }
            }
            return line
        }
        if let path = tool.args?["path"]?.string ?? tool.args?["file_path"]?.string {
            let parts = path.split(separator: "/")
            return parts.count > 2 ? "…/" + parts.suffix(2).joined(separator: "/") : path
        }
        return firstLine(tool.summary)
    }

    static func firstLine(_ s: String) -> String {
        s.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
    }

    static func verb(_ name: String, running: Bool = false) -> String {
        switch name.lowercased() {
        case "bash": running ? "Running" : "Ran"
        case "read": running ? "Reading" : "Read"
        case "write": running ? "Writing" : "Wrote"
        case "edit": running ? "Editing" : "Edited"
        case "grep", "find": running ? "Searching" : "Searched"
        case "ls": running ? "Listing" : "Listed"
        case "ask_user": running ? "Asking" : "Asked"
        default: name
        }
    }

    /// Last few lines of a running tool's output, for the live preview.
    static func outputTail(_ output: String, lines: Int = 6) -> String {
        output.split(separator: "\n", omittingEmptySubsequences: true).suffix(lines).joined(separator: "\n")
    }

    static func symbol(_ name: String) -> String {
        switch name.lowercased() {
        case "bash": "terminal"
        case "read": "doc.text"
        case "write", "edit": "pencil.line"
        case "grep", "find", "ls": "magnifyingglass"
        case "ask_user": "questionmark.bubble"
        default: "wrench.and.screwdriver"
        }
    }

    static func duration(_ ms: Double) -> String {
        ms < 1000 ? "\(Int(ms))ms" : ms < 60_000 ? String(format: "%.1fs", ms / 1000)
            : ms < 3_600_000 ? "\(Int(ms / 60_000))m \(Int(ms / 1000) % 60)s"
            : "\(Int(ms / 3_600_000))h \(Int(ms / 60_000) % 60)m"
    }
}

struct ToolDetailView: View {
    let tool: ToolCall
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 8) {
                        if tool.running {
                            Chip(icon: "circle.dotted", text: "Running", tint: Theme.working)
                        } else if tool.isError {
                            Chip(icon: "exclamationmark.circle.fill", text: "Failed", tint: Theme.danger)
                        } else {
                            Chip(icon: "checkmark.circle.fill", text: "Done", tint: Theme.ok)
                        }
                        if let ms = tool.durationMs { Chip(icon: "clock", text: ToolLine.duration(ms)) }
                    }
                    if let path = tool.filePath {
                        Label(path, systemImage: "doc")
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if let lines = tool.diffLines, !lines.isEmpty {
                        section("Changes") { DiffView(lines: lines) }
                    } else if tool.name.lowercased() == "write", let content = tool.args?["content"]?.string {
                        section("Content") { CodeBlock(code: content) }
                    } else if let input {
                        section("Input") { CodeBlock(language: input.language, code: input.text) }
                    }
                    if !tool.images.isEmpty {
                        section("Images") { ToolImageStrip(images: tool.images, height: 180) }
                    }
                    if !tool.output.isEmpty {
                        section("Output") {
                            CodeBlock(code: tool.output.count > 20_000 ? "…" + String(tool.output.suffix(20_000)) : tool.output)
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(tool.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private var input: (language: String, text: String)? {
        guard let args = tool.args else { return nil }
        if let command = args["command"]?.string { return ("bash", command) }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? enc.encode(args), let text = String(data: data, encoding: .utf8), text != "{}" else {
            return nil
        }
        return ("json", text)
    }
}

/// Shown under the transcript while the agent is mid-turn.
struct WorkingIndicator: View {
    let label: String
    @State private var on = false

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Theme.working).frame(width: 9, height: 9)
                .scaleEffect(on ? 1 : 0.55)
                .opacity(on ? 1 : 0.45)
            Text(label).font(.subheadline).foregroundStyle(.secondary)
                .accessibilityIdentifier(label == "Thinking…" ? "chat-thinking" : "chat-working")
        }
        .padding(.vertical, 4)
        .onAppear { withAnimation(.easeInOut(duration: 0.8).repeatForever()) { on = true } }
    }
}

/// Centred divider, e.g. "Context compacted".
struct MarkerRow: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Theme.stroke).frame(height: 1)
            Label(text, systemImage: "arrow.down.right.and.arrow.up.left")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
            Rectangle().fill(Theme.stroke).frame(height: 1)
        }
        .padding(.vertical, 4)
    }
}

/// Older history the server didn't send, with a way to fetch it.
struct GapRow: View {
    let count: Int
    let loading: Bool
    let onLoad: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Theme.stroke).frame(height: 1)
            Button(action: onLoad) {
                HStack(spacing: 6) {
                    if loading { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.up") }
                    Text("Load earlier messages")
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Theme.sunken, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(loading)
            .fixedSize()
            Rectangle().fill(Theme.stroke).frame(height: 1)
        }
        .padding(.vertical, 4)
    }
}

/// Above the composer while pi waits to retry a failed provider call.
struct RetryBanner: View {
    let retry: RetryState

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ProgressView().controlSize(.small).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(retry.maxAttempts > 0 ? "Retrying (\(retry.attempt)/\(retry.maxAttempts))" : "Retrying")
                    if let at = retry.nextAttemptAt, at > .now {
                        Text("in")
                        Text(at, style: .timer).monospacedDigit()
                    }
                }
                .font(.subheadline.weight(.medium))
                Text(retry.reason).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .card(radius: 16, fill: Theme.working.opacity(0.08), stroke: Theme.working.opacity(0.25))
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }
}

/// Model · duration, and a compact table of the files the turn changed.
struct TurnEndView: View {
    let meta: String?
    let files: [ChatRow.ChangedFile]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !files.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(files.enumerated()), id: \.element.path) { i, f in
                        if i > 0 { Rectangle().fill(Theme.stroke).frame(height: 1) }
                        HStack(spacing: 8) {
                            Image(systemName: "doc").font(.caption).foregroundStyle(.secondary)
                            Text(Self.short(f.path)).font(.system(.footnote, design: .monospaced))
                                .lineLimit(1).truncationMode(.head)
                            Spacer(minLength: 6)
                            DiffStatsLabel(added: f.added, removed: f.removed)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                }
                .card(radius: 12)
            }
            if let meta {
                Text(meta).font(.caption).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func short(_ path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.count > 3 ? "…/" + parts.suffix(3).joined(separator: "/") : path
    }
}
