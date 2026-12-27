import SwiftUI
import X2VEKit

@MainActor @Observable
final class FeedStore {
    private(set) var topics: [TopicSummary] = [] {
        didSet {
            ImageLoader.shared.prefetch(topics.map(\.avatar))
            TopicHeading.remember(topics)
        }
    }
    private(set) var loaded = false
    private(set) var error: String?
    private(set) var needsSignIn = false
    private(set) var isHidden = false
    private(set) var hasMore = false
    private var page = 1
    private var isLoadingMore = false
    /// The minute of the last answer. Rows show ages, so they update when it changes even if the topics do not.
    private(set) var stamp = 0

    /// Reaching this topic loads the next page, well before the end of the list comes into view.
    var trigger: Int? { hasMore ? topics.dropLast(12).last?.id : nil }

    func open(_ feed: Feed) async {
        guard !loaded else { return }
        if topics.isEmpty, let cached = await V2EXClient.shared.cachedTopics(feed) { topics = cached.topics }
        await refresh(feed)
    }

    func refresh(_ feed: Feed) async {
        error = nil
        ImageLoader.shared.connect()
        do {
            let result = try await V2EXClient.shared.topics(feed)
            if topics != result.topics { topics = result.topics }
            stamp = Date.minute
            page = 1
            hasMore = result.pageCount > 1
            loaded = true
        } catch is CancellationError {
        } catch {
            needsSignIn = error as? V2EXError == .loginRequired
            isHidden = error as? V2EXError == .hidden
            self.error = error.localizedDescription
        }
    }

    func loadMore(_ feed: Feed) async {
        guard hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let next = page + 1
        guard let result = try? await V2EXClient.shared.topics(feed, page: next), page + 1 == next else { return }
        // If new replies arrive while paging, the same topic can appear on two pages.
        let known = Set(topics.map(\.id))
        topics += result.topics.filter { !known.contains($0.id) }
        page = next
        hasMore = next < result.pageCount
    }
}

struct FeedView: View {
    let feed: Feed
    @Environment(AppModel.self) private var app
    @State private var store = FeedStore()
    /// The favorites are topics and nodes.
    @State private var showsFavoriteNodes = false
    private let account = AccountModel.shared

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if feed == .favorites {
                    Pills(options: [(tr("Topics"), false), (tr("Nodes"), true)], selection: $showsFavoriteNodes)
                        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 8)
                }
                if showsFavoriteNodes { FavoriteNodes() } else { topics }
            }
            .padding(.bottom, 24).readableWidth()
        }
        .background(Color.canvas)
        .refreshable { await Task { await refresh() }.value }
        .task { await store.open(feed) }
        .task { if feed == .favorites { await app.syncNodes(force: true) } }
        .onChange(of: app.refreshes) { Task { await refresh() } }
        .onChange(of: account.account?.username) { Task { await store.refresh(feed) } }
        .navigationTitle(feed.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // A mouse cannot pull to refresh.
            if Platform.isMac {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise").foregroundStyle(Color.ink) }
                        .accessibilityLabel(tr("Refresh"))
                }
            }
            if case .node(let node) = feed {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { app.togglePin(node) } label: {
                        Image(systemName: app.isPinned(node) ? "star.fill" : "star")
                            .foregroundStyle(app.isPinned(node) ? Color.brand : Color.ink)
                    }
                    .accessibilityLabel(app.isPinned(node) ? tr("Remove from sidebar") : tr("Pin to sidebar"))
                }
            }
            if feed != .favorites {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { app.compose() } label: { Image(systemName: "square.and.pencil").foregroundStyle(Color.ink) }
                        .accessibilityLabel(tr("New topic"))
                }
            }
        }
    }

    private func refresh() async {
        async let nodes: Void = feed == .favorites ? app.syncNodes(force: true) : ()
        await store.refresh(feed)
        await nodes
    }

    @ViewBuilder
    private var topics: some View {
        if let error = store.error, !store.topics.isEmpty {
            Text(tr("\(error). Showing earlier content."))
                .font(.app(13)).foregroundStyle(Color.soft).padding(.vertical, 10)
        }
        ForEach(store.topics.filter { !account.isBlocked($0.author) }) { topic in
            FeedRow(topic: topic, showsNode: showsNode, stamp: store.stamp).equatable()
                .onAppear { if topic.id == store.trigger { Task { await store.loadMore(feed) } } }
        }
        if store.topics.isEmpty {
            if let error = store.error {
                StatusView(title: error, signIn: store.needsSignIn) { Task { await store.refresh(feed) } }
            } else if store.loaded {
                StatusView(title: tr("No topics here yet"))
            } else {
                ProgressView().padding(.vertical, 160)
            }
        } else if store.hasMore {
            ProgressView().padding(.vertical, 24)
                .task(id: store.topics.count) { await store.loadMore(feed) }
        }
    }

    private var showsNode: Bool {
        if case .node = feed { false } else { true }
    }
}

