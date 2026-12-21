import SwiftUI

/// Messages waiting for the agent, above the composer. Follow-ups can be
/// edited, sent now (as steering) or removed; steering can be cancelled.
struct QueueLane: View {
    let queue: SessionQueue
    let onEdit: (Int, String) -> Void
    let onRemoveFollowUp: (Int) -> Void
    let onSendNow: (QueuedMessage) -> Void
    let onMoveToTop: (Int) -> Void
    let onCancelSteer: (String) -> Void
    let onClear: () -> Void
    @State private var expanded = true
    @State private var editing: QueuedMessage?
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "tray.full").foregroundStyle(.secondary)
                    Text("\(queue.count) queued").font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                ForEach(queue.steering) { m in
                    divider
                    row(m, badge: "Steering") {
                        if let id = m.steerId {
                            Button("Cancel", systemImage: "xmark", role: .destructive) { onCancelSteer(id) }
                        }
                    }
                }
                ForEach(queue.followUp) { m in
                    divider
                    row(m, badge: "Next") {
                        Button("Edit…", systemImage: "pencil") { draft = m.text; editing = m }
                        if m.imageCount == 0 {
                            Button("Send now", systemImage: "arrow.turn.down.right") { onSendNow(m) }
                        }
                        if m.index > 0 {
                            Button("Move to top", systemImage: "arrow.up.to.line") { onMoveToTop(m.index) }
                        }
                        Button("Remove", systemImage: "trash", role: .destructive) { onRemoveFollowUp(m.index) }
                    }
                }
                if queue.count > 1 {
                    divider
                    Button("Clear all", role: .destructive, action: onClear)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                }
            }
        }
        .card(radius: 16)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .alert("Edit queued message", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Message", text: $draft, axis: .vertical)
            Button("Save") { if let m = editing { onEdit(m.index, draft) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var divider: some View { Rectangle().fill(Theme.stroke).frame(height: 1) }

    private func row(_ m: QueuedMessage, badge: String, @ViewBuilder actions: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(badge)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Theme.sunken, in: Capsule())
            Text(m.text + (m.imageCount > 0 ? "  📎\(m.imageCount)" : ""))
                .font(.subheadline)
                .lineLimit(2)
            Spacer(minLength: 4)
            Menu { actions() } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Queued message actions")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}
