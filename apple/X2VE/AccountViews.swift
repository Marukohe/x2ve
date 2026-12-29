import SwiftUI
import X2VEKit

struct AccountSheet: View {
    let open: (Route) -> Void
    @Environment(\.dismiss) private var dismiss
    private let model = AccountModel.shared
    @State private var daily: DailyReward?
    /// Coins collected just now.
    @State private var gained = 0
    @State private var isClaiming = false
    @State private var showsCheck = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: tr("Account"))
            if let account = model.account {
                Button { MemberLink.avatars[account.username] = account.avatar; go(.member(account.username)) } label: {
                    VStack(spacing: 10) {
                        Avatar(url: account.avatar, size: 64)
                        HStack(spacing: 5) {
                            Text(account.username).font(.app(18, .semibold)).foregroundStyle(Color.ink)
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.soft)
                        }
                        // Holds its line while loading, so nothing below moves.
                        Text(daily?.balance?.text ?? " ").font(.app(13)).monospacedDigit().foregroundStyle(Color.soft)
                    }
                    .padding(.vertical, 14).padding(.horizontal, 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(tr("\(account.username)'s page"))
                ActionList(items: [
                    ActionItem(icon: "gift", title: tr("Daily reward"), detail: dailyDetail, action: claim),
                    ActionItem(icon: "bell", title: tr("Notifications"), detail: model.unread > 0 ? "\(model.unread)" : nil) { go(.notifications) },
                    ActionItem(icon: "bookmark", title: tr("Favorites")) { go(.favorites) },
                    ActionItem(icon: "rectangle.portrait.and.arrow.right", title: tr("Sign out")) {
                        dismiss()
                        Task { await model.signOut() }
                    }
                ])
            }
            Spacer(minLength: 0)
        }
        .task { daily = try? await V2EXClient.shared.daily() }
        .sheet(isPresented: $showsCheck) {
            DailyCheckSheet { result in
                switch result {
                case .collected(let reward, let coins): daily = reward; gained = coins; Haptics.light()
                case .failed(let message): problem = message
                }
            }
        }
        .alert(tr("That did not work"), isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
            Button(tr("OK")) {}
        } message: { Text(problem ?? "") }
    }

    private func go(_ route: Route) { dismiss(); open(route) }

    private var dailyDetail: String? {
        if isClaiming { return "…" }
        if gained > 0 { return tr("+\(gained) bronze") }
        guard let daily else { return nil }
        if !daily.isClaimed { return tr("Collect") }
        return daily.days.map { tr("\($0) days in a row") } ?? tr("Collected")
    }

    private func claim() {
        guard !isClaiming, daily?.isClaimed != true else { return }
        isClaiming = true
        Task {
            defer { isClaiming = false }
            do {
                let before = daily?.balance?.total
                let after = try await V2EXClient.shared.claimDaily()
                if let before, let total = after.balance?.total { gained = max(0, total - before) }
                daily = after
                Haptics.light()
            } catch V2EXError.challenged { showsCheck = true
            } catch { problem = error.localizedDescription }
        }
    }
}

private extension Balance {
    @MainActor var text: String {
        [gold > 0 ? tr("\(gold) gold") : nil, silver > 0 ? tr("\(silver) silver") : nil, tr("\(bronze) bronze")].compactMap { $0 }.joined(separator: " · ")
    }
}

struct ActionItem: Identifiable {
    let icon: String
    let title: String
    var detail: String?
    let action: () -> Void
    var id: String { title }
}

/// Tappable rows: a card in bottom sheets, and all there is in popovers.
struct ActionList: View {
    let items: [ActionItem]
    static func height(_ count: Int) -> CGFloat { CGFloat(count) * 53 + 110 }
    @Environment(\.isPopover) private var isPopover

