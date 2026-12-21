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
            if prompt.type != "batch" {
                Text(prompt.question).font(.subheadline.weight(.semibold))
            }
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
        case "batch" where !prompt.questions.isEmpty:
            BatchForm(questions: prompt.questions) { answers in
                onAnswer(PendingPrompt.encode(batch: answers))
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

/// Steps through a batch of questions, then shows a review and submits them together.
struct BatchForm: View {
    let questions: [BatchQuestion]
    let onSubmit: ([BatchAnswer]) -> Void
    @State private var step = 0
    @State private var answers: [BatchAnswer?] = []
    @State private var text = ""
    @State private var picked: Set<String> = []

    private var reviewing: Bool { step >= questions.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                ForEach(questions.indices, id: \.self) { i in
                    Capsule()
                        .fill(i < step || reviewing ? Theme.needsYou : Theme.stroke)
                        .frame(height: 4)
                }
            }
            .accessibilityLabel(reviewing ? "Review" : "Question \(step + 1) of \(questions.count)")
            if reviewing { review } else { question(questions[step]) }
        }
        .onAppear { if answers.count != questions.count { answers = Array(repeating: nil, count: questions.count) } }
    }

    @ViewBuilder private func question(_ q: BatchQuestion) -> some View {
        Text(q.title).font(.subheadline.weight(.semibold))
        if let m = q.message, !m.isEmpty { Text(m).font(.footnote).foregroundStyle(.secondary) }
        switch q.method {
        case "confirm":
            HStack {
                Button("Yes") { answer(.confirmed(true)) }
                    .buttonStyle(.borderedProminent).foregroundStyle(Theme.background)
                Button("No") { answer(.confirmed(false)) }.buttonStyle(.bordered)
            }
        case "select":
            VStack(alignment: .leading, spacing: 6) {
                ForEach(q.options, id: \.self) { o in
                    Button { answer(.value(o)) } label: {
                        Text(o).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                }
                if q.allowOther { textField(q, prompt: "Other answer…") }
            }
        case "multiselect":
            VStack(alignment: .leading, spacing: 6) {
                ForEach(q.options, id: \.self) { o in
                    Toggle(o, isOn: Binding(get: { picked.contains(o) },
                                            set: { if $0 { picked.insert(o) } else { picked.remove(o) } }))
                        .toggleStyle(.button)
                }
                Button("Next") { answer(.values(q.options.filter(picked.contains))) }
                    .buttonStyle(.borderedProminent).foregroundStyle(Theme.background)
            }
        default:
            textField(q, prompt: q.placeholder ?? "Your answer")
        }
        if step > 0 {
            Button("Back") { step -= 1; restore() }.font(.footnote)
        }
    }

    private func textField(_ q: BatchQuestion, prompt: String) -> some View {
        HStack {
            TextField(prompt, text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...5)
            Button("Next") { answer(.value(text)) }
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    @ViewBuilder private var review: some View {
        Text("Review your answers").font(.subheadline.weight(.semibold))
        ForEach(questions.indices, id: \.self) { i in
            Button { step = i; restore() } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(questions[i].title).font(.footnote).foregroundStyle(.secondary)
                    Text(answers.indices.contains(i) ? answers[i]?.summary ?? "–" : "–").font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Change this answer")
        }
        HStack {
            Button("Back") { step = questions.count - 1; restore() }.buttonStyle(.bordered)
            Button("Submit") { onSubmit(answers.compactMap { $0 }) }
                .buttonStyle(.borderedProminent).foregroundStyle(Theme.background)
                .disabled(answers.contains { $0 == nil })
        }
    }

    private func answer(_ a: BatchAnswer) {
        if answers.count != questions.count { answers = Array(repeating: nil, count: questions.count) }
        answers[step] = a
        step += 1
        restore()
    }

    /// Pre-fill the controls with the answer already given for this step.
    private func restore() {
        text = ""
        picked = []
        guard step < questions.count, answers.indices.contains(step), let a = answers[step] else { return }
        switch a {
        case .value(let s): text = questions[step].method == "select" && questions[step].options.contains(s) ? "" : s
        case .values(let v): picked = Set(v)
        case .confirmed: break
        }
    }
}
