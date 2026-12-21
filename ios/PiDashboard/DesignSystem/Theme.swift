import SwiftUI
import UIKit

/// Shared palette + small building blocks. Warm neutrals, one ink colour for
/// primary actions, and semantic colours only for session state.
enum Theme {
    static let background = Color(light: 0xF8F7F4, dark: 0x141413)
    static let surface = Color(light: 0xFFFFFF, dark: 0x1F1F1D)
    static let sunken = Color(light: 0xEFEDE8, dark: 0x1A1A18)
    static let bubble = Color(light: 0xECEAE4, dark: 0x2B2A27)
    static let ink = Color(light: 0x1A1A18, dark: 0xF2F1EC)
    static let stroke = Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.12)

    static let needsYou = Color(light: 0x7447D8, dark: 0xA98BFF)
    static let working = Color(light: 0xC2651A, dark: 0xF0A050)
    static let ok = Color(light: 0x2A9456, dark: 0x4CC57E)
    static let unread = Color(light: 0x1F7FB8, dark: 0x5BB8EC)
    static let link = Color(light: 0x1D5FBF, dark: 0x7FB2FF)
    static let danger = Color(light: 0xC9382C, dark: 0xFF6B5E)

    static let cardRadius: CGFloat = 16
}

extension Color {
    init(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) {
        self.init(uiColor: UIColor { traits in
            let dark_ = traits.userInterfaceStyle == .dark
            let hex = dark_ ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255,
                           alpha: dark_ ? darkAlpha : lightAlpha)
        })
    }
}

extension View {
    /// Elevated card: surface fill + hairline border.
    func card(radius: CGFloat = Theme.cardRadius, fill: Color = Theme.surface, stroke: Color = Theme.stroke) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(stroke))
    }
}

/// Full-width primary action (ink fill).
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(Theme.background)
            .background(Theme.ink.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.25),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Small rounded pill used for composer options and metadata.
struct Chip: View {
    var icon: String?
    let text: String
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.caption.weight(.semibold)) }
            Text(text).font(.footnote.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Theme.sunken, in: Capsule())
    }
}

struct CopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "square.on.square")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
    }
}

/// Monospaced block with a header (language + copy). Used by markdown and tool detail.
struct CodeBlock: View {
    var language: String = ""
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "text" : language)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                CopyButton(text: code)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Rectangle().fill(Theme.stroke).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 13, design: .monospaced))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 12, fill: Theme.sunken)
    }
}
