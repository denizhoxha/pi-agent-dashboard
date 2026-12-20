import SwiftUI

struct Composer: View {
    @Binding var text: String
    @Binding var delivery: DashboardStore.Delivery
    var focused: FocusState<Bool>.Binding
    let isWorking: Bool
    let isEnded: Bool
    let onSend: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isWorking {
                Picker("Delivery", selection: $delivery) {
                    Text("Steer now").tag(DashboardStore.Delivery.steer)
                    Text("After turn").tag(DashboardStore.Delivery.followUp)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(1...6)
                    .focused(focused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
                    .submitLabel(.send)
                if isWorking && text.isEmpty {
                    Button(action: onStop) {
                        Image(systemName: "stop.circle.fill").font(.system(size: 30))
                            .foregroundStyle(.red)
                    }
                    .accessibilityLabel("Stop")
                } else {
                    Button(action: onSend) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var placeholder: String {
        if isEnded { return "Message to resume this session…" }
        if isWorking { return delivery == .steer ? "Steer the agent…" : "Queue a follow-up…" }
        return "Message, /command, or !shell"
    }
}
