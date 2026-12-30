import SwiftUI
import X2VEKit

/// What a list already shows of a topic, so that its page has a heading before it has loaded.
struct TopicHeading: Equatable {
    var title: String
    var author = ""
    var avatar: URL?
    var node: NodeRef?
    var date: Date?

    @MainActor private static var known: [Int: TopicHeading] = [:]
    @MainActor static func of(_ id: Int) -> TopicHeading? { known[id] }

    @MainActor static func remember(_ topics: [TopicSummary]) {
        for topic in topics {
            known[topic.id] = TopicHeading(title: topic.title, author: topic.author,
                                           avatar: topic.avatar ?? MemberLink.avatars[topic.author], node: topic.node)
        }
    }
    /// From places that only name the topic; a list knows more, so it wins.
    @MainActor static func remember(_ id: Int, title: String, node: NodeRef? = nil) {
        if known[id] == nil, !title.isEmpty { known[id] = TopicHeading(title: title, node: node) }
    }
}

@MainActor @Observable
final class TopicStore {
    let id: Int
    private(set) var topic: TopicDetail?
    private(set) var replies: [Reply] = [] {
        didSet { ImageLoader.shared.prefetch(replies.map(\.avatar)) }
    }
    private(set) var conversation = Conversation()
    /// Without the ones below folded replies.
    private(set) var rows: [ThreadRow] = []
    private(set) var style = Settings.shared.replyStyle
    @ObservationIgnored private var allRows: [ThreadRow] = []
    @ObservationIgnored private var folded: Set<Int> = []
    private(set) var error: String?
    private(set) var needsSignIn = false
    private var pages: [[Reply]] = []
    private(set) var hasMore = false
    private(set) var moreFailed = false
    private var page = 1
    private var loaded = false
    private var isLoadingMore = false
    private var version = 0
    /// The minute of the last answer. Rows show ages, so they update when it changes even if the replies do not.
    private(set) var stamp = 0

    /// Reaching this reply loads the next page, well before the end comes into view.
    var trigger: Int? { hasMore ? rows.dropLast(15).last?.id : nil }

    @ObservationIgnored private let early: TopicHeading?
    var heading: TopicHeading? {
        guard let topic else { return early }
        return TopicHeading(title: topic.title, author: topic.author, avatar: topic.avatar, node: topic.node, date: topic.date)
    }

    init(id: Int) {
        self.id = id
        early = TopicHeading.of(id)
    }

    /// A finished topic that never loads anything, for WarmUp.
    init(sample: TopicDetail) {
        id = sample.id
        early = nil
        topic = sample
        replies = sample.replies
        conversation = Conversation(replies)
        allRows = conversation.rows(replies, style: style)
        rows = allRows
        loaded = true
    }

    func open() async {
        guard !loaded else { return }
        if topic == nil, let cached = await V2EXClient.shared.cachedTopic(id) { await show(cached) }
        await refresh()
    }

    func refresh() async {
        error = nil
        do {
            await show(try await V2EXClient.shared.topic(id))
            loaded = true
            hasMore = (topic?.pageCount ?? 1) > 1
        } catch is CancellationError {
        } catch {
            needsSignIn = error as? V2EXError == .loginRequired
            self.error = error.localizedDescription
        }
    }

    /// For the menu: does nothing deep in a long topic, where starting over would lose the place.
    func reload() async { if page == 1 { await refresh() } }

    func loadMore() async {
        guard hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        moreFailed = false
        defer { isLoadingMore = false }
        let next = page + 1
        do {
            let result = try await V2EXClient.shared.topic(id, page: next)
            guard page + 1 == next else { return }
            let known = Set(pages.joined().map(\.id))
            let added = result.replies.filter { !known.contains($0.id) }
            pages.append(added)
            page = next
            let arrangement = await arranged()
            // Together with the rows: the end of the list asks for the next page as soon as they change.
            hasMore = next < result.pageCount
            isLoadingMore = false
            apply(arrangement)
        } catch is CancellationError {
        } catch {
            moreFailed = true
        }
    }

