import PhotosUI
import SwiftUI
import UIKit

/// Suggestions above the composer for "/command" and "@file".
struct ComposerSuggestions: View {
    let query: ComposerQuery
    let commands: [SlashCommand]
    let files: [FileSuggestion]
    let onPick: (String) -> Void

    var body: some View {
        let rows: [(id: String, title: String, detail: String?, icon: String, value: String)] = switch query {
        case .command:
            commands.prefix(8).map { ($0.id, "/" + $0.name, $0.description, icon(for: $0.source), $0.name) }
        case .file:
            files.prefix(8).map { ($0.id, $0.path, nil, $0.isDirectory ? "folder" : "doc", $0.path + ($0.isDirectory && !$0.path.hasSuffix("/") ? "/" : "")) }
        }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                    if i > 0 { Rectangle().fill(Theme.stroke).frame(height: 1) }
                    Button { onPick(row.value) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: row.icon).foregroundStyle(.secondary).frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.title).font(.system(.subheadline, design: .monospaced)).lineLimit(1)
                                if let d = row.detail, !d.isEmpty {
                                    Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .card(radius: 16)
            .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
            .padding(.horizontal, 12)
            .padding(.top, 6)
        }
    }

    private func icon(for source: String) -> String {
        switch source {
        case "skill": "sparkles"
        case "prompt": "text.quote"
        case "extension": "puzzlepiece.extension"
        default: "command"
        }
    }
}

/// Thumbnails of images attached to the next prompt.
struct AttachmentStrip: View {
    @Binding var images: [PromptImage]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(images) { img in
                    ZStack(alignment: .topTrailing) {
                        if let ui = Data(base64Encoded: img.data).flatMap(UIImage.init(data:)) {
                            Image(uiImage: ui).resizable().scaledToFill()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        Button { images.removeAll { $0.id == img.id } } label: {
                            Image(systemName: "xmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .offset(x: 5, y: -5)
                        .accessibilityLabel("Remove image")
                    }
                }
            }
            .padding(.top, 6)
            .padding(.horizontal, 4)
        }
    }
}

enum ImageEncoder {
    /// JPEG, longest side at most 1600 px, so attachments stay small on mobile links.
    static func encode(_ data: Data) -> PromptImage? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, 1600 / max(longest, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.8) else { return nil }
        return PromptImage(mimeType: "image/jpeg", data: jpeg.base64EncodedString())
    }
}
