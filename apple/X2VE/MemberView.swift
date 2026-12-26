import SwiftUI
import X2VEKit

/// Opens a member's page. Goes through openURL like links in the text, so it also works inside sheets.
struct MemberLink<Label: View>: View {
    let name: String
    let avatar: URL?
    @ViewBuilder let label: Label
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { MemberLink<EmptyView>.open(name, avatar, openURL) } label: {
            label.padding(6).contentShape(Rectangle()).padding(-6)
        }
        .buttonStyle(.plain).disabled(name.isEmpty).accessibilityLabel(tr("\(name)'s page"))
    }
}

extension MemberLink where Label == EmptyView {
    /// Avatars already on screen, shown on the page before it has loaded.
    @MainActor static var avatars: [String: URL] {
        get { MemberAvatars.known }
        set { MemberAvatars.known = newValue }
    }

    @MainActor static func open(_ name: String, _ avatar: URL?, _ openURL: OpenURLAction) {
        avatars[name] = avatar
        if let url = URL(string: "https://www.v2ex.com/member/\(name)") { openURL(url) }
    }
}

@MainActor private enum MemberAvatars { static var known: [String: URL] = [:] }

extension View {
    /// Makes the avatar at the start of a tappable row lead to its member. A button inside the row itself would not get the taps.
    func memberTarget(_ name: String, avatar: URL?) -> some View {
        overlay(alignment: .topLeading) {
            MemberLink(name: name, avatar: avatar) { Color.clear.frame(width: 36, height: 36) }
                .padding(.leading, 20).padding(.top, 14)
        }
    }
}

@MainActor @Observable
private final class MemberStore {
    let name: String
    private(set) var member: Member?
    private(set) var error: String?
    private(set) var needsSignIn = false
    private(set) var replies: [MemberReply] = [] {
        didSet { for reply in replies { TopicHeading.remember(reply.topicID, title: reply.topicTitle, node: reply.node) } }
    }
    private(set) var repliesLoaded = false
    private(set) var repliesError: String?
    private(set) var hasMoreReplies = false
    private var page = 1
    let topics = FeedStore()
    var feed: Feed { .member(name) }

    init(name: String) { self.name = name }

    func open() async {
        guard error != nil || member == nil else { return }
        if member == nil { member = await V2EXClient.shared.cachedMember(name) }
        async let list: Void = topics.open(feed)
        await loadMember()
        await list
    }

    func refresh(replies wantsReplies: Bool) async {
        async let info: Void = loadMember()
        if wantsReplies { await loadReplies() } else { await topics.refresh(feed) }
        await info
    }

    private func loadMember() async {
        error = nil
        do {
            member = try await V2EXClient.shared.member(name)
        } catch is CancellationError {
        } catch {
            needsSignIn = error as? V2EXError == .loginRequired
            self.error = error.localizedDescription
        }
    }

    func loadReplies() async {
        repliesError = nil
        do {
            let result = try await V2EXClient.shared.memberReplies(name)
            replies = result.replies
            page = 1
            hasMoreReplies = result.pageCount > 1
            repliesLoaded = true
        } catch is CancellationError {
        } catch { repliesError = error.localizedDescription }
    }

    func loadMoreReplies() async {
        let next = page + 1
        guard hasMoreReplies, let result = try? await V2EXClient.shared.memberReplies(name, page: next), page + 1 == next else { return }
        // A new reply pushes the last one of this page onto the next.
        replies += result.replies.filter { !replies.contains($0) }
        page = next
        hasMoreReplies = next < result.pageCount
    }
}

struct MemberView: View {
    private enum Tab { case topics, replies }

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var store: MemberStore
    @State private var tab = Tab.topics
    @State private var showsActions = false
    private let account = AccountModel.shared

