import SwiftUI
import UIKit
import X2VEKit

/// What the text being written belongs to.
@MainActor
protocol EditorOwner: AnyObject {
    var isSending: Bool { get }
    /// The height of the whole text.
    var height: CGFloat { get set }
    func textChanged()
    func focusChanged(_ focused: Bool)
    func keyboardShows()
}

/// Buttons for the common Markdown marks.
struct MarkdownTools: View {
    let editor: MarkdownEditor

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                tool("bold", tr("Bold")) { MarkdownEditing.wrap($0, $1, with: "**") }
                tool("italic", tr("Italic")) { MarkdownEditing.wrap($0, $1, with: "*") }
                tool("link", tr("Link")) { MarkdownEditing.link($0, $1) }
                tool("chevron.left.forwardslash.chevron.right", tr("Code")) { MarkdownEditing.code($0, $1) }
                tool("text.quote", tr("Quote")) { MarkdownEditing.toggle(.quote, $0, $1) }
                tool("list.bullet", tr("Bulleted list")) { MarkdownEditing.toggle(.bullets, $0, $1) }
                tool("list.number", tr("Numbered list")) { MarkdownEditing.toggle(.numbers, $0, $1) }
            }
            .padding(.leading, 8)
        }
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func tool(_ name: String, _ label: String, edit: @escaping (String, NSRange) -> TextEdit) -> some View {
        Button { editor.apply(edit(editor.text, editor.selectedRange)) } label: { Self.icon(name, .ink, width: 35) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }

    static func icon(_ name: String, _ color: Color, width: CGFloat = 38) -> some View {
        Image(systemName: name).font(.system(size: 15)).foregroundStyle(color).frame(width: width, height: 44).contentShape(Rectangle())
    }
}

struct MarkdownEditorView: UIViewRepresentable {
    let editor: MarkdownEditor
    func makeUIView(context: Context) -> MarkdownEditor { editor }
    func updateUIView(_ view: MarkdownEditor, context: Context) { view.updateFont() }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MarkdownEditor, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
}

final class MarkdownEditor: UITextView, UITextViewDelegate {
    weak var owner: (any EditorOwner)?
    /// Offers people while an @ is being written. nil where there is nobody to name.
    var mentions: MentionModel?
    private let label: () -> String
    private var measuredWidth: CGFloat = 0
    /// Whether the keyboard is really on screen. Focus alone does not say so.
    var hasKeyboard: Bool { isFirstResponder && isKeyboardUp }
    private var isKeyboardUp = false
    var lineHeight: CGFloat { ceil(font?.lineHeight ?? 21) }

    init(identifier: String, label: @escaping () -> String) {
        self.label = label
        super.init(frame: .zero, textContainer: nil)
        delegate = self
        backgroundColor = .clear
        textColor = UIColor(Color.ink)
        textContainerInset = UIEdgeInsets(top: 11, left: 18, bottom: 11, right: 18)
        textContainer.lineFragmentPadding = 0
        accessibilityIdentifier = identifier
        // Quotes and dashes have a meaning in Markdown.
        smartQuotesType = .no
        smartDashesType = .no
        #if DEBUG
        // Typing with autocorrection on deadlocks the iOS 27 simulator.
        if ProcessInfo.processInfo.environment["X2VE_HOST"] != nil { autocorrectionType = .no }
        #endif
        updateFont()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardShows), name: UIResponder.keyboardWillShowNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardHides), name: UIResponder.keyboardWillHideNotification, object: nil)
    }
    @objc private func keyboardShows() { isKeyboardUp = true; owner?.keyboardShows() }
    @objc private func keyboardHides() { isKeyboardUp = false }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateFont() {
        let size = UIFontMetrics.default.scaledValue(for: 17) * CGFloat(Settings.shared.textScale) * Platform.textScale
        if font?.pointSize != size { font = .systemFont(ofSize: size); measure() }
        accessibilityLabel = label()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width != measuredWidth { measuredWidth = bounds.width; measure() }
    }

    private func measure() {
        guard bounds.width > 0 else { return }
        let height = sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)).height - 22
        if let owner, abs(owner.height - height) > 0.5 { DispatchQueue.main.async { owner.height = height } }
    }

    func replaceAll(_ value: String) {
        guard text != value else { return }
        text = value
        textViewDidChange(self)
    }

    /// Goes through the text input system, so undo keeps working.
    func apply(_ edit: TextEdit) {
        guard let start = position(from: beginningOfDocument, offset: edit.range.location),
              let end = position(from: start, offset: edit.range.length), let range = textRange(from: start, to: end) else { return }
        replace(range, withText: edit.text)
        selectedRange = edit.selection
        becomeFirstResponder()
    }

    // MARK: Naming people

    private func updateMentions() {
        guard let mentions else { return }
        guard isFirstResponder, owner?.isSending != true else { return mentions.close() }
        mentions.update(Mention.query(in: text, selectedRange, marked: marked))
    }

    private var marked: NSRange? {
        guard let range = markedTextRange, !range.isEmpty else { return nil }
        return NSRange(location: offset(from: beginningOfDocument, to: range.start), length: offset(from: range.start, to: range.end))
    }

    func insert(_ person: Mention.Person) {
        guard owner?.isSending != true, let query = mentions?.query else { return }
        var range = query.range
        if markedTextRange != nil {
            // Ends what the input method is doing, or it would put its letters back. It may change them, but nothing after them.
            let after = (text as NSString).length - NSMaxRange(range)
            unmarkText()
            range.length = max((text as NSString).length - after - range.location, 0)
        }
        apply(Mention.insert(person, replacing: range, in: text))
    }

    /// Only while people are offered, and never while an input method needs the same keys.
    override var keyCommands: [UIKeyCommand]? {
        guard let mentions, mentions.isShown, markedTextRange == nil else { return super.keyCommands }
        return Self.mentionKeys + (super.keyCommands ?? [])
    }

    private static let mentionKeys = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, "\r", "\t", UIKeyCommand.inputEscape].map {
        let command = UIKeyCommand(input: $0, modifierFlags: [], action: #selector(mentionKey))
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    @objc private func mentionKey(_ command: UIKeyCommand) {
        switch command.input {
        case UIKeyCommand.inputUpArrow: mentions?.move(-1)
        case UIKeyCommand.inputDownArrow: mentions?.move(1)
        case UIKeyCommand.inputEscape: mentions?.dismiss()
        default: if let person = mentions?.current { insert(person) }
        }
    }

    /// Only a real keyboard gets here.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        mentions?.hasKeys = true
        super.pressesBegan(presses, with: event)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText string: String) -> Bool {
        // Locked while sending. Turning off isEditable would also hide the keyboard.
        if owner?.isSending == true { return false }
        guard string == "\n", markedTextRange == nil, let edit = MarkdownEditing.newline(text, range) else { return true }
        apply(edit)
        return false
    }

    func textViewDidChange(_ textView: UITextView) { measure(); owner?.textChanged(); updateMentions() }
    func textViewDidChangeSelection(_ textView: UITextView) { updateMentions() }
    func textViewDidBeginEditing(_ textView: UITextView) { owner?.focusChanged(true); updateMentions() }
    func textViewDidEndEditing(_ textView: UITextView) { owner?.focusChanged(false); mentions?.close() }
}
