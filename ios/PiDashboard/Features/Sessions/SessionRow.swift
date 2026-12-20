import SwiftUI

struct SessionRow: View {
    let session: SessionInfo
    var pendingPrompts: Int = 0

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusDot(session: session).padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(session.displayTitle).font(.body.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    if let d = session.badgeDate {
                        Text(d, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text(activityLine).font(.caption).foregroundStyle(activityColor).lineLimit(1)
                HStack(spacing: 8) {
                    if let m = session.model {
                        Text(Self.shortModel(m)).lineLimit(1)
                    }
                    if session.cost > 0 {
                        Text(session.cost, format: .currency(code: "USD").precision(.fractionLength(2)))
                    }
                    if let f = session.contextFraction {
                        ContextGauge(fraction: f).frame(width: 36, height: 4)
                    }
                    if let b = session.gitBranch {
                        Label(b, systemImage: "arrow.triangle.branch").lineLimit(1)
                    }
                    if session.processCount > 0 {
                        Label("\(session.processCount)", systemImage: "gearshape.2")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            }
        }
        .padding(.vertical, 2)
    }

    private var activityLine: String {
        if pendingPrompts > 0 || session.needsInput { return "Needs you" }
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
        if pendingPrompts > 0 || session.needsInput { return .purple }
        if session.unreadReason == "crash" && session.unread { return .red }
        if session.status == .streaming { return .orange }
        if session.unread { return .cyan }
        return .secondary
    }

    static func shortModel(_ m: String) -> String {
        m.split(separator: "/").last.map(String.init) ?? m
    }
}

struct StatusDot: View {
    let session: SessionInfo
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 10, height: 10)
            .opacity(session.status == .streaming && pulse ? 0.35 : 1)
            .animation(session.status == .streaming ? .easeInOut(duration: 0.8).repeatForever() : .default, value: pulse)
            .onAppear { pulse = true }
    }

    private var color: Color {
        if session.needsInput { return .purple }
        if session.unread && session.unreadReason == "crash" { return .red }
        switch session.status {
        case .streaming: return .orange
        case .active, .idle: return session.unread ? .cyan : .green
        case .ended: return session.unread ? .cyan : .gray.opacity(0.5)
        }
    }
}

struct ContextGauge: View {
    let fraction: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.25))
                Capsule().fill(fraction > 0.85 ? Color.red : fraction > 0.6 ? .orange : .green)
                    .frame(width: g.size.width * fraction)
            }
        }
    }
}