    private func show(_ detail: TopicDetail) async {
        stamp = Date.minute
        page = 1
        guard topic != detail || pages != [detail.replies] else { return }
        pages = [detail.replies]
        let result = await arranged(with: detail)
        if topic == nil, early != nil { withAnimation(.easeOut(duration: 0.2)) { topic = detail } }
        else if topic != detail { topic = detail }
        apply(result)
    }

    private struct Arrangement: Sendable {
        let replies: [Reply], conversation: Conversation, rows: [ThreadRow], style: ReplyStyle
        let version: Int
    }

    /// Rebuilds the threads without blocked users. Each page forms its own threads.
    func arrange() async { apply(await arranged()) }

    private func apply(_ result: Arrangement) {
        guard result.version == version else { return }  // A newer one is on its way
        conversation = result.conversation
        if style != result.style { style = result.style }
        allRows = result.rows
        let shown = Conversation.visible(allRows, folded: folded)
        if rows != shown { rows = shown }
        if replies != result.replies { replies = result.replies }
    }

    func toggleFold(_ id: Int) {
        if folded.remove(id) == nil { folded.insert(id) }
        withAnimation(.snappy(duration: 0.25)) { rows = Conversation.visible(allRows, folded: folded) }
    }

    /// Works out the threads and lays out every text away from the main thread, so rows only have to appear.
    private func arranged(with detail: TopicDetail? = nil) async -> Arrangement {
        version += 1
        let version = version, pages = pages, style = Settings.shared.replyStyle, blocked = Set(AccountModel.shared.blocked)
        let scale = SelectableText.scale, width = Layout.shared.textWidth
        return await Task.detached(priority: .userInitiated) {
            let visible = pages.map { $0.filter { !blocked.contains($0.author.lowercased()) } }
            let replies = visible.flatMap { $0 }
            let conversation = Conversation(replies)
            let rows = visible.flatMap { conversation.rows($0, style: style) }
            func prepare(_ rows: some Sequence<ThreadRow>) {
                for row in rows {
                    RichContent.prepare(row.reply.content, size: 16, scale: scale, width: width - row.inset(style))
                }
            }
            if let detail { RichContent.prepare(detail.content, size: 17, scale: scale, width: width) }
            // The first screens now; the rest while the user is already reading.
            prepare(rows.prefix(15))
            Task.detached(priority: .utility) { prepare(rows.dropFirst(15)) }
            return Arrangement(replies: replies, conversation: conversation, rows: rows, style: style, version: version)
        }.value
    }

    // MARK: Actions

    func thankTopic() async throws {
        try await V2EXClient.shared.thank(topic: id)
        topic?.access?.thanked = true
    }

    func thank(_ reply: Reply) async throws {
        try await V2EXClient.shared.thank(reply: reply.id)
        for page in pages.indices {
            guard let index = pages[page].firstIndex(where: { $0.id == reply.id }) else { continue }
            pages[page][index].thanked = true
            pages[page][index].thanks += 1
        }
        await arrange()
    }

    func toggleFavorite() async throws {
        guard let access = topic?.access else { throw V2EXError.loginRequired }
        topic?.access?.favorited = try await V2EXClient.shared.setFavorite(!access.favorited, topic: id)
    }
}

struct TopicView: View {
    @Environment(AppModel.self) private var app
    @State private var store: TopicStore
    @State private var onlyOP = false
    @State private var showsActions = false
    @State private var focused: Reply?
    @State private var selected: Reply?
    /// Where the button for `selected` was tapped, for wide windows.
    @State private var selectedAt = CGRect.zero
    @State private var reply: ReplyState
    @State private var thanking: Thanks?
    @State private var problem: String?
    @State private var notice: String?
    @State private var busy = false
    private var isSample = false
    private let account = AccountModel.shared

