import SwiftUI

/// Answers an interactive `ask_user` / `ctx.ui.*` request from the agent.
struct PromptCard: View {
    let prompt: PendingPrompt
    let onAnswer: (String) -> Void
    let onCancel: () -> Void
    @State private var input = ""
    @State private var picked: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("The agent needs you", systemImage: "questionmark.bubble.fill")
                .font(.caption.bold())
                .foregroundStyle(Theme.needsYou)
            Text(prompt.question).font(.subheadline.weight(.semibold))
            if let m = prompt.message, !m.isEmpty {
                Text(m).font(.footnote).foregroundStyle(.secondary)
            }
            controls
            HStack {
                Spacer()
                Button("Dismiss", role: .cancel, action: onCancel).font(.footnote)
            }
        }
        .padding(14)
        .card(radius: 20, stroke: Theme.needsYou.opacity(0.45))
        .shadow(color: .black.opacity(0.07), radius: 14, y: 4)
        .tint(Theme.ink)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .onAppear { input = prompt.defaultValue ?? "" }
    }

    @ViewBuilder private var controls: some View {
        switch prompt.type {
        case "confirm":
            HStack {
                Button("Yes") { onAnswer(PendingPrompt.encode(confirmed: true)) }
                    .buttonStyle(.borderedProminent).foregroundStyle(Theme.background)
                Button("No") { onAnswer(PendingPrompt.encode(confirmed: false)) }.buttonStyle(.bordered)
            }
        case "select":
            VStack(alignment: .leading, spacing: 6) {
                ForEach(prompt.options, id: \.self) { o in
                    Button { onAnswer(PendingPrompt.encode(value: o)) } label: {
                        Text(o).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                }
                otherField
            }
        case "multiselect":
            VStack(alignment: .leading, spacing: 6) {
                ForEach(prompt.options, id: \.self) { o in
                    Toggle(o, isOn: Binding(get: { picked.contains(o) },
                                            set: { on in if on { picked.insert(o) } else { picked.remove(o) } }))
                        .toggleStyle(.button)
                }
                Button("Submit") {
                    onAnswer(PendingPrompt.encode(values: prompt.options.filter(picked.contains)))
                }
                .buttonStyle(.borderedProminent).foregroundStyle(Theme.background)
            }
        case "input", "editor":
            otherField
        default:
            VStack(alignment: .leading, spacing: 6) {
                Text("This question type (\(prompt.type)) is best answered on the desktop dashboard.")
                    .font(.footnote).foregroundStyle(.secondary)
                otherField
            }
        }
    }

    private var otherField: some View {
        HStack {
            TextField(prompt.type == "select" ? "Other answer…" : "Your answer", text: $input, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...5)
            Button("Send") { onAnswer(PendingPrompt.encode(value: input)) }
                .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
}
