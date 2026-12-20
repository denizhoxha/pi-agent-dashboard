import SwiftUI

struct ChatItemView: View {
    let item: ChatItem
    let showThinking: Bool

    var body: some View {
        switch item {
        case .user(let m): UserBubble(message: m)
        case .assistant(let m): AssistantBlock(message: m, showThinking: showThinking)
        case .tool(let t): ToolRow(tool: t)
        case .notice(let n):
            Label(n.text, systemImage: n.kind == .error ? "exclamationmark.octagon.fill" : "info.circle")
                .font(.footnote)
                .foregroundStyle(n.kind == .error ? .red : .secondary)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((n.kind == .error ? Color.red : Color.secondary).opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

struct UserBubble: View {
    let message: UserMessage

    var body: some View {
        HStack {
            Spacer(minLength: 40)
            VStack(alignment: .trailing, spacing: 4) {
                Text(message.text)
                    .textSelection(.enabled)
                if message.imageCount > 0 {
                    Label("\(message.imageCount) image\(message.imageCount == 1 ? "" : "s")", systemImage: "photo")
                        .font(.caption)
                }
            }
            .padding(10)
            .foregroundStyle(.white)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

struct AssistantBlock: View {
    let message: AssistantMessage
    let showThinking: Bool
    @State private var thinkingExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showThinking && !message.thinking.isEmpty {
                DisclosureGroup(isExpanded: $thinkingExpanded) {
                    Text(message.thinking)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    Label(message.streaming && message.text.isEmpty ? "Thinking…" : "Reasoning",
                          systemImage: "brain")
                        .font(.caption)
                        .foregroundStyle(.purple)
                }
                .onAppear { thinkingExpanded = message.streaming && message.text.isEmpty }
            }
            if !message.text.isEmpty {
                MarkdownText(text: message.text)
            } else if message.streaming && message.thinking.isEmpty {
                TypingIndicator()
            }
            if let err = message.errorMessage {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Lightweight markdown: inline styling via AttributedString, fenced code
/// blocks rendered as scrollable monospaced boxes.
struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let s):
                    Text(Self.attributed(s)).textSelection(.enabled)
                case .code(let lang, let code):
                    VStack(alignment: .leading, spacing: 2) {
                        if !lang.isEmpty { Text(lang).font(.caption2).foregroundStyle(.secondary) }
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(code).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    enum Block { case prose(String), code(String, String) }

    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var prose: [Substring] = []
        var code: [Substring] = []
        var lang = ""
        var inCode = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if inCode {
                    out.append(.code(lang, code.joined(separator: "\n")))
                    code = []
                } else {
                    if !prose.isEmpty { out.append(.prose(prose.joined(separator: "\n"))); prose = [] }
                    lang = line.trimmingCharacters(in: .whitespaces).dropFirst(3).trimmingCharacters(in: .whitespaces)
                }
                inCode.toggle()
            } else if inCode {
                code.append(line)
            } else {
                prose.append(line)
            }
        }
        if inCode { out.append(.code(lang, code.joined(separator: "\n"))) }
        if !prose.isEmpty { out.append(.prose(prose.joined(separator: "\n"))) }
        return out
    }

    static func attributed(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}

struct ToolRow: View {
    let tool: ToolCall
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    icon
                    Text(tool.name).font(.caption.bold())
                    Text(tool.summary).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    if tool.running, let start = tool.startedAt {
                        Text(start, style: .timer).font(.caption2.monospacedDigit()).foregroundStyle(.orange)
                    } else if let ms = tool.durationMs {
                        Text(Self.duration(ms)).font(.caption2).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right").font(.caption2)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)
            if expanded {
                if let args = tool.args, tool.summary != args.compactText {
                    Text(args.compactText).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if !tool.output.isEmpty {
                    ScrollView([.horizontal, .vertical]) {
                        Text(tool.output.count > 20_000 ? String(tool.output.suffix(20_000)) : tool.output)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 260)
                }
            }
        }
        .padding(8)
        .background((tool.isError ? Color.red : Color.secondary).opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var icon: some View {
        if tool.running {
            ProgressView().controlSize(.mini)
        } else if tool.isError {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red).font(.caption)
        } else {
            Image(systemName: Self.symbol(tool.name)).foregroundStyle(.secondary).font(.caption)
        }
    }

    static func symbol(_ name: String) -> String {
        switch name.lowercased() {
        case "bash": "terminal"
        case "read": "doc.text"
        case "write", "edit": "pencil"
        case "grep", "find", "ls": "magnifyingglass"
        case "ask_user": "questionmark.bubble"
        default: "wrench.and.screwdriver"
        }
    }

    static func duration(_ ms: Double) -> String {
        ms < 1000 ? "\(Int(ms))ms" : ms < 60_000 ? String(format: "%.1fs", ms / 1000) : "\(Int(ms / 60_000))m \(Int(ms / 1000) % 60)s"
    }
}

struct TypingIndicator: View {
    @State private var phase = 0.0
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3) { i in
                Circle().frame(width: 6, height: 6)
                    .opacity(0.3 + 0.7 * abs(sin(phase + Double(i) * 0.6)))
            }
        }
        .foregroundStyle(.secondary)
        .onAppear { withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { phase = .pi } }
    }
}