    private enum Thanks { case topic, reply(Reply) }

    init(id: Int) {
        _store = State(initialValue: TopicStore(id: id))
        _reply = State(initialValue: ReplyState(topic: id))
    }

    init(sample: TopicDetail) {
        _store = State(initialValue: TopicStore(sample: sample))
        _reply = State(initialValue: ReplyState(topic: sample.id))
        isSample = true
    }

    var body: some View {
        ScrollViewReader { proxy in
            page.onAppear {
                reply.drafts = app.drafts
                reply.loadDraft()
                reply.scroll = { id in
                    // The keyboard's own curve. Moves only as far as needed, and not at all if the reply is in view anyway.
                    withAnimation(.interpolatingSpring(mass: 3, stiffness: 1000, damping: 500)) { proxy.scrollTo(id) }
                }
                reply.findPeople = { store.conversation.people(besides: account.account?.username) }
                reply.hasPeople = { store.replies.contains { !isMe($0.author) } }
                reply.findMentions = {
                    Mention.people(author: store.topic.map { Mention.Person(name: $0.author, avatar: $0.avatar) }, replies: store.replies)
                }
                reply.isHidden = { isMe($0) || account.isBlocked($0) }
                reply.linksReplies = { store.topic?.access?.linksReplies ?? true }
                reply.sent = { show(tr("Reply sent")); Task { await store.refresh() } }
            }
        }
    }

