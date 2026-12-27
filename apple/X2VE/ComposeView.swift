import SwiftUI
import UIKit
import X2VEKit

struct ComposeRequest: Identifiable {
    let id = UUID()
    /// The node the user was looking at.
    let node: NodeRef?
}

/// Kept on the device until the topic is posted, even when the app quits.
private struct TopicDraft: Codable {
    var title = ""
    var content = ""
    var node: NodeRef?

    private static let key = "topicDraft"
    static var saved: TopicDraft {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(TopicDraft.self, from: $0) } ?? TopicDraft()
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

@MainActor @Observable
final class ComposeState: EditorOwner {
    var title: String { didSet { if title != oldValue { save() } } }
    var node: NodeRef? { didSet { save() } }
    private(set) var contentLength = 0
    private(set) var isSending = false
    private(set) var isPreviewing = false
    private(set) var preview: [Block]?
    private(set) var error: String?
    private(set) var isFocused = false
    @ObservationIgnored var height: CGFloat = 0
    @ObservationIgnored private var content: String
    @ObservationIgnored private(set) lazy var editor: MarkdownEditor = {
        let editor = MarkdownEditor(identifier: "topic-text") { tr("Content (optional)") }
        editor.replaceAll(content)
        editor.owner = self
        return editor
    }()

