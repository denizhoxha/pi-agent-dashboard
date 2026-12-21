import SwiftUI

/// Card-style composer: text on top, options (model, delivery) and the
/// send / stop action underneath.
struct Composer: View {
    @Binding var text: String
    @Binding var delivery: DashboardStore.Delivery
    var focused: FocusState<Bool>.Binding
    let isWorking: Bool
    let isEnded: Bool
    var model: String?
    var models: [String] = []
    var onPickModel: (String) -> Void = { _ in }
    let onSend: () -> Void
    let onStop: () -> Void

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...8)
                .focused(focused)
                .font(.body)
                .tint(Theme.ink)
                .padding(.horizontal, 4)
            HStack(spacing: 8) {
                modelChip
                if isWorking {
                    Menu {
                        Picker("When to deliver", selection: $delivery) {
                            Label("Steer now", systemImage: "arrow.turn.down.right").tag(DashboardStore.Delivery.steer)
                            Label("Queue for after this turn", systemImage: "clock").tag(DashboardStore.Delivery.followUp)
                        }
                    } label: {
                        Chip(icon: delivery == .steer ? "arrow.turn.down.right" : "clock",
                             text: delivery == .steer ? "Steer" : "Queue")
                    }
                }
                Spacer(minLength: 4)
                action
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Theme.stroke))
        .shadow(color: .black.opacity(0.07), radius: 14, y: 4)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var modelChip: some View {
        if let model {
            let chip = Chip(icon: "cpu", text: SessionRow.shortModel(model))
            if models.isEmpty {
                chip
            } else {
                Menu {
                    ForEach(models, id: \.self) { m in
                        Button { onPickModel(m) } label: {
                            if m == model { Label(m, systemImage: "checkmark") } else { Text(m) }
                        }
                    }
                } label: { chip }
            }
        }
    }

    @ViewBuilder private var action: some View {
        if isWorking && !canSend {
            Button(action: onStop) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.background)
                    .frame(width: 36, height: 36)
                    .background(Theme.ink, in: Circle())
            }
            .accessibilityLabel("Stop")
        } else {
            Button(action: onSend) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.background)
                    .frame(width: 36, height: 36)
                    .background(Theme.ink.opacity(canSend ? 1 : 0.22), in: Circle())
            }
            .disabled(!canSend)
            .accessibilityLabel("Send")
        }
    }

    private var placeholder: String {
        if isEnded { return "Message to resume this session…" }
        if isWorking { return delivery == .steer ? "Steer the agent…" : "Queue a follow-up…" }
        return "Message, /command, or !shell"
    }
}