    private var page: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if store.topic != nil, let error = store.error {
                    Text(tr("\(error). Showing earlier content."))
                        .font(.app(13)).foregroundStyle(Color.soft).padding(.bottom, 12)
                }
                // The same view before and after loading, so the heading stays put while the rest appears below it.
                if let heading = store.heading { header(heading).padding(.bottom, 16) }
                if let topic = store.topic {
                    content(topic).transition(.opacity)
                    replyList(topic)
                } else if let error = store.error {
                    StatusView(title: error, signIn: store.needsSignIn) { Task { await store.refresh() } }
                } else if store.heading != nil {
                    TextPlaceholder()
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 160)
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 40)
            .background { TapToHideKeyboard(state: reply) }
            .readableWidth()
        }
        .background(Color.canvas)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await Task { await store.refresh() }.value }
        .task {
            await store.open()
            if store.topic != nil, !isSample { app.markRead(store.id) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                let title = store.heading?.title ?? "V2EX"
                ShareLink(item: URL(string: "https://www.v2ex.com/t/\(store.id)")!, subject: Text(title), preview: SharePreview(title)) {
                    Image(systemName: "square.and.arrow.up").foregroundStyle(Color.ink)
                }
                .accessibilityLabel(tr("Share"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showsActions = true } label: { Image(systemName: "ellipsis").foregroundStyle(Color.ink) }
                    .accessibilityLabel(tr("More"))
                    .widePopover(isPresented: $showsActions) { topicActions }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if store.topic != nil {
                ReplyBar(state: reply, signIn: account.account == nil ? { app.askToSignIn() } : nil)
                    .overlay(alignment: .top) { noticeLabel }
            }
        }
        .onChange(of: account.account?.username) { Task { await store.refresh() } }
        .onChange(of: Settings.shared.replyStyle) { Task { await store.arrange() } }
        .onChange(of: account.blocked) {
            reply.dropHidden()
            Task { await store.arrange() }
        }
        .onChange(of: app.path) { reply.pause() }
        .onChange(of: app.refreshes) { Task { await store.reload() } }
        .onGeometryChange(for: CGFloat.self) { min($0.size.width, Layout.readable) - 40 } action: { if !isSample { Layout.shared.textWidth = $0 } }
        .narrowSheet(isPresented: $showsActions) {
            topicActions.sheetStyle().sheetHeight(ActionList.height(TopicActions.count(author: store.topic?.author ?? "")))
        }
        .coordinateSpace(.named(Self.space))
        .widePopover(isPresented: showsSelected, anchor: selectedAt) { if let selected { replyActions(selected) } }
        .narrowSheet(isPresented: showsSelected) {
            if let selected {
                replyActions(selected).sheetStyle()
                    .sheetHeight(ActionList.height(ReplyActions.count(selected, hasThread: hasThread(selected))))
            }
        }
        .alert(tr("Send thanks?"), isPresented: Binding { thanking != nil } set: { if !$0 { thanking = nil } }, presenting: thanking) { target in
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Send thanks")) {
                run(tr("Thanks sent")) {
                    switch target {
                    case .topic: try await store.thankTopic()
                    case .reply(let reply): try await store.thank(reply)
                    }
                }
            }
        } message: { _ in Text(tr("V2EX takes some of your coins for this, and it cannot be undone.")) }
        .alert(tr("That did not work"), isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
            Button(tr("OK")) {}
        } message: { Text(problem ?? "") }
        .sheet(item: $focused) { reply in
            ConversationSheet(replies: store.conversation.thread(of: reply), focused: reply.id) { app.path.append($0) }
                .sheetStyle().presentationDetents([.medium, .large])
        }
    }

    fileprivate static let space = "topic"
    private var showsSelected: Binding<Bool> { Binding { selected != nil } set: { if !$0 { selected = nil } } }
    private func isMe(_ name: String) -> Bool { name.lowercased() == account.account?.username.lowercased() }
    private func hasThread(_ reply: Reply) -> Bool { store.conversation.thread(of: reply).count > 1 }

    private var topicActions: some View {
        TopicActions(id: store.id, title: store.topic?.title ?? "", author: store.topic?.author ?? "",
                     access: store.topic?.access, onlyOP: $onlyOP, choose: thankOrFavorite) {
            run(tr("Reported to V2EX")) { try await V2EXClient.shared.report(topic: store.id) }
        }
        .environment(app)
    }

    private func replyActions(_ target: Reply) -> some View {
        ReplyActions(reply: target, hasThread: hasThread(target)) { action in
            selected = nil
            switch action {
            case .reply: signedIn { reply.answer(target) }
            case .thank: signedIn { OpenPopover.afterClosing { thanking = .reply(target) } }
            case .conversation: OpenPopover.afterClosing { focused = target }
            case .block: block(target.author)
            }
        }
    }

    private func thankOrFavorite(_ action: TopicActions.Action) {
        signedIn {
            switch action {
            case .thank: OpenPopover.afterClosing { thanking = .topic }
            case .favorite:
                let added = store.topic?.access?.favorited != true
                run(added ? tr("Added to favorites") : tr("Removed from favorites")) { try await store.toggleFavorite() }
            }
        }
    }

    @ViewBuilder
    private var noticeLabel: some View {
        if let notice {
            Text(notice).font(.app(14, .medium)).foregroundStyle(Color.ink)
                .padding(.horizontal, 16).padding(.vertical, 10).glassCapsule()
                .offset(y: -44).transition(.opacity)
        }
    }

    private func signedIn(_ action: () -> Void) {
        if account.account == nil { app.askToSignIn() } else { action() }
    }

    private func block(_ name: String) {
        account.block(name)
        show(tr("Blocked \(name)"))
    }

    private func show(_ text: String) {
        withAnimation { notice = text }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if notice == text { withAnimation { notice = nil } }
        }
    }

    private func run(_ success: String?, _ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await work()
                Haptics.light()
                if let success { show(success) }
            } catch is CancellationError {
            } catch V2EXError.loginRequired { app.askToSignIn()
            } catch { OpenPopover.afterClosing { problem = error.localizedDescription } }
        }
    }

    private func header(_ topic: TopicHeading) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(topic.title).font(.app(24, .semibold)).lineSpacing(4).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                if topic.author.isEmpty {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.subtle).frame(width: 32, height: 32)
                } else {
                    MemberLink(name: topic.author, avatar: topic.avatar) {
                        HStack(spacing: 10) {
                            Avatar(url: topic.avatar, size: 32)
                            Text(topic.author).font(.app(15, .medium)).foregroundStyle(Color.ink)
                        }
                    }
                }
                Text(topic.date?.ago ?? "").font(.app(13)).foregroundStyle(Color.soft)
                Spacer(minLength: 0)
                if let node = topic.node {
                    RouteLink(route: .node(node)) {
                        Text(node.title).font(.app(13)).foregroundStyle(Color.soft).lineLimit(1)
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(Color.subtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func content(_ topic: TopicDetail) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            RichContent(blocks: topic.content, size: 17)
            ForEach(Array(topic.supplements.enumerated()), id: \.offset) { index, item in
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("Supplement \(index + 1)") + " · " + (item.date?.ago ?? "")).font(.app(13)).foregroundStyle(Color.soft)
                    RichContent(blocks: item.content, size: 16)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.subtle, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .padding(.bottom, 28)
    }

    @ViewBuilder
    private func replyList(_ topic: TopicDetail) -> some View {
        HStack {
            Text(topic.replyCount > 0 ? tr("\(topic.replyCount) replies") : tr("No replies yet"))
            Spacer()
            if onlyOP { Button(tr("OP only ×")) { onlyOP = false }.buttonStyle(.plain).foregroundStyle(Color.brand) }
        }
        .font(.app(13)).foregroundStyle(Color.soft).padding(.bottom, 4)

        if onlyOP {
            // Threads are incomplete when showing only the original poster, so list replies flat with quotes.
            ForEach(store.replies.filter(\.isOP)) { reply in
                Rectangle().fill(Color.hairline).frame(height: 0.5)
                ReplyRow(reply: reply, quoted: store.conversation.parent(of: reply), openThread: { focused = reply }, more: { selectedAt = $0; selected = reply })
                    .padding(.vertical, 16)
            }
        } else {
            ForEach(store.rows) { row in
                ThreadRowView(row: row, style: store.style, stamp: store.stamp, openThread: { focused = row.reply }, more: { selectedAt = $0; selected = row.reply },
                              fold: { store.toggleFold(row.id) }).equatable()
                    .onAppear { if row.id == store.trigger { Task { await store.loadMore() } } }
            }
        }
        if store.moreFailed {
            StatusView(title: tr("Could not load more replies")) { Task { await store.loadMore() } }
        } else if store.hasMore {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
                .task(id: store.replies.count) { await store.loadMore() }
        }
    }
}

/// Stands in for text that is on its way. Shows up only when the wait gets noticeable.
private struct TextPlaceholder: View {
    @State private var isVisible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            ForEach([1, 0.94, 0.98, 0.6], id: \.self) { width in
                Capsule().fill(Color.track).frame(height: 11).frame(maxWidth: .infinity)
                    .scaleEffect(x: width, anchor: .leading)
            }
        }
        .padding(.top, 6)
        .phaseAnimator([1, 0.45]) { bars, opacity in bars.opacity(opacity) } animation: { _ in .easeInOut(duration: 0.8) }
        .opacity(isVisible ? 1 : 0)
        .task {
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.easeOut(duration: 0.25)) { isVisible = true }
        }
        .accessibilityElement().accessibilityLabel(tr("Loading"))
    }
}