/// The same nodes as in the sidebar.
private struct FavoriteNodes: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openRoute) private var openRoute

    var body: some View {
        if app.pinned.isEmpty { StatusView(title: tr("No nodes here yet")) }
        ForEach(app.pinned) { node in
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    // Beside the page, the list itself changes to the node, as it does from the sidebar.
                    Button { if Layout.shared.isWide { app.select(.node(node)) } else { openRoute(.node(node)) } } label: {
                        HStack(spacing: 12) {
                            NodeIcon(node: node).frame(width: 26, height: 26)
                            Text(node.title).font(.app(17)).foregroundStyle(Color.ink).lineLimit(1)
                            Spacer(minLength: 8)
                            if !app.siteNodes.contains(node.name) { Text(tr("Only on this device")).font(.app(13)).foregroundStyle(Color.soft) }
                        }
                        .padding(.leading, 20).frame(minHeight: Platform.size(54, mac: 38)).contentShape(Rectangle())
                    }
                    Button { app.togglePin(node) } label: {
                        Image(systemName: "star.fill").font(.system(size: 15)).foregroundStyle(Color.brand)
                            .frame(width: 54, height: Platform.size(54, mac: 38)).contentShape(Rectangle())
                    }
                    .accessibilityLabel(tr("Remove \(node.title) from favorites"))
                }
                .buttonStyle(.plain)
                Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 58).padding(.trailing, 20)
            }
        }
    }
}

/// Looks up on its own whether the topic was read, so opening one does not rebuild the list.
private struct FeedRow: View, Equatable {
    let topic: TopicSummary
    let showsNode: Bool
    let stamp: Int
    @Environment(AppModel.self) private var app

    nonisolated static func == (a: Self, b: Self) -> Bool { a.topic == b.topic && a.showsNode == b.showsNode && a.stamp == b.stamp }

    /// Marks the topic shown beside the list.
    private var isOpen: Bool { Layout.shared.isWide && app.path.first == .topic(topic.id) }

    var body: some View {
        VStack(spacing: 0) {
            RouteLink(route: .topic(topic.id)) {
                TopicRow(topic: topic, showsNode: showsNode, isRead: app.isRead(topic.id) && !isOpen, stamp: stamp).equatable()
            }
            .buttonStyle(RowButtonStyle())
            .background { if isOpen { RoundedRectangle(cornerRadius: Platform.size(14, mac: 10), style: .continuous).fill(Color.selected).padding(.horizontal, 8) } }
            .hoverFill(radius: 10, inset: 8)
            .memberTarget(topic.author, avatar: topic.avatar)
            Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 32 + TopicRow.avatar).padding(.trailing, 20)
        }
    }
}

struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? Color.subtle : .clear).hoverEffect(.highlight)
    }
}

struct TopicRow: View, Equatable {
    let topic: TopicSummary
    let showsNode: Bool
    let isRead: Bool
    static let avatar = Platform.size(36, mac: 32)
    /// Off on the author's own page.
    var showsAuthor = true
    /// Changes when the age has to be written again.
    var stamp = 0

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if showsAuthor { Avatar(url: topic.avatar, size: Self.avatar) }
            VStack(alignment: .leading, spacing: 6) {
                Text(topic.title)
                    .font(.app(17)).lineSpacing(3)
                    .foregroundStyle(isRead ? Color.soft : Color.ink)
                    .multilineTextAlignment(.leading)
                Text(meta).font(.app(13)).foregroundStyle(Color.soft).lineLimit(1)
            }
            Spacer(minLength: 4)
            if topic.replies > 0 {
                Text("\(topic.replies)")
                    .font(.app(13, .medium)).monospacedDigit().foregroundStyle(Color.soft)
                    .padding(.top, 3)
                    .accessibilityLabel(tr("\(topic.replies) replies"))
            }
        }
        .padding(.horizontal, 20).padding(.vertical, Platform.size(14, mac: 11))
        .contentShape(Rectangle())
    }

    private var meta: String {
        [showsNode ? topic.node?.title : nil, showsAuthor ? topic.author : nil, topic.lastActive?.ago]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