    var body: some View {
        if isPopover { rows.padding(.vertical, 6) } else { rows.cardSurface().padding(.horizontal, 18) }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id {
                    Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 52)
                }
                Button(action: item.action) {
                    HStack(spacing: 14) {
                        Image(systemName: item.icon).font(.system(size: Platform.size(17, mac: 14))).frame(width: 22)
                        Text(item.title).font(.app(16))
                        Spacer()
                        if let detail = item.detail { Text(detail).font(.app(15)).monospacedDigit().foregroundStyle(Color.brand) }
                    }
                    .foregroundStyle(Color.ink).padding(.horizontal, 16).frame(minHeight: isPopover ? Platform.size(46, mac: 34) : 52).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

@MainActor @Observable
private final class NotificationStore {
    private(set) var items: [AccountNotification] = [] {
        didSet { for item in items { if let id = item.topicID { TopicHeading.remember(id, title: item.topicTitle) } } }
    }
    private(set) var loaded = false
    private(set) var error: String?
    private(set) var needsSignIn = false
    private(set) var hasMore = false
    private var page = 1

    func refresh() async {
        error = nil
        do {
            let result = try await V2EXClient.shared.notifications()
            items = result.items
            page = 1
            hasMore = result.pageCount > 1
            loaded = true
            needsSignIn = false
            AccountModel.shared.unread = 0  // Opening the page marks everything as read on the site
            ImageLoader.shared.prefetch(items.map(\.avatar))
        } catch is CancellationError {
        } catch {
            needsSignIn = error as? V2EXError == .loginRequired
            self.error = error.localizedDescription
        }
    }

    func loadMore() async {
        let next = page + 1
        guard hasMore, let result = try? await V2EXClient.shared.notifications(page: next), page + 1 == next else { return }
        let known = Set(items.map(\.id))
        items += result.items.filter { !known.contains($0.id) }
        page = next
        hasMore = next < result.pageCount
    }
}

struct NotificationsView: View {
    @State private var store = NotificationStore()
    private let account = AccountModel.shared

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if store.items.isEmpty {
                    if let error = store.error { StatusView(title: error, signIn: store.needsSignIn) { Task { await store.refresh() } } }
                    else if store.loaded { StatusView(title: tr("No notifications yet")) }
                    else { ProgressView().padding(.vertical, 160) }
                }
                ForEach(store.items.filter { !account.isBlocked($0.author) }) { item in
                    if let topic = item.topicID {
                        RouteLink(route: .topic(topic)) { row(item) }.buttonStyle(RowButtonStyle())
                            .memberTarget(item.author, avatar: item.avatar)
                    } else { row(item) }
                    Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 68).padding(.trailing, 20)
                }
                if store.hasMore {
                    ProgressView().padding(.vertical, 24).task(id: store.items.count) { await store.loadMore() }
                }
            }
            .padding(.bottom, 24).readableWidth()
        }
        .background(Color.canvas)
        .refreshable { await Task { await store.refresh() }.value }
        .task(id: account.account?.username) { await store.refresh() }
        .navigationTitle(tr("Notifications")).navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ item: AccountNotification) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(url: item.avatar, size: 36)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Text(item.author).font(.app(14, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                    Text(label(item.kind)).font(.app(13)).foregroundStyle(Color.soft).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(item.date?.ago ?? item.ago).font(.app(12)).foregroundStyle(Color.soft).fixedSize()
                }
                if !item.content.isEmpty {
                    Text(item.content.plainText(image: tr("[image]"))).font(.app(16)).lineSpacing(3)
                        .foregroundStyle(Color.ink).multilineTextAlignment(.leading).lineLimit(4)
                }
                Text(item.topicTitle).font(.app(13)).foregroundStyle(Color.soft).multilineTextAlignment(.leading).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.vertical, 14).contentShape(Rectangle())
    }

    private func label(_ kind: AccountNotification.Kind) -> String {
        switch kind {
        case .reply: tr("replied to you")
        case .mention: tr("mentioned you")
        case .thank: tr("thanked you")
        case .favorite: tr("saved your topic")
        case .other: ""
        }
    }
}