struct ReplyRow: View {
    let reply: Reply
    /// Quotes one line of the parent when it is not nearby.
    var quoted: Reply?
    /// Shows only the floor number when the parent is in the same thread but is not the first comment.
    var target: Reply?
    /// Names the parent in a small link that shows it in place.
    var chip: Reply?
    /// The same for the replies that answer this one.
    var answers: [Reply] = []
    /// The parent, its parent and so on, quoted inside each other.
    var ancestors: [Reply] = []
    /// How many answers are folded away.
    var hidden = 0
    var unfold: () -> Void = {}
    var avatarSize: CGFloat = 32
    var openThread: () -> Void = {}
    /// Opens the actions for this reply, given the button's place on the page; nil hides the button.
    var more: ((CGRect) -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: avatarSize < 32 ? 10 : 12) {
            MemberLink(name: reply.author, avatar: reply.avatar) { Avatar(url: reply.avatar, size: avatarSize) }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    MemberLink(name: reply.author, avatar: reply.avatar) {
                        Text(reply.author).font(.app(14, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                    }
                    .accessibilityHidden(true)  // The avatar already leads there
                    if reply.isOP {
                        Text(tr("OP")).font(.app(12, .medium)).foregroundStyle(Color.brand).fixedSize()
                    }
                    if let target {
                        Button(action: openThread) {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.right").font(.system(size: 10, weight: .medium))
                                Text("#\(target.floor)").monospacedDigit()
                            }
                            .font(.app(12)).foregroundStyle(Color.brand).fixedSize()
                            .padding(.vertical, 12).padding(.horizontal, 6).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).padding(.vertical, -12).padding(.horizontal, -6)
                        .accessibilityLabel(tr("Reply to floor \(target.floor), \(target.author)"))
                        .accessibilityHint(tr("View conversation")).accessibilityIdentifier("parent")
                    }
                    if let chip { ReplyChip(reply: chip, isParent: true) }
                    Text(reply.date?.ago ?? "").font(.app(12)).foregroundStyle(Color.soft).fixedSize()
                    Spacer(minLength: 4)
                    if reply.thanks > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: reply.thanked == true ? "heart.fill" : "heart")
                            Text("\(reply.thanks)").monospacedDigit()
                        }
                        .font(.app(12)).foregroundStyle(reply.thanked == true ? Color.brand : .soft).fixedSize()
                        .accessibilityElement().accessibilityLabel(tr("Thanked \(reply.thanks) times"))
                    }
                    Text("#\(reply.floor)").font(.app(12)).monospacedDigit().foregroundStyle(Color.soft).fixedSize()
                        .accessibilityLabel(tr("Floor \(reply.floor)"))
                    if let more {
                        // The place is only read when tapped, so scrolling costs nothing.
                        GeometryReader { place in
                            Button { more(place.frame(in: .named(TopicView.space))) } label: {
                                Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.soft)
                                    .frame(width: 40, height: 40).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tr("Actions for floor \(reply.floor)"))
                        }
                        .frame(width: 40, height: 40).padding(.vertical, -13).padding(.leading, -8).padding(.trailing, -12)
                    }
                }
                if let quoted {
                    Button(action: openThread) {
                        Text(tr("#\(quoted.floor) \(quoted.author): \(quoted.content.plainText(image: tr("[image]")).replacingOccurrences(of: "\n", with: " "))"))
                            .font(.app(13)).foregroundStyle(Color.soft).lineLimit(1)
                            .padding(.horizontal, 11).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(tr("View conversation")).accessibilityIdentifier("parent")
                }
                if !ancestors.isEmpty {
                    Button(action: openThread) { ReplyQuote(chain: ancestors[...]) }
                        .buttonStyle(.plain).accessibilityHint(tr("View conversation")).accessibilityIdentifier("parent")
                }
                RichContent(blocks: reply.content, size: 16)
                if !answers.isEmpty { ReplyAnswers(replies: answers) }
                if hidden > 0 {
                    Button(action: unfold) {
                        HStack(spacing: 5) {
                            Text(tr("\(hidden) replies"))
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                        }
                        .font(.app(13)).foregroundStyle(Color.brand).padding(.vertical, 10).padding(.trailing, 20).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.vertical, -6).accessibilityHint(tr("Shows the folded replies"))
                }
            }
        }
    }
}

