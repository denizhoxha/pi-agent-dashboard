import SwiftUI

struct SessionRow: View {
    let session: SessionInfo
    var pendingPrompts: Int = 0
    var selected: Bool = false
    var showContext: Bool = true

    private var needsYou: Bool { pendingPrompts > 0 || session.needsInput }

    /// Unnamed sessions fall back to the folder name, which the section header
    /// already shows — the branch tells them apart better.
    private var branchIsTitle: Bool {
        session.displayTitle == session.folderName && !(session.gitBranch ?? "").isEmpty
    }
    private var title: String { branchIsTitle ? session.gitBranch ?? "" : session.displayTitle }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StatusGlyph(session: session, needsYou: needsYou)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.body.weight(.semibold)).lineLimit(1).foregroundStyle(Theme.ink)
                    Spacer(minLength: 6)
                    if let d = session.badgeDate {
                        Group {
                            // Clocks differ slightly between phone and server; never show "in 0s".
                            if d.timeIntervalSinceNow > -30 {
                                Text("now")
                            } else {
                                Text(d, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                            }
                        }
                        .font(.caption).foregroundStyle(Self.muted)
                    }
                }
                Text(activityLine).font(.subheadline).foregroundStyle(activityColor).lineLimit(1)
                meta
            }
        }
        .padding(14)
        .card(stroke: selected ? Theme.accent.opacity(0.7) : Theme.stroke)
        .contentShape(Rectangle())
    }

    private var meta: some View {
        HStack(spacing: 10) {
            if let m = session.model {
                Text(Self.shortModel(m)).lineLimit(1)
            }
            if session.cost > 0 {
                Text(String(format: "$%.2f", session.cost))
            }
            if let b = session.gitBranch, !branchIsTitle {
                Label(b, systemImage: "arrow.triangle.branch").lineLimit(1)
            }
            Spacer(minLength: 0)
            if showContext, let f = session.contextFraction {
                HStack(spacing: 4) {
                    ContextRing(fraction: f).frame(width: 12, height: 12)
                    Text("\(Int(f * 100))%").monospacedDigit()
                        .foregroundStyle(ContextRing.tier(f) == 2 ? Theme.danger : Self.muted)
                }
                .accessibilityLabel("Context \(Int(f * 100)) percent used")
            }
        }
        .font(.caption)
        .foregroundStyle(Self.muted)
        .labelStyle(CompactLabelStyle())
        .padding(.top, 2)
    }

    private var activityLine: String {
        if needsYou { return "Needs you" }
        if session.compacting { return "Compacting context…" }
        if session.resuming { return "Resuming…" }
        switch session.status {
        case .streaming:
            if let t = session.currentTool, !t.isEmpty { return "Running \(t)…" }
            return "Thinking…"
        case .ended: return session.unread ? "Finished · unread" : "Ended"
        default: return session.unread ? "Turn finished" : "Idle"
        }
    }

    private var activityColor: Color {
        if needsYou { return Theme.needsYou }
        if session.unreadReason == "crash" && session.unread { return Theme.danger }
        if session.status == .streaming { return Theme.working }
        if session.unread { return Theme.unread }
        return Self.muted
    }

    /// Explicit colours: on iPad a selected List row repaints default-coloured
    /// text white (for a highlight we hide), which made titles vanish.
    static let muted = Theme.ink.opacity(0.55)

    static func shortModel(_ m: String) -> String {
        m.split(separator: "/").last.map(String.init) ?? m
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}

/// Tinted tile that says what the session is doing at a glance.
struct StatusGlyph: View {
    let session: SessionInfo
    var needsYou: Bool = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(color)
            .symbolEffect(.pulse, isActive: session.status == .streaming && !needsYou)
            .frame(width: 36, height: 36)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var crashed: Bool { session.unread && session.unreadReason == "crash" }

    private var symbol: String {
        if needsYou { return "questionmark" }
        if crashed { return "exclamationmark" }
        switch session.status {
        case .streaming: return "bolt.fill"
        case .active, .idle: return session.unread ? "checkmark" : "circle.fill"
        case .ended: return session.unread ? "checkmark" : "moon.fill"
        }
    }

    private var color: Color {
        if needsYou { return Theme.needsYou }
        if crashed { return Theme.danger }
        switch session.status {
        case .streaming: return Theme.working
        case .active, .idle: return session.unread ? Theme.unread : Theme.ok
        case .ended: return session.unread ? Theme.unread : .secondary
        }
    }
}

struct ContextRing: View {
    let fraction: Double

    /// Same tiers as the web session card's context bar.
    static func tier(_ fraction: Double) -> Int { fraction > 0.8 ? 2 : fraction > 0.5 ? 1 : 0 }
    static func color(_ fraction: Double) -> Color { [Theme.ok, Theme.alert, Theme.danger][tier(fraction)] }

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
            Circle().trim(from: 0, to: fraction)
                .stroke(Self.color(fraction),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}
