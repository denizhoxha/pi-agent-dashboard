import SwiftUI
import UIKit

/// The composer's text field. A UITextView so a hardware-keyboard Return can send what is
/// actually in the field at that moment: SwiftUI's TextField hands its text to the binding
/// late (and keeps a pending autocorrection), so Return sent half a message and the field
/// kept the rest. Return sends, Shift+Return adds a line; the on-screen Return adds a line.
struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    /// Commands and shell lines must reach the agent exactly as typed.
    var plain = false
    var maxLines = 8
    let onReturn: () -> Void

    func makeUIView(context: Context) -> ReturnAwareTextView {
        let v = ReturnAwareTextView()
        v.delegate = context.coordinator
        v.font = .preferredFont(forTextStyle: .body)
        v.adjustsFontForContentSizeCategory = true
        v.backgroundColor = .clear
        v.textContainerInset = UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        v.textContainer.lineFragmentPadding = 0
        v.isScrollEnabled = false
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.accessibilityIdentifier = "composer"
        v.onReturn = { [weak v] in
            guard let v else { return }
            context.coordinator.parent.text = v.text   // authoritative, not the binding's last copy
            context.coordinator.parent.onReturn()
        }
        v.onShiftReturn = { [weak v] in v?.insertText("\n") }
        return v
    }

    func updateUIView(_ v: ReturnAwareTextView, context: Context) {
        context.coordinator.parent = self
        if v.text != text, v.markedTextRange == nil { v.text = text }
        v.placeholder = placeholder
        v.tintColor = UIColor(Theme.accent)
        v.autocorrectionType = plain ? .no : .default
        v.autocapitalizationType = plain ? .none : .sentences
        v.spellCheckingType = plain ? .no : .default
        v.accessibilityLabel = placeholder
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView v: ReturnAwareTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        let fit = v.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let line = (v.font ?? .preferredFont(forTextStyle: .body)).lineHeight
        let cap = ceil(line * CGFloat(maxLines)) + v.textContainerInset.top + v.textContainerInset.bottom
        let scrolls = fit.height > cap
        if v.isScrollEnabled != scrolls { DispatchQueue.main.async { v.isScrollEnabled = scrolls } }
        return CGSize(width: width, height: min(fit.height, cap))
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        init(parent: ComposerTextView) { self.parent = parent }

        func textViewDidChange(_ v: UITextView) {
            if parent.text != v.text { parent.text = v.text }
            (v as? ReturnAwareTextView)?.updatePlaceholder()
            v.invalidateIntrinsicContentSize()
        }
    }
}

final class ReturnAwareTextView: UITextView {
    var onReturn: () -> Void = {}
    var onShiftReturn: () -> Void = {}
    var placeholder = "" { didSet { placeholderLabel.text = placeholder } }
    private let placeholderLabel = UILabel()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholderLabel.font = .preferredFont(forTextStyle: .body)
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.isAccessibilityElement = false
        addSubview(placeholderLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var text: String! {
        didSet { updatePlaceholder() }
    }

    func updatePlaceholder() { placeholderLabel.isHidden = !text.isEmpty }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeholderLabel.frame = CGRect(x: textContainerInset.left, y: textContainerInset.top,
                                        width: bounds.width - textContainerInset.left - textContainerInset.right,
                                        height: placeholderLabel.font.lineHeight)
    }

    /// Physical key presses (hardware keyboards only; the on-screen Return types a newline).
    private var swallowedReturn = false

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard presses.count == 1, let key = presses.first?.key,
              key.keyCode == .keyboardReturnOrEnter || key.keyCode == .keypadEnter,
              handleReturnKey(key.modifierFlags) else {
            return super.pressesBegan(presses, with: event)
        }
        swallowedReturn = true
    }

    /// Return sends what is in the field now; Shift/Option+Return adds a line.
    /// Returns false for combinations left to the system (⌘↩ etc.).
    @discardableResult
    func handleReturnKey(_ flags: UIKeyModifierFlags) -> Bool {
        let mods = flags.intersection([.shift, .alternate, .command, .control])
        if mods == .shift || mods == .alternate {
            onShiftReturn()
            return true
        }
        guard mods.isEmpty else { return false }
        if markedTextRange != nil { unmarkText() }   // commit what's being composed first
        onReturn()
        return true
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if swallowedReturn { swallowedReturn = false; return }
        super.pressesEnded(presses, with: event)
    }
}