    init(node: NodeRef?) {
        let draft = TopicDraft.saved
        title = draft.title
        content = draft.content
        contentLength = draft.content.utf16.count
        self.node = node ?? draft.node
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedContent: String { content.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Why the site would refuse the text.
    var limit: String? {
        if trimmedTitle.utf16.count > V2EXClient.titleLimit { return tr("The title is too long: \(trimmedTitle.utf16.count) of 120 characters") }
        if contentLength > V2EXClient.contentLimit { return tr("The content is too long: \(contentLength) of 20000 characters") }
        return nil
    }
    var canPost: Bool { !isSending && !trimmedTitle.isEmpty && node != nil && limit == nil }

    private func save() { TopicDraft(title: title, content: content, node: node).save() }

    func textChanged() {
        content = editor.text
        contentLength = content.utf16.count
        save()
        if isPreviewing { isPreviewing = false }  // Typing goes back to writing
    }
    func focusChanged(_ focused: Bool) { isFocused = focused }
    func keyboardShows() {}

    func togglePreview() {
        isPreviewing.toggle()
        guard isPreviewing else { return }
        preview = nil
        error = nil
        let text = trimmedContent
        Task {
            do {
                let blocks = try await V2EXClient.shared.previewTopic(text)
                if isPreviewing, text == trimmedContent { preview = blocks }
            } catch is CancellationError {
            } catch {
                isPreviewing = false
                self.error = error.localizedDescription
            }
        }
    }

    /// Returns the new topic's number once the site has accepted it. Anything else keeps the draft.
    func post() async -> Int? {
        guard canPost, let node else { return nil }
        isSending = true
        error = nil
        defer { isSending = false }
        do {
            let id = try await V2EXClient.shared.createTopic(title: trimmedTitle, content: trimmedContent, node: node)
            TopicDraft().save()
            return id
        } catch {
            isPreviewing = false
            self.error = error.localizedDescription
            return nil
        }
    }
}

struct ComposeSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var state: ComposeState
    @State private var choosesNode = false
    @FocusState private var titleFocused: Bool

    init(request: ComposeRequest) { _state = State(initialValue: ComposeState(node: request.node)) }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: tr("New topic")) { postButton }
            if let problem = state.limit ?? state.error {
                Text(problem).font(.app(14)).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.bottom, 10)
            }
            VStack(spacing: 0) {
                nodeRow
                line
                titleField
                line
                contentField
                line
                tools
            }
            .cardSurface().padding(.horizontal, Platform.size(18, mac: 12)).padding(.bottom, 12)
        }
        .interactiveDismissDisabled(state.isSending)
        .sheet(isPresented: $choosesNode) {
            NodesSheet { state.node = $0 }.environment(app).sheetStyle().macSheet(height: 520)
        }
        .onAppear { if state.title.isEmpty { titleFocused = true } }
    }

    private var line: some View { Divider().padding(.leading, 18) }

    private var postButton: some View {
        Button {
            Task {
                guard let id = await state.post() else { return }
                Haptics.light()
                dismiss()
                app.show(.topic(id))
            }
        } label: {
            Text(tr("Post")).font(.app(15, .semibold)).foregroundStyle(state.canPost ? .white : Color.soft)
                .opacity(state.isSending ? 0 : 1).overlay { if state.isSending { ProgressView() } }
                .padding(.horizontal, 18).frame(height: Platform.size(36, mac: 28))
                .background(state.canPost ? Color(red: 0.18, green: 0.44, blue: 0.85) : Color.selected, in: Capsule())
                .frame(minHeight: Platform.size(44, mac: 30)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!state.canPost).keyboardShortcut(.return, modifiers: .command)
        .accessibilityIdentifier("post-topic")
    }

    private var nodeRow: some View {
        Button { choosesNode = true } label: {
            HStack(spacing: 10) {
                if let node = state.node {
                    NodeIcon(node: node)
                    Text(node.title).foregroundStyle(Color.ink).lineLimit(1)
                } else {
                    Text(tr("Choose a node")).foregroundStyle(Color.brand)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.soft)
            }
            .font(.app(16)).padding(.horizontal, 18).frame(minHeight: Platform.size(50, mac: 38)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(state.isSending).accessibilityIdentifier("topic-node")
    }

    private var titleField: some View {
        TextField(tr("Title"), text: $state.title, prompt: Text(tr("Title")).foregroundStyle(Color.soft), axis: .vertical)
            .font(.app(18, .semibold)).foregroundStyle(Color.ink).lineLimit(1...3).focused($titleFocused)
            .onChange(of: state.title) { _, title in
                // Return goes on to the content; pasted line breaks become spaces.
                guard title.contains(where: \.isNewline) else { return }
                let isReturn = title.last?.isNewline == true
                state.title = title.split(whereSeparator: \.isNewline).joined(separator: " ")
                if isReturn { state.editor.becomeFirstResponder() }
            }
            .modifier(NoAutocorrectionInTests())
            .padding(.horizontal, 18).padding(.vertical, 13).disabled(state.isSending)
            .accessibilityIdentifier("topic-title")
    }

    private var contentField: some View {
        MarkdownEditorView(editor: state.editor)
            .overlay(alignment: .topLeading) {
                if state.contentLength == 0 {
                    Text(tr("Content (optional)")).font(.app(17)).foregroundStyle(Color.soft)
                        .padding(.leading, 18).padding(.top, 11).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .opacity(state.isPreviewing ? 0 : 1)
            .overlay { if state.isPreviewing { preview } }
            .frame(maxHeight: .infinity).clipped()
    }

    @ViewBuilder
    private var preview: some View {
        if let blocks = state.preview {
            ScrollView {
                RichContent(blocks: blocks, size: 17).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.vertical, 14)
            }
            .accessibilityIdentifier("topic-preview")
        } else {
            ProgressView()
        }
    }

    private var tools: some View {
        HStack(spacing: 0) {
            MarkdownTools(editor: state.editor).disabled(state.isPreviewing || state.isSending).opacity(state.isPreviewing ? 0.35 : 1)
            if !Platform.isMac, state.isFocused || titleFocused {
                Button { titleFocused = false; state.editor.resignFirstResponder() } label: { MarkdownTools.icon("keyboard.chevron.compact.down", .ink) }
                    .buttonStyle(.plain).accessibilityLabel(tr("Hide keyboard"))
            }
            Button { state.togglePreview() } label: { MarkdownTools.icon(state.isPreviewing ? "pencil" : "eye", state.isPreviewing ? .brand : .ink) }
                .buttonStyle(.plain).disabled(state.contentLength == 0 || state.isSending).opacity(state.contentLength == 0 ? 0.35 : 1)
                .accessibilityLabel(state.isPreviewing ? tr("Keep writing") : tr("Preview"))
        }
        .padding(.trailing, 6)
    }
}

private struct NoAutocorrectionInTests: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        // Typing with autocorrection on deadlocks the iOS 27 simulator.
        content.autocorrectionDisabled(ProcessInfo.processInfo.environment["X2VE_HOST"] != nil)
        #else
        content
        #endif
    }
}
