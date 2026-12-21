import SwiftUI

/// Block-level markdown the agents actually emit: paragraphs, headings, lists
/// (bullet / numbered / task, nested), tables, quotes, rules and fenced code.
/// Inline styling is delegated to `AttributedString(markdown:)`.
enum MarkdownDocument {
    enum Marker: Equatable { case bullet, number(String), task(Bool) }

    struct ListItem: Equatable {
        var indent: Int
        var marker: Marker
        var text: String
    }

    enum Block: Equatable {
        case paragraph(String)
        case heading(level: Int, text: String)
        case code(language: String, code: String)
        case list([ListItem])
        case quote(String)
        case table(header: [String], rows: [[String]])
        case rule
    }

    static func parse(_ text: String) -> [Block] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [Block] = []
        var para: [String] = []
        func flush() {
            if !para.isEmpty { blocks.append(.paragraph(para.joined(separator: "\n"))); para = [] }
        }
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                let fence = String(trimmed.prefix(3))
                let lang = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i]); i += 1
                }
                i += 1
                blocks.append(.code(language: lang, code: code.joined(separator: "\n")))
                continue
            }
            if trimmed.isEmpty { flush(); i += 1; continue }
            if let h = heading(trimmed) { flush(); blocks.append(h); i += 1; continue }
            if isRule(trimmed) { flush(); blocks.append(.rule); i += 1; continue }
            if trimmed.hasPrefix("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                flush()
                let header = cells(trimmed)
                var rows: [[String]] = []
                i += 2
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(cells(lines[i])); i += 1
                }
                blocks.append(.table(header: header, rows: rows))
                continue
            }
            if trimmed.hasPrefix(">") {
                flush()
                var quote: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    quote.append(t.dropFirst().trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.quote(quote.joined(separator: "\n")))
                continue
            }
            if listItem(line) != nil {
                flush()
                var items: [ListItem] = []
                while i < lines.count {
                    let cur = lines[i]
                    let t = cur.trimmingCharacters(in: .whitespaces)
                    if let item = listItem(cur) {
                        items.append(item); i += 1
                    } else if !t.isEmpty, cur.hasPrefix(" ") || cur.hasPrefix("\t"), !t.hasPrefix("```") {
                        items[items.count - 1].text += "\n" + t; i += 1
                    } else if t.isEmpty, i + 1 < lines.count, listItem(lines[i + 1]) != nil {
                        i += 1
                    } else {
                        break
                    }
                }
                let base = items.map(\.indent).min() ?? 0
                blocks.append(.list(items.map { ListItem(indent: $0.indent - base, marker: $0.marker, text: $0.text) }))
                continue
            }
            para.append(line)
            i += 1
        }
        flush()
        return blocks
    }

    private static func heading(_ t: String) -> Block? {
        let hashes = t.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = t.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        return .heading(level: hashes, text: rest.trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ t: String) -> Bool {
        let s = t.filter { $0 != " " }
        guard s.count >= 3, let first = s.first, "-*_".contains(first) else { return false }
        return s.allSatisfy { $0 == first }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.contains("-") && t.contains("|") && t.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func listItem(_ line: String) -> ListItem? {
        var spaces = 0
        var idx = line.startIndex
        while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
            spaces += line[idx] == "\t" ? 4 : 1
            idx = line.index(after: idx)
        }
        let rest = line[idx...]
        let indent = min(spaces / 2, 4)
        for bullet in ["- ", "* ", "+ "] where rest.hasPrefix(bullet) {
            let body = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
            for (box, done) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where body.hasPrefix(box) {
                return ListItem(indent: indent, marker: .task(done), text: String(body.dropFirst(4)))
            }
            return ListItem(indent: indent, marker: .bullet, text: body)
        }
        let digits = rest.prefix(while: \.isNumber)
        if (1...9).contains(digits.count) {
            let after = rest.dropFirst(digits.count)
            if after.hasPrefix(". ") || after.hasPrefix(") ") {
                return ListItem(indent: indent, marker: .number(String(digits)),
                                text: after.dropFirst(2).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }
}

struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(MarkdownDocument.parse(text).enumerated()), id: \.offset) { _, block in
                MarkdownBlockView(block: block)
            }
        }
    }

    /// Inline markdown with inline code given a monospaced chip look.
    static func inline(_ s: String) -> AttributedString {
        guard var out = try? AttributedString(
            markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return AttributedString(s)
        }
        let codeRanges = out.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }.map(\.range)
        for range in codeRanges {
            out[range].font = .system(.callout, design: .monospaced)
            out[range].backgroundColor = Theme.sunken
        }
        let linkRanges = out.runs.filter { $0.link != nil }.map(\.range)
        for range in linkRanges {
            out[range].foregroundColor = Theme.link
            out[range].underlineStyle = .single
        }
        return out
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownDocument.Block

    var body: some View {
        switch block {
        case .paragraph(let s):
            Text(MarkdownText.inline(s)).lineSpacing(4).textSelection(.enabled)
        case .heading(let level, let s):
            Text(MarkdownText.inline(s))
                .font(level <= 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, level <= 2 ? 6 : 2)
                .textSelection(.enabled)
        case .code(let lang, let code):
            CodeBlock(language: lang, code: code)
        case .list(let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        marker(item.marker)
                        Text(MarkdownText.inline(item.text)).lineSpacing(4).textSelection(.enabled)
                    }
                    .padding(.leading, CGFloat(item.indent) * 18)
                }
            }
        case .quote(let s):
            // A quote is part of the answer: accent bar, normal text, light card — so it never
            // looks like the model's (grey) reasoning.
            HStack(alignment: .top, spacing: 10) {
                Capsule().fill(Theme.accent.opacity(0.7)).frame(width: 3)
                Text(MarkdownText.inline(s)).lineSpacing(4).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .fixedSize(horizontal: false, vertical: true)
        case .table(let header, let rows):
            MarkdownTable(header: header, rows: rows)
        case .rule:
            Rectangle().fill(Theme.stroke).frame(height: 1).padding(.vertical, 4)
        }
    }

    @ViewBuilder private func marker(_ m: MarkdownDocument.Marker) -> some View {
        switch m {
        case .bullet:
            Text("•").foregroundStyle(.secondary).frame(minWidth: 14, alignment: .center)
        case .number(let n):
            Text(n + ".").monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 20, alignment: .trailing)
        case .task(let done):
            Image(systemName: done ? "checkmark.square.fill" : "square")
                .foregroundStyle(done ? Theme.ok : .secondary)
                .frame(minWidth: 20, alignment: .center)
        }
    }
}