private struct ConversationSheet: View {
    let replies: [Reply]
    let focused: Int
    let open: (Route) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: tr("Conversation"))
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(replies) { reply in
                        ReplyRow(reply: reply).padding(16).cardSurface()
                            .overlay {
                                if reply.id == focused {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .strokeBorder(Color.brand.opacity(0.45), lineWidth: 1)
                                }
                            }
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 30)
            }
        }
        .contentLinks { dismiss(); open($0) }
    }
}

private struct TopicActions: View {
    enum Action { case thank, favorite }
    let id: Int
    let title: String
    let author: String
    let access: TopicAccess?
    @Binding var onlyOP: Bool
    let choose: (Action) -> Void
    let report: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    private let account = AccountModel.shared
    private var url: URL { URL(string: "https://www.v2ex.com/t/\(id)")! }

    /// Thanking, reporting and blocking are for other people's topics.
    private static func isOther(_ author: String) -> Bool { !author.isEmpty && !AccountModel.shared.isMe(author) }
    static func count(author: String) -> Int { isOther(author) ? 7 : 4 }

    var body: some View {
        let isFavorite = access?.favorited == true, isThanked = access?.thanked == true
        VStack(spacing: 0) {
            SheetHeader(title: tr("More"))
            ActionList(items: (Self.isOther(author) ? [
                ActionItem(icon: isThanked ? "heart.fill" : "heart", title: isThanked ? tr("Already thanked") : tr("Thank the author")) {
                    dismiss()
                    if !isThanked { choose(.thank) }
                }
            ] : []) + [
                ActionItem(icon: isFavorite ? "bookmark.fill" : "bookmark", title: isFavorite ? tr("Remove from favorites") : tr("Add to favorites")) {
                    dismiss()
                    choose(.favorite)
                },
                ActionItem(icon: "person", title: onlyOP ? tr("Show all replies") : tr("OP only")) { onlyOP.toggle(); dismiss() },
                ActionItem(icon: "link", title: tr("Copy link")) { UIPasteboard.general.url = url; Haptics.light(); dismiss() },
                ActionItem(icon: "safari", title: tr("Open in browser")) {
                    // openURL would open V2EX links inside the app.
                    UIApplication.shared.open(url)
                    dismiss()
                }
            ] + (!Self.isOther(author) ? [] : [
                ActionItem(icon: "flag", title: tr("Report topic")) {
                    dismiss()
                    if account.account == nil { app.askToSignIn() } else { report() }
                },
                ActionItem(icon: "nosign", title: tr("Block \(author)")) { dismiss(); account.block(author); app.path.removeLast() }
            ]))
            Spacer(minLength: 0)
        }
    }
}

private struct ReplyActions: View {
    enum Action { case reply, thank, conversation, block }
    let reply: Reply
    let hasThread: Bool
    let choose: (Action) -> Void
    private let account = AccountModel.shared

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "#\(reply.floor) \(reply.author)")
            ActionList(items: items)
            Spacer(minLength: 0)
        }
    }

    static func count(_ reply: Reply, hasThread: Bool) -> Int {
        let isMe = AccountModel.shared.isMe(reply.author)
        return 1 + (!isMe && reply.thanked != true ? 1 : 0) + (hasThread ? 1 : 0) + (isMe ? 0 : 1)
    }

    private var items: [ActionItem] {
        var items = [ActionItem(icon: "arrowshape.turn.up.left", title: tr("Reply")) { choose(.reply) }]
        let isMe = account.isMe(reply.author)
        if !isMe, reply.thanked != true { items.append(ActionItem(icon: "heart", title: tr("Send thanks")) { choose(.thank) }) }
        if hasThread { items.append(ActionItem(icon: "bubble.left.and.bubble.right", title: tr("View conversation")) { choose(.conversation) }) }
        if !isMe { items.append(ActionItem(icon: "nosign", title: tr("Block \(reply.author)")) { choose(.block) }) }
        return items
    }
}
