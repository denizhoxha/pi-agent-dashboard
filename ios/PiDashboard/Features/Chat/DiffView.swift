import SwiftUI
import UIKit

struct DiffLine: Hashable {
    enum Kind: Hashable { case context, add, remove, hunk }
    var kind: Kind
    var text: String
}

/// Line diffs for edit tools: either parsed from a unified diff the server
/// computed, or built from the tool's old/new text.
enum LineDiff {
    static func parse(unified: String) -> [DiffLine] {
        unified.split(separator: "\n", omittingEmptySubsequences: false).compactMap { raw in
            let line = String(raw)
            if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff ") || line.hasPrefix("index ") {
                return nil
            }
            if line.hasPrefix("@@") { return DiffLine(kind: .hunk, text: line) }
            if line.hasPrefix("+") { return DiffLine(kind: .add, text: String(line.dropFirst())) }
            if line.hasPrefix("-") { return DiffLine(kind: .remove, text: String(line.dropFirst())) }
            if line.hasPrefix("\\") { return nil }   // "\ No newline at end of file"
            return DiffLine(kind: .context, text: line.hasPrefix(" ") ? String(line.dropFirst()) : line)
        }
    }

    static func unified(old: String, new: String, context: Int = 3) -> [DiffLine] {
        let a = old.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let b = new.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let all = diff(a, b)
        // Keep changed lines plus `context` lines around them; mark the gaps.
        var keep = [Bool](repeating: false, count: all.count)
        for (i, line) in all.enumerated() where line.kind != .context {
            for j in max(0, i - context)...min(all.count - 1, i + context) { keep[j] = true }
        }
        var out: [DiffLine] = []
        var lastKept: Int?
        for (i, line) in all.enumerated() where keep[i] {
            if let last = lastKept, i > last + 1 { out.append(DiffLine(kind: .hunk, text: "⋯")) }
            out.append(line)
            lastKept = i
        }
        return out
    }

    /// Longest-common-subsequence line diff. Very large inputs fall back to remove-all/add-all.
    private static func diff(_ a: [String], _ b: [String]) -> [DiffLine] {
        guard a.count * b.count <= 400_000 else {
            return a.map { DiffLine(kind: .remove, text: $0) } + b.map { DiffLine(kind: .add, text: $0) }
        }
        var lcs = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        if !a.isEmpty, !b.isEmpty {
            for i in stride(from: a.count - 1, through: 0, by: -1) {
                for j in stride(from: b.count - 1, through: 0, by: -1) {
                    lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
                }
            }
        }
        var out: [DiffLine] = []
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                out.append(DiffLine(kind: .context, text: a[i])); i += 1; j += 1
            } else if lcs[i + 1][j] >= lcs[i][j + 1] {
                out.append(DiffLine(kind: .remove, text: a[i])); i += 1
            } else {
                out.append(DiffLine(kind: .add, text: b[j])); j += 1
            }
        }
        while i < a.count { out.append(DiffLine(kind: .remove, text: a[i])); i += 1 }
        while j < b.count { out.append(DiffLine(kind: .add, text: b[j])); j += 1 }
        return out
    }
}

extension ToolCall {
    /// The change an edit tool made, if it can be shown as a diff.
    var diffLines: [DiffLine]? {
        if let diff, !diff.isEmpty { return LineDiff.parse(unified: diff) }
        guard ["edit", "multiedit"].contains(name.lowercased()), let args else { return nil }
        if let old = args["oldText"]?.string ?? args["old_string"]?.string,
           let new = args["newText"]?.string ?? args["new_string"]?.string {
            return LineDiff.unified(old: old, new: new)
        }
        if let edits = args["edits"]?.array {
            var out: [DiffLine] = []
            for edit in edits {
                guard let old = edit["oldText"]?.string ?? edit["old_string"]?.string,
                      let new = edit["newText"]?.string ?? edit["new_string"]?.string else { continue }
                if !out.isEmpty { out.append(DiffLine(kind: .hunk, text: "⋯")) }
                out += LineDiff.unified(old: old, new: new)
            }
            return out.isEmpty ? nil : out
        }
        return nil
    }

    var diffStats: (added: Int, removed: Int)? {
        guard let lines = diffLines else { return nil }
        return (lines.filter { $0.kind == .add }.count, lines.filter { $0.kind == .remove }.count)
    }

    /// File a write/edit/read tool worked on.
    var filePath: String? { args?["path"]?.string ?? args?["file_path"]?.string }
}

struct DiffView: View {
    let lines: [DiffLine]

    var body: some View {
        // Lines wrap rather than scroll sideways, so the coloured bands span the full width.
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(marker(line.kind)).frame(width: 10)
                    Text(line.text.isEmpty ? " " : line.text)
                }
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(foreground(line.kind))
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { Rectangle().fill(background(line.kind)) }
            }
        }
        .padding(.vertical, 6)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 12, fill: Theme.sunken)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func marker(_ k: DiffLine.Kind) -> String {
        switch k { case .add: "+"; case .remove: "−"; default: " " }
    }
    private func foreground(_ k: DiffLine.Kind) -> Color {
        switch k { case .add: Theme.ok; case .remove: Theme.danger; case .hunk: .secondary; case .context: Theme.ink }
    }
    private func background(_ k: DiffLine.Kind) -> Color {
        switch k { case .add: Theme.ok.opacity(0.12); case .remove: Theme.danger.opacity(0.12); default: .clear }
    }
}

/// "+3 −1" badge for edit rows.
struct DiffStatsLabel: View {
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: 5) {
            if added > 0 { Text("+\(added)").foregroundStyle(Theme.ok) }
            if removed > 0 { Text("−\(removed)").foregroundStyle(Theme.danger) }
        }
        .font(.footnote.monospacedDigit().weight(.medium))
        .accessibilityLabel("\(added) added, \(removed) removed")
    }
}

/// Thumbnails for images a tool returned (screenshots, read image files).
struct ToolImageStrip: View {
    let images: [ToolImage]
    var height: CGFloat = 120
    @State private var zoomed: ToolImage?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                    if image.data.isEmpty {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Theme.sunken)
                            .frame(width: height * 0.7, height: height)
                            .overlay(ProgressView())
                            .accessibilityLabel("Image loading")
                    } else if let ui = image.uiImage {
                        Button { zoomed = image } label: {
                            Image(uiImage: ui)
                                .resizable()
                                .scaledToFit()
                                .frame(height: height)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.stroke))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Image from tool")
                    }
                }
            }
        }
        .sheet(item: $zoomed) { image in
            NavigationStack {
                ScrollView([.horizontal, .vertical]) {
                    if let ui = image.uiImage {
                        Image(uiImage: ui).resizable().scaledToFit()
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .background(Theme.background.ignoresSafeArea())
                .navigationTitle("Image")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { zoomed = nil } }
                }
            }
        }
    }
}

extension ToolImage: Identifiable {
    var id: Int { hashValue }
    var uiImage: UIImage? { Data(base64Encoded: data).flatMap(UIImage.init(data:)) }
}
