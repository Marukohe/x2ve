import SwiftUI
import UIKit
import X2VEKit

/// The reply being written. It is apart from the topic screen, so that typing and opening never redraw the topic.
@MainActor @Observable
final class ReplyState {
    let topic: Int
    /// The reply being answered; nil for the topic itself.
    private(set) var parent: Reply?
    private(set) var isActive = false
    private(set) var isEmpty = true
    private(set) var isSending = false
    private(set) var isPreviewing = false
    private(set) var preview: [Block]?
    private(set) var error: String?
    fileprivate(set) var isFocused = false
    fileprivate(set) var height: CGFloat = 0
    @ObservationIgnored private var isPausing = false
    /// Runs from choosing a reply to answer until the keyboard is there to stay.
    @ObservationIgnored private var opening: Task<Void, Never>?
    /// Set until the reply being answered has been scrolled into view.
    @ObservationIgnored private var needsScroll = false
    /// Made when first shown: SwiftUI creates and drops many states that never get on screen.
    @ObservationIgnored private(set) lazy var editor: ReplyEditor = {
        let editor = ReplyEditor()
        editor.state = self
        return editor
    }()
    @ObservationIgnored var drafts: ReplyDrafts?
    @ObservationIgnored var scroll: ((Int) -> Void)?
    @ObservationIgnored var sent: (() -> Void)?

    init(topic: Int) { self.topic = topic }

