import SwiftUI
import UIKit

/// Shared palette + small building blocks. Native iOS look: tinted grouped
/// background, white cards, one accent colour from the chosen `AppTheme`, and
/// fixed status colours (info / ok / alert / failure) tuned per theme so they
/// never clash with the accent. Reads go through `ThemeStore.shared`, so any
/// view body that uses them re-renders when the theme changes.
enum Theme {
    private static var p: ThemePalette { ThemeStore.shared.theme.palette }

    static var background: Color { p.background }
    static let surface = Color(light: 0xFFFFFF, dark: 0x1E1F22)
    static let sunken = Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.05, darkAlpha: 0.07)
    static let ink = Color(light: 0x16181D, dark: 0xF1F2F4)
    static let stroke = Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.12)

    /// Brand colour: primary buttons, send, user bubble, tint.
    static var accent: Color { p.accent }
    /// Text/icons drawn on top of `accent`.
    static var onAccent: Color { p.onAccent }
    static var bubble: Color { p.accent }

    static var info: Color { p.info }
    static var ok: Color { p.ok }
    static var alert: Color { p.alert }
    static var danger: Color { p.failure }

    static var needsYou: Color { alert }
    static var working: Color { info }
    static var unread: Color { accent }
    static var link: Color { info }

    static let cardRadius: CGFloat = 16
}

struct ThemePalette {
    let accent, onAccent, background, info, ok, alert, failure: Color
}

enum AppTheme: String, CaseIterable, Identifiable {
    case midnight, ocean, coral, saffron, rose

    static let `default` = AppTheme.midnight
    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    /// Alternate icon name in the asset catalog; nil = primary icon.
    var iconName: String? { self == .default ? nil : "AppIcon-\(rawValue.capitalized)" }

    var palette: ThemePalette {
        let info = Color(light: 0x2F6FDE, dark: 0x6AA0FF)
        let ok = Color(light: 0x2E9A55, dark: 0x4CC57E)
        let alert = Color(light: 0xD08700, dark: 0xF2B33D)
        let failure = Color(light: 0xD63B3B, dark: 0xFF6B5E)
        let white = Color.white
        switch self {
        case .midnight:
            return ThemePalette(accent: Color(light: 0x1F2B4D, dark: 0x9DB0E6), onAccent: Color(light: 0xFFFFFF, dark: 0x0F1424),
                                background: Color(light: 0xF2F3F7, dark: 0x0F121A),
                                info: Color(light: 0x3B82F6, dark: 0x6AA0FF), ok: ok, alert: alert, failure: failure)
        case .ocean:
            return ThemePalette(accent: Color(light: 0x0E7C86, dark: 0x2BB3BF), onAccent: white,
                                background: Color(light: 0xF2F6F7, dark: 0x0E1416),
                                info: info, ok: ok, alert: alert, failure: failure)
        case .coral:
            return ThemePalette(accent: Color(light: 0xE0574A, dark: 0xF07466), onAccent: white,
                                background: Color(light: 0xF7F3F2, dark: 0x161211),
                                info: info, ok: ok, alert: alert, failure: Color(light: 0xB0201C, dark: 0xFF4D4D))
        case .saffron:
            return ThemePalette(accent: Color(light: 0xC27A0E, dark: 0xE5A03A), onAccent: Color(light: 0xFFFFFF, dark: 0x1E1608),
                                background: Color(light: 0xF7F4EE, dark: 0x15130E),
                                info: info, ok: ok, alert: Color(light: 0xD9480F, dark: 0xFF7A3D),
                                failure: Color(light: 0xC62828, dark: 0xFF6B5E))
        case .rose:
            return ThemePalette(accent: Color(light: 0xBE3F68, dark: 0xE0668F), onAccent: white,
                                background: Color(light: 0xF7F2F4, dark: 0x161114),
                                info: info, ok: ok, alert: alert, failure: Color(light: 0xD32F2F, dark: 0xFF6B5E))
        }
    }
}

/// Current theme, persisted in UserDefaults. Observable so views that read
/// `Theme.*` re-render on change.
@Observable
final class ThemeStore {
    static let shared = ThemeStore()
    static let key = "theme"

    var theme: AppTheme {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: Self.key) }
    }

    init(defaults: UserDefaults = .standard) {
        theme = defaults.string(forKey: Self.key).flatMap(AppTheme.init(rawValue:)) ?? .default
    }

    /// Switch theme and the matching home-screen icon.
    @MainActor func select(_ new: AppTheme) {
        guard new != theme else { return }
        theme = new
        guard UIApplication.shared.supportsAlternateIcons,
              UIApplication.shared.alternateIconName != new.iconName else { return }
        UIApplication.shared.setAlternateIconName(new.iconName)
    }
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

/// Full-width primary action (accent fill).
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(Theme.onAccent)
            .background(Theme.accent.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.25),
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
