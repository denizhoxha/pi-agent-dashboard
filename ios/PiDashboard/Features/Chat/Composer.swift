import PhotosUI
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
    var thinkingLevel: String?
    var onPickThinking: (String) -> Void = { _ in }
    @Binding var images: [PromptImage]
    @Binding var files: [PromptFile]
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var attachError: String?
    let onSend: () -> Void
    let onStop: () -> Void

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty || !files.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !images.isEmpty || !files.isEmpty { AttachmentStrip(images: $images, files: $files) }
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...8)
                // Hardware keyboard: Return sends, Shift+Return adds a line. (Key presses only come
                // from hardware keyboards; the on-screen Return still types a newline.)
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) { return .ignored }
                    if canSend { onSend() }
                    return .handled
                }
                // Commands and shell lines must reach the agent exactly as typed.
                .autocorrectionDisabled(text.hasPrefix("/") || text.hasPrefix("!"))
                .textInputAutocapitalization(text.hasPrefix("/") || text.hasPrefix("!") ? .never : .sentences)
                .focused(focused)
                .font(.body)
                .tint(Theme.accent)
                .padding(.horizontal, 4)
            HStack(spacing: 8) {
                Menu {
                    Button { showPhotos = true } label: { Label("Photo Library", systemImage: "photo.on.rectangle") }
                    Button { showFiles = true } label: { Label("Files", systemImage: "folder") }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Theme.sunken, in: Circle())
                }
                .accessibilityLabel("Attach")
                .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 4, matching: .images)
                .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                    guard case .success(let urls) = result else { return }
                    var problems: [String] = []
                    for url in urls {
                        switch FileAttachment.read(url) {
                        case .image(let img): images.append(img)
                        case .file(let f): files.append(f)
                        case .failure(let why): problems.append(why)
                        }
                    }
                    if !problems.isEmpty { attachError = problems.joined(separator: "\n") }
                }
                .alert("Couldn't attach", isPresented: Binding(get: { attachError != nil },
                                                               set: { if !$0 { attachError = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: { Text(attachError ?? "") }
                .onChange(of: photoItems) { _, items in
                    guard !items.isEmpty else { return }
                    Task {
                        for item in items {
                            if let data = try? await item.loadTransferable(type: Data.self),
                               let img = ImageEncoder.encode(data) { images.append(img) }
                        }
                        photoItems = []
                    }
                }
                modelChip
                thinkingChip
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

    @ViewBuilder private var thinkingChip: some View {
        if let level = thinkingLevel {
            Menu {
                Picker("Thinking", selection: Binding(get: { level }, set: { onPickThinking($0) })) {
                    ForEach(ThinkingLevel.all, id: \.self) { Text($0.capitalized).tag($0) }
                }
            } label: {
                Chip(icon: "brain", text: level == "off" ? "No thinking" : level.capitalized)
            }
            .accessibilityLabel("Thinking level")
        }
    }

    @ViewBuilder private var action: some View {
        if isWorking && !canSend {
            Button(action: onStop) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 36, height: 36)
                    .background(Theme.accent, in: Circle())
            }
            .accessibilityLabel("Stop")
        } else {
            Button(action: onSend) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 36, height: 36)
                    .background(Theme.accent.opacity(canSend ? 1 : 0.22), in: Circle())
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