    private var key: String { "\(topic)-\(parent?.id ?? 0)" }
    private var text: String { editor.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func loadDraft() { editor.replaceAll(drafts?.texts[key] ?? "") }

    func answer(_ reply: Reply) {
        parent = reply
        error = nil
        isPreviewing = false
        loadDraft()
        isActive = true
        #if DEBUG
        // What a phone sometimes does while the sheet closes; the simulator never does it by itself.
        if let delay = ProcessInfo.processInfo.environment["X2VE_LOSE_FOCUS"].flatMap(Int.init) {
            Task { try? await Task.sleep(for: .milliseconds(delay)); editor.resignFirstResponder() }
        }
        #endif
        needsScroll = true
        opening?.cancel()
        opening = Task {
            // The sheet this came from is still closing and may take the focus back, so make sure the keyboard stays.
            var steady = 0, missing = 0, retries = 0
            for _ in 0..<30 where steady < 6 {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                guard sheetIsGone else { continue }
                if editor.hasKeyboard {
                    steady += 1
                    missing = 0
                    if steady == 3 { showParent() }  // In case the keyboard was already up
                    continue
                }
                steady = 0
                missing += 1
                // Lost focus can be taken back at once. With focus, the keyboard may just be slow, so give it time;
                // with a hardware keyboard it never comes, so do not insist.
                if !editor.isFirstResponder || (missing >= 6 && retries < 1) {
                    if editor.isFirstResponder { retries += 1 }
                    missing = 0
                    bringUpKeyboard()
                }
            }
            opening = nil
        }
        focus()
    }

    /// The bar already has its place above the keyboard by now, so the topic moves together with the two instead of after them.
    fileprivate func keyboardShows() {
        guard opening != nil else { return }
        DispatchQueue.main.async { self.showParent() }
    }

    private func showParent() {
        guard needsScroll, let parent else { return }
        needsScroll = false
        scroll?(parent.id)
    }

    private var sheetIsGone: Bool { editor.window?.rootViewController?.presentedViewController == nil }

    private func bringUpKeyboard() {
        // Focus without a keyboard is left over from behind the sheet; only a new focus brings the keyboard.
        if editor.isFirstResponder { editor.resignFirstResponder() }
        editor.becomeFirstResponder()
    }

    /// The user or another screen ended it, so stop insisting on the keyboard.
    private func stopOpening() {
        needsScroll = false
        opening?.cancel()
        opening = nil
    }

    func focus() { if !editor.isFirstResponder { editor.becomeFirstResponder() } }

    func close() {
        stopOpening()
        withAnimation(.snappy(duration: 0.25)) {
            isActive = false
            isPreviewing = false
            error = nil
            if parent != nil { parent = nil; loadDraft() }
        }
        editor.resignFirstResponder()
    }

    /// The user is done for now: an empty bar closes, and a draft stays in view.
    func hideKeyboard() {
        stopOpening()
        editor.resignFirstResponder()
    }

    /// Hides the keyboard before another screen covers this one, keeping the draft and the reply being answered.
    /// Otherwise UIKit brings the keyboard back on return without SwiftUI noticing, and it covers the bar.
    func pause() {
        stopOpening()
        guard editor.isFirstResponder else { return }
        isPausing = true
        editor.resignFirstResponder()
        isPausing = false
    }

    fileprivate func focusChanged(_ focused: Bool) {
        withAnimation(.snappy(duration: 0.25)) {
            isFocused = focused
            if focused { isActive = true }
            // Hiding the keyboard closes an empty bar, all in one movement.
            else if opening == nil, isEmpty, !isSending, error == nil, !(isPausing && parent != nil) {
                isActive = false
                if parent != nil { parent = nil; loadDraft() }
            }
        }
    }

    fileprivate func textChanged() {
        drafts?.texts[key] = editor.text
        if isEmpty != text.isEmpty { isEmpty = text.isEmpty }
        if isPreviewing { isPreviewing = false }  // Typing goes back to writing
    }

    func togglePreview() {
        isPreviewing.toggle()
        guard isPreviewing else { return }
        preview = nil
        error = nil
        let content = text
        Task {
            do {
                let blocks = try await V2EXClient.shared.previewReply(content, to: parent)
                if isPreviewing, content == text { preview = blocks }
            } catch is CancellationError {
            } catch {
                isPreviewing = false
                self.error = error.localizedDescription
            }
        }
    }

    func send() async {
        guard !isSending, !text.isEmpty else { return }
        isSending = true
        error = nil
        defer { isSending = false }
        do {
            try await V2EXClient.shared.reply(text, topic: topic, to: parent)
            editor.replaceAll("")
            drafts?.texts[key] = nil
            Haptics.light()
            close()
            sent?()
        } catch {
            isPreviewing = false
            self.error = error.localizedDescription
        }
    }
}

/// Unsent replies, kept until the app quits.
@MainActor
final class ReplyDrafts { var texts: [String: String] = [:] }

/// Always the same text view, so tapping it brings up the keyboard at once instead of building a new editor first.
/// While reading it is only a round button at the right. Writing, it sits on the keyboard and grows with the text.
struct ReplyBar: View {
    let state: ReplyState
    /// Set while signed out: asks to sign in instead of writing.
    let signIn: (() -> Void)?
    @State private var previewHeight: CGFloat = 60
    private static let buttonSize = Platform.size(44, mac: 32)
    /// Right from the start on a phone, so the bar is not laid out twice while the topic slides in.
    @State private var width = Layout.shared.textWidth + 16

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsTarget { target }
            if let error = state.error {
                Text(error).font(.app(13)).foregroundStyle(.red).padding(.horizontal, 18).padding(.top, 10)
            }
            writing
            if state.isActive { tools }
        }
        // Keeps its full width inside the button, so opening only uncovers it and the text is never laid out again.
        .frame(width: width)
        .opacity(state.isActive ? 1 : 0).allowsHitTesting(state.isActive).accessibilityHidden(!state.isActive)
        .frame(width: state.isActive ? nil : Self.buttonSize, height: state.isActive ? nil : Self.buttonSize, alignment: .bottomTrailing)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay { if !state.isActive { button.transition(.opacity) } }
        .glassBar(isWriting: state.isActive)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .padding(.horizontal, 12).padding(.trailing, state.isActive ? 0 : 6).padding(.vertical, 8)
        .readableWidth()
    }

    private var button: some View {
        Button { if let signIn { signIn() } else { state.focus() } } label: {
            // The accent color says that an unsent reply is waiting.
            Image(systemName: "square.and.pencil").font(.system(size: Platform.size(17, mac: 14), weight: .medium))
                .foregroundStyle(state.isEmpty ? Color.ink : .brand).offset(y: -1)
                .frame(width: Self.buttonSize, height: Self.buttonSize).contentShape(Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(tr("Write a reply"))
    }

    private var showsTarget: Bool { state.isActive && (state.parent != nil || !state.isFocused) }

    private var writing: some View {
        let line = state.editor.lineHeight
        return ReplyEditorView(editor: state.editor)
            .frame(height: min(max(state.height, line), line * 6) + 22)
            .overlay(alignment: .topLeading) {
                if state.isEmpty {
                    Text(tr("Write a reply")).font(.app(17)).foregroundStyle(Color.soft)
                        .padding(.leading, 18).frame(height: line + 22).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .opacity(state.isPreviewing ? 0 : 1)
            .frame(minHeight: state.isPreviewing ? min(previewHeight, 240) : nil, alignment: .top)
            .overlay { if state.isPreviewing { preview } }
            .clipped()
    }

    @ViewBuilder
    private var preview: some View {
        if let blocks = state.preview {
            ScrollView {
                RichContent(blocks: blocks, size: 16).frame(maxWidth: .infinity, alignment: .leading)
                    // Quotes and code reach the top of their block, so they need more room than plain text under the round corners.
                    .padding(.horizontal, 18).padding(.top, showsTarget ? 11 : 20).padding(.bottom, 11)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { previewHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize).accessibilityIdentifier("reply-preview")
        } else {
            ProgressView()
        }
    }

    private var target: some View {
        HStack(spacing: 4) {
            Text(targetText).font(.app(13)).foregroundStyle(Color.soft).lineLimit(1)
            Spacer(minLength: 0)
            Button { state.close() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.soft)
                    .frame(width: 44, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(state.isSending).accessibilityLabel(tr("Close"))
        }
        .padding(.leading, 18)
    }

    private var targetText: String {
        guard let parent = state.parent else { return tr("Reply") }
        return tr("#\(parent.floor) \(parent.author): \(parent.content.plainText(image: tr("[image]")).replacingOccurrences(of: "\n", with: " "))")
    }

    private var tools: some View {
        HStack(spacing: 0) {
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
            .disabled(state.isPreviewing || state.isSending).opacity(state.isPreviewing ? 0.35 : 1)
            if state.isFocused {
                Button { state.hideKeyboard() } label: { icon("keyboard.chevron.compact.down", .ink) }
                    .buttonStyle(.plain).accessibilityLabel(tr("Hide keyboard"))
            }
            Button { state.togglePreview() } label: { icon(state.isPreviewing ? "pencil" : "eye", state.isPreviewing ? .brand : .ink) }
                .buttonStyle(.plain).disabled(state.isEmpty || state.isSending).opacity(state.isEmpty ? 0.35 : 1)
                .accessibilityLabel(state.isPreviewing ? tr("Keep writing") : tr("Preview"))
            Button { Task { await state.send() } } label: {
                Group {
                    if state.isSending { ProgressView() } else { Image(systemName: "arrow.up").font(.system(size: 16, weight: .semibold)) }
                }
                .foregroundStyle(state.isEmpty ? Color.soft : .white).frame(width: 34, height: 34)
                .background(state.isEmpty || state.isSending ? Color.selected : Color(red: 0.18, green: 0.44, blue: 0.85), in: Circle())
                .frame(width: 46, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(state.isEmpty || state.isSending)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel(tr("Send")).accessibilityIdentifier("send-reply")
        }
        .padding(.trailing, 2)
    }

    private func tool(_ name: String, _ label: String, edit: @escaping (String, NSRange) -> TextEdit) -> some View {
        Button { state.editor.apply(edit(state.editor.text, state.editor.selectedRange)) } label: { icon(name, .ink, width: 35) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }

    private func icon(_ name: String, _ color: Color, width: CGFloat = 38) -> some View {
        Image(systemName: name).font(.system(size: 15)).foregroundStyle(color).frame(width: width, height: 44).contentShape(Rectangle())
    }
}

/// Put behind the topic: while writing, a tap anywhere on the topic hides the keyboard and does nothing else.
/// Reads the state only when touched, so opening the bar does not redraw the topic.
struct TapToHideKeyboard: UIViewRepresentable {
    let state: ReplyState

    func makeUIView(context: Context) -> Probe { Probe(state) }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView, UIGestureRecognizerDelegate {
        private let state: ReplyState
        private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped))

        init(_ state: ReplyState) {
            self.state = state
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            tap.delegate = self
        }
        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            tap.view?.removeGestureRecognizer(tap)
            guard window != nil else { return }
            var view = superview
            while let next = view, !(next is UIScrollView) { view = next.superview }
            view?.addGestureRecognizer(tap)
        }

        @objc private func tapped() { state.hideKeyboard() }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { state.isFocused }
        /// Links, avatars and buttons under the finger wait for this one; scrolling does not.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            !(other is UIPanGestureRecognizer)
        }
    }
}

private struct ReplyEditorView: UIViewRepresentable {
    let editor: ReplyEditor
    func makeUIView(context: Context) -> ReplyEditor { editor }
    func updateUIView(_ view: ReplyEditor, context: Context) { view.updateFont() }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ReplyEditor, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
}

final class ReplyEditor: UITextView, UITextViewDelegate {
    fileprivate weak var state: ReplyState?
    private var measuredWidth: CGFloat = 0
    /// Whether the keyboard is really on screen. Focus alone does not say so.
    var hasKeyboard: Bool { isFirstResponder && isKeyboardUp }
    private var isKeyboardUp = false
    var lineHeight: CGFloat { ceil(font?.lineHeight ?? 21) }

    init() {
        super.init(frame: .zero, textContainer: nil)
        delegate = self
        backgroundColor = .clear
        textColor = UIColor(Color.ink)
        textContainerInset = UIEdgeInsets(top: 11, left: 18, bottom: 11, right: 18)
        textContainer.lineFragmentPadding = 0
        accessibilityIdentifier = "reply-text"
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
    @objc private func keyboardShows() { isKeyboardUp = true; state?.keyboardShows() }
    @objc private func keyboardHides() { isKeyboardUp = false }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    fileprivate func updateFont() {
        let size = UIFontMetrics.default.scaledValue(for: 17) * CGFloat(Settings.shared.textScale) * Platform.textScale
        if font?.pointSize != size { font = .systemFont(ofSize: size); measure() }
        accessibilityLabel = tr("Write a reply")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width != measuredWidth { measuredWidth = bounds.width; measure() }
    }

    private func measure() {
        guard bounds.width > 0 else { return }
        let height = sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)).height - 22
        if let state, abs(state.height - height) > 0.5 { DispatchQueue.main.async { state.height = height } }
    }

    fileprivate func replaceAll(_ value: String) {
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

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText string: String) -> Bool {
        // Locked while sending. Turning off isEditable would also hide the keyboard.
        if state?.isSending == true { return false }
        guard string == "\n", markedTextRange == nil, let edit = MarkdownEditing.newline(text, range) else { return true }
        apply(edit)
        return false
    }

    func textViewDidChange(_ textView: UITextView) { measure(); state?.textChanged() }
    func textViewDidBeginEditing(_ textView: UITextView) { state?.focusChanged(true) }
    func textViewDidEndEditing(_ textView: UITextView) { state?.focusChanged(false) }
}