struct MarkdownTable: View {
    let header: [String]
    let rows: [[String]]
    @State private var available: CGFloat = 330

    static let cellPadding: CGFloat = 12

    var body: some View {
        let widths = Self.columnWidths(header: header, rows: rows, available: available)
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                row(header, widths: widths)
                    .font(.subheadline.weight(.semibold))
                    .background { Rectangle().fill(Theme.sunken) }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in
                    Rectangle().fill(Theme.stroke).frame(height: 1)
                    row(cells, widths: widths).font(.subheadline)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .card(radius: 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Lay out for the space this transcript column really has (phone vs iPad).
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { available = g.size.width }
                    .onChange(of: g.size.width) { _, w in available = w }
            }
        }
    }

    private func row(_ cells: [String], widths: [CGFloat]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(widths.enumerated()), id: \.offset) { c, width in
                Text(MarkdownText.inline(c < cells.count ? cells[c] : ""))
                    .textSelection(.enabled)
                    .frame(width: width, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Self.cellPadding)
                    .padding(.vertical, 9)
            }
        }
    }

    /// Width a cell needs on one line, measured with the fonts it renders in.
    static func naturalWidth(_ cell: String) -> CGFloat {
        let body = UIFont.preferredFont(forTextStyle: .subheadline)
        let code = UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
        var width: CGFloat = 0
        for (i, part) in cell.components(separatedBy: "`").enumerated() {
            let plain = part.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            width += (plain as NSString).size(withAttributes: [.font: i % 2 == 1 ? code : body]).width
        }
        return ceil(width) + 2
    }

    /// Columns get their measured width; when the table is wider than the space available,
    /// prose columns wrap first (code / file-name columns keep their width as long as they can).
    static func columnWidths(header: [String], rows: [[String]], available: CGFloat) -> [CGFloat] {
        let columns = max(header.count, rows.map(\.count).max() ?? 0)
        guard columns > 0 else { return [] }
        let all = [header] + rows
        var widths: [CGFloat] = (0..<columns).map { c in
            let longest = all.map { $0.count > c ? naturalWidth($0[c]) : 0 }.max() ?? 0
            return min(max(available * 0.6, 240), max(36, longest))
        }
        let isCode = (0..<columns).map { c in all.contains { $0.count > c && $0[c].contains("`") } }
        let target = max(available - CGFloat(columns) * cellPadding * 2 - 2, CGFloat(columns) * 80)
        while widths.reduce(0, +) > target {
            let candidates = widths.indices.filter { widths[$0] > 120 }
            guard let widest = candidates.filter({ !isCode[$0] }).max(by: { widths[$0] < widths[$1] })
                ?? candidates.max(by: { widths[$0] < widths[$1] }) else { break }
            widths[widest] -= min(10, widths.reduce(0, +) - target)
        }
        return widths
    }
}
