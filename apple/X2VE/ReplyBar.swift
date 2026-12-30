import SwiftUI
import UIKit
import X2VEKit

/// The reply being written. It is apart from the topic screen, so that typing and opening never redraw the topic.
@MainActor @Observable
final class ReplyState: EditorOwner {
    let topic: Int
    /// The reply the bar was opened for; nil for the topic itself. The draft belongs to it, whoever else is chosen.
    private var origin: Reply?
    /// Whom the reply goes to, in the order they were chosen. Empty for the topic itself.
    private(set) var people: [Reply] = []
    /// Everyone to choose from, as of when the choice was opened.
    private(set) var candidates: [Reply] = []
    private(set) var isChoosing = false
    private(set) var isActive = false
    private(set) var isEmpty = true
    private(set) var isSending = false
    private(set) var isPreviewing = false
    private(set) var preview: [Block]?
    private(set) var error: String?
    fileprivate(set) var isFocused = false
    var height: CGFloat = 0
    @ObservationIgnored private var isPausing = false
    /// Runs from choosing a reply to answer until the keyboard is there to stay.
    @ObservationIgnored private var opening: Task<Void, Never>?
    /// Set until the reply being answered has been scrolled into view.
    @ObservationIgnored private var needsScroll = false
    /// Made when first shown: SwiftUI creates and drops many states that never get on screen.
    @ObservationIgnored private(set) lazy var editor: MarkdownEditor = {
        let editor = MarkdownEditor(identifier: "reply-text") { tr("Write a reply") }
        editor.owner = self
        editor.mentions = mentions
        mentions.find = { [weak self] in self?.mentionable ?? [] }
        return editor
    }()
    let mentions = MentionModel()
    @ObservationIgnored var drafts: ReplyDrafts?
    @ObservationIgnored var scroll: ((Int) -> Void)?
    @ObservationIgnored var sent: (() -> Void)?
    /// Finds everyone who can be answered in the topic.
    @ObservationIgnored var findPeople: (() -> [Reply])?
    /// Whether there is anybody to choose. Cheaper than finding them all.
    @ObservationIgnored var hasPeople: (() -> Bool)?
    /// Finds everyone who wrote in the topic, to be named with an @.
    @ObservationIgnored var findMentions: (() -> [Mention.Person])?
    /// Whether a member is never offered: the user and everyone they blocked.
    @ObservationIgnored var isHidden: ((String) -> Bool)?
    /// Whether the topic's form can name the reply being answered.
    @ObservationIgnored var linksReplies: (() -> Bool)?

    init(topic: Int) { self.topic = topic }