    init(name: String) { _store = State(initialValue: MemberStore(name: name)) }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if store.member == nil, let error = store.error {
                    StatusView(title: error, signIn: store.needsSignIn) { Task { await store.open() } }
                } else {
                    header.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 22)
                    if account.isBlocked(store.name) {
                        blockedNote
                    } else {
                        Pills(options: [(tr("Topics"), Tab.topics), (tr("Replies"), .replies)], selection: $tab)
                            .padding(.horizontal, 20).padding(.bottom, 8)
                        if tab == .topics { topics } else { replies }
                    }
                }
            }
            .padding(.bottom, 24).readableWidth()
        }
        .background(Color.canvas)
        .refreshable { await Task { await store.refresh(replies: tab == .replies) }.value }
        .task { await store.open() }
        .onChange(of: account.account?.username) { Task { await store.refresh(replies: tab == .replies) } }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showsActions = true } label: { Image(systemName: "ellipsis").foregroundStyle(Color.ink) }
                    .accessibilityLabel(tr("More"))
                    .widePopover(isPresented: $showsActions) { MemberActions(name: store.name) }
            }
        }
        .narrowSheet(isPresented: $showsActions) {
            MemberActions(name: store.name).sheetStyle().sheetHeight(ActionList.height(account.isMe(store.name) ? 2 : 3))
        }
    }

    // MARK: Header

    private var header: some View {
        let member = store.member
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                Avatar(url: member?.avatar ?? MemberLink.avatars[store.name], size: 72)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(member?.name ?? store.name).font(.app(22, .semibold)).foregroundStyle(Color.ink)
                            .lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                        if member?.isModerator == true { badge(tr("Moderator")) }
                        if member?.isPro == true { badge("PRO") }
                    }
                    // Holds its line while loading, so nothing below moves.
                    Text(facts.isEmpty ? " " : facts).font(.app(13)).foregroundStyle(Color.soft)
                }
                Spacer(minLength: 0)
            }
            if let member {
                if !member.tagline.isEmpty { Text(member.tagline).font(.app(16)).foregroundStyle(Color.ink) }
                if !member.work.isEmpty {
                    HStack(spacing: 7) { Image(systemName: "building.2").font(.system(size: 13)); Text(member.work) }
                        .font(.app(14)).foregroundStyle(Color.soft)
                }
                if !member.bio.isEmpty { RichContent(blocks: member.bio, size: 16) }
                if !member.links.isEmpty { links(member.links) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var facts: String {
        [store.member?.number.map { tr("Member #\(String($0))") },
         store.member?.joined.map { tr("joined \($0.formatted(.iso8601.year().month().day()))") }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func badge(_ text: String) -> some View {
        Text(text).font(.app(12, .medium)).foregroundStyle(Color.brand).fixedSize()
    }

    private func links(_ links: [Member.Link]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(links, id: \.url) { link in
                    Button { openURL(link.url) } label: {
                        HStack(spacing: 5) {
                            if !link.title.isEmpty { Text(link.title).foregroundStyle(Color.soft) }
                            Text(link.text).foregroundStyle(Color.ink)
                        }
                        .font(.app(13)).lineLimit(1).padding(.horizontal, 13).frame(minHeight: 34).background(Color.subtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden).padding(.horizontal, -20)
    }

    private var blockedNote: some View {
        VStack(spacing: 14) {
            Text(tr("You blocked this user")).font(.app(16)).foregroundStyle(Color.soft)
            Button(tr("Unblock")) { Haptics.selection(); account.unblock(store.name) }
                .font(.app(15, .medium)).foregroundStyle(Color.ink).padding(.horizontal, 18).padding(.vertical, 9)
                .background(Color.subtle, in: Capsule()).buttonStyle(.plain)
        }
        .padding(.vertical, 70)
    }

    // MARK: Lists

    @ViewBuilder
    private var topics: some View {
        ForEach(store.topics.topics) { topic in
            RouteLink(route: .topic(topic.id)) {
                TopicRow(topic: topic, showsNode: true, isRead: app.isRead(topic.id), showsAuthor: false, stamp: store.topics.stamp).equatable()
            }
            .buttonStyle(RowButtonStyle())
            line
        }
        if store.topics.topics.isEmpty {
            if let error = store.topics.error {
                // Hidden topics are a choice, not a failure.
                if store.topics.isHidden { StatusView(title: error) }
                else { StatusView(title: error, signIn: store.topics.needsSignIn) { Task { await store.topics.refresh(store.feed) } } }
            } else if store.topics.loaded { StatusView(title: tr("No topics here yet")) }
            else { ProgressView().padding(.vertical, 90) }
        } else if store.topics.hasMore {
            ProgressView().padding(.vertical, 24).task(id: store.topics.topics.count) { await store.topics.loadMore(store.feed) }
        }
    }

    @ViewBuilder
    private var replies: some View {
        ForEach(Array(store.replies.enumerated()), id: \.offset) { _, reply in
            RouteLink(route: .topic(reply.topicID)) { MemberReplyRow(reply: reply) }.buttonStyle(RowButtonStyle())
            line
        }
        if store.replies.isEmpty {
            if let error = store.repliesError { StatusView(title: error) { Task { await store.loadReplies() } } }
            else if store.repliesLoaded { StatusView(title: tr("No replies yet")) }
            else { ProgressView().padding(.vertical, 90).task { await store.loadReplies() } }
        } else if store.hasMoreReplies {
            ProgressView().padding(.vertical, 24).task(id: store.replies.count) { await store.loadMoreReplies() }
        }
    }

    private var line: some View { Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.horizontal, 20) }
}

private struct MemberReplyRow: View {
    let reply: MemberReply

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(reply.content.plainText(image: tr("[image]"))).font(.app(16)).lineSpacing(3)
                .foregroundStyle(Color.ink).multilineTextAlignment(.leading).lineLimit(6)
            Text(reply.topicTitle).font(.app(13)).foregroundStyle(Color.soft).multilineTextAlignment(.leading).lineLimit(1)
            Text([reply.node?.title, reply.age.map { Date(timeIntervalSinceNow: -Double($0)).ago } ?? reply.ago].compactMap { $0 }.joined(separator: " · "))
                .font(.app(12)).foregroundStyle(Color.soft).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 14).contentShape(Rectangle())
    }
}

private struct MemberActions: View {
    let name: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private let account = AccountModel.shared
    private var url: URL { URL(string: "https://www.v2ex.com/member/\(name)")! }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: name)
            ActionList(items: [
                ActionItem(icon: "link", title: tr("Copy link")) { UIPasteboard.general.url = url; Haptics.light(); dismiss() },
                ActionItem(icon: "safari", title: tr("Open in browser")) { UIApplication.shared.open(url); dismiss() }
            ] + (account.isMe(name) ? [] : [
                account.isBlocked(name)
                    ? ActionItem(icon: "nosign", title: tr("Unblock")) { account.unblock(name); dismiss() }
                    : ActionItem(icon: "nosign", title: tr("Block \(name)")) { account.block(name); dismiss() }
            ]))
            Spacer(minLength: 0)
        }
    }
}