    private var key: String { "\(topic)-\(origin?.id ?? 0)" }
    private var text: String { editor.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func loadDraft() { editor.replaceAll(drafts?.texts[key] ?? "") }

    func answer(_ reply: Reply) {
        origin = reply
        people = [reply]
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
        open()
    }

    /// Brings up the keyboard once the sheet that was used is gone.
    private func open() {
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
    func keyboardShows() {
        guard opening != nil else { return }
        DispatchQueue.main.async { self.showParent() }
    }

    private func showParent() {
        guard needsScroll, let origin else { return }
        needsScroll = false
        scroll?(origin.id)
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
            isChoosing = false
            error = nil
            forgetPeople()
        }
        editor.resignFirstResponder()
    }

    private func forgetPeople() {
        guard origin != nil else { return }
        origin = nil
        people = []
        loadDraft()
    }

    // MARK: Choosing people

    func choosePeople() {
        guard !isSending, !people.isEmpty else { return }
        dropHidden()
        let found = visible(findPeople?() ?? [])
        // Whoever is chosen can be taken away again, even if their page of the topic is no longer loaded.
        candidates = visible(people).filter { person in !found.contains { $0.isBySameAuthor(as: person) } } + found
        isChoosing = true
        pause()
    }

    /// Goes back to writing.
    func finishChoosing() {
        guard isChoosing else { return }
        isChoosing = false
        open()
    }

    private func visible(_ replies: [Reply]) -> [Reply] { replies.filter { isHidden?($0.author) != true } }

    /// Whoever gets blocked is no longer answered along with others. Somebody answered alone stays, as there is nobody else.
    func dropHidden() {
        let left = visible(people)
        guard !left.isEmpty, left.count < people.count else { return }
        people = left
        isPreviewing = false
    }

    func isChosen(_ person: Reply) -> Bool { people.contains { $0.isBySameAuthor(as: person) } }

    /// The last one stays: without anybody it would be a reply to the topic.
    func toggle(_ person: Reply) {
        guard !isSending else { return }
        if let index = people.firstIndex(where: { $0.isBySameAuthor(as: person) }) {
            guard people.count > 1 else { return }
            people.remove(at: index)
        } else {
            // If only the first one is left, it is again an answer to the same reply.
            let person = origin.flatMap { $0.isBySameAuthor(as: person) ? $0 : nil } ?? person
            people = visible(people) + [person]  // Takes the place of the user, when they were answering themselves
        }
        isPreviewing = false
        Haptics.selection()
    }

    /// Whoever is being answered is named already.
    private var mentionable: [Mention.Person] {
        let answered = Set(people.map { $0.author.lowercased() })
        return (findMentions?() ?? []).filter { !answered.contains($0.id) && isHidden?($0.name) != true }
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

    func focusChanged(_ focused: Bool) {
        withAnimation(.snappy(duration: 0.25)) {
            isFocused = focused
            if focused { isActive = true }
            // Hiding the keyboard closes an empty bar, all in one movement. Several chosen people are worth keeping, like a draft.
            else if opening == nil, isEmpty, !isSending, error == nil, people.count < 2, !(isPausing && !people.isEmpty) {
                isActive = false
                forgetPeople()
            }
        }
    }

    func textChanged() {
        drafts?.texts[key] = editor.text
        if isEmpty != text.isEmpty { isEmpty = text.isEmpty }
        if isPreviewing { isPreviewing = false }  // Typing goes back to writing
    }

    func togglePreview() {
        isPreviewing.toggle()
        guard isPreviewing else { return }
        mentions.close()
        preview = nil
        error = nil
        let content = text, people = people
        Task {
            do {
                let blocks = try await V2EXClient.shared.previewReply(content, to: people, linked: linksReplies?() ?? true)
                if isPreviewing, content == text, people == self.people { preview = blocks }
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
        mentions.close()
        error = nil
        defer { isSending = false }
        do {
            try await V2EXClient.shared.reply(text, topic: topic, to: people)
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
    /// How far the button to add people is from the top of the window.
    @State private var chooseTop: CGFloat = 0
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
        .overlay { MentionPopup(state: state) }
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

    private var showsTarget: Bool { state.isActive && (!state.people.isEmpty || !state.isFocused) }

    private var writing: some View {
        let line = state.editor.lineHeight
        return MarkdownEditorView(editor: state.editor)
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
            Text(targetText).font(.app(13)).foregroundStyle(Color.soft).lineLimit(1).accessibilityIdentifier("reply-target")
            Spacer(minLength: 0)
            if !state.people.isEmpty, state.hasPeople?() != false { choose }
            Button { state.close() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.soft)
                    .frame(width: 44, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(state.isSending).accessibilityLabel(tr("Close"))
        }
        .padding(.leading, 18)
    }

    private var choose: some View {
        let isChoosing = Binding { state.isChoosing } set: { if !$0 { state.finishChoosing() } }
        return Button { state.choosePeople() } label: {
            Image(systemName: "person.badge.plus").font(.system(size: 15)).foregroundStyle(Color.ink)
                .frame(width: 44, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(state.isSending).accessibilityLabel(tr("Add people"))
        // Above the bar: beside the button it would cover the text and the names.
        .widePopover(isPresented: isChoosing, arrowEdge: .bottom, width: 340) { PeopleList(state: state, room: chooseTop - 80) }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { chooseTop = $0 }
        .narrowSheet(isPresented: isChoosing) { PeopleList(state: state).sheetStyle().presentationDetents([.medium, .large]) }
    }

    private var targetText: String {
        guard let first = state.people.first else { return tr("Reply") }
        if state.people.count > 1 { return tr("Reply to \(state.people.count) people: \(state.people.map(\.author).joined(separator: tr(", ")))") }
        return tr("#\(first.floor) \(first.author): \(first.line)")
    }

    private var tools: some View {
        HStack(spacing: 0) {
            MarkdownTools(editor: state.editor)
                .disabled(state.isPreviewing || state.isSending).opacity(state.isPreviewing ? 0.35 : 1)
            if state.isFocused {
                Button { state.hideKeyboard() } label: { MarkdownTools.icon("keyboard.chevron.compact.down", .ink) }
                    .buttonStyle(.plain).accessibilityLabel(tr("Hide keyboard"))
            }
            Button { state.togglePreview() } label: { MarkdownTools.icon(state.isPreviewing ? "pencil" : "eye", state.isPreviewing ? .brand : .ink) }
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
}

private extension Reply {
    var line: String { content.plainText(image: tr("[image]")).replacingOccurrences(of: "\n", with: " ") }
    func isBySameAuthor(as other: Reply) -> Bool { author.lowercased() == other.author.lowercased() }
}

/// Everyone in the topic, to be answered together. A choice counts at once, so closing it in any way keeps it.
private struct PeopleList: View {
    let state: ReplyState
    /// How high a popover can be. A higher one would be cut off in a small window, or until the keyboard is gone.
    var room = CGFloat.infinity
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPopover) private var isPopover

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: tr("Reply to")) {
                Button { dismiss() } label: {
                    Text(tr("Done")).font(.app(16, .medium)).foregroundStyle(Color.brand).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if isPopover {
                // A popover is as high as its content, and a scrolling list has no height of its own.
                ScrollView { rows.padding(.vertical, 6) }.scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(CGFloat(state.candidates.count) * Self.rowHeight + 12, 420, max(room, 120)))
            } else {
                ScrollView { rows.cardSurface().padding(.horizontal, 18).padding(.bottom, 30) }
            }
        }
    }

    private static var rowHeight: CGFloat { Platform.size(60, mac: 46) * max(1, Settings.shared.textScale) }

    private var rows: some View {
        LazyVStack(spacing: 0) {
            ForEach(state.candidates) { person in
                if person.id != state.candidates.first?.id {
                    Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 62)
                }
                row(person)
            }
        }
    }

    private func row(_ person: Reply) -> some View {
        let isChosen = state.isChosen(person)
        return Button { state.toggle(person) } label: {
            HStack(spacing: 12) {
                Avatar(url: person.avatar, size: Platform.size(34, mac: 28))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(person.author).font(.app(15, .medium)).foregroundStyle(Color.ink)
                        Text("#\(person.floor)").font(.app(12)).monospacedDigit().foregroundStyle(Color.soft)
                    }
                    Text(person.line).font(.app(13)).foregroundStyle(Color.soft)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.system(size: Platform.size(20, mac: 16)))
                    .foregroundStyle(isChosen ? Color.brand : .soft.opacity(0.5))
            }
            .padding(.horizontal, 16).frame(minHeight: Self.rowHeight).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("#\(person.floor) \(person.author): \(person.line)")).accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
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
