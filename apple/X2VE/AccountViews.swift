import SwiftUI
import X2VEKit

struct AccountSheet: View {
    let open: (Route) -> Void
    @Environment(\.dismiss) private var dismiss
    private let model = AccountModel.shared

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: tr("Account"))
            if let account = model.account {
                VStack(spacing: 10) {
                    Avatar(url: account.avatar, size: 64)
                    Text(account.username).font(.app(18, .semibold)).foregroundStyle(Color.ink)
                }
                .padding(.vertical, 14)
                ActionList(items: [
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
    }

    private func go(_ route: Route) { dismiss(); open(route) }
}

struct ActionItem: Identifiable {
    let icon: String
    let title: String
    var detail: String?
    let action: () -> Void
    var id: String { title }
}

/// The card of tappable rows used in bottom sheets.
struct ActionList: View {
    let items: [ActionItem]
    static func height(_ count: Int) -> CGFloat { CGFloat(count) * 53 + 110 }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id {
                    Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 52)
                }
                Button(action: item.action) {
                    HStack(spacing: 14) {
                        Image(systemName: item.icon).font(.system(size: 17)).frame(width: 22)
                        Text(item.title).font(.app(16))
                        Spacer()
                        if let detail = item.detail { Text(detail).font(.app(15)).monospacedDigit().foregroundStyle(Color.brand) }
                    }
                    .foregroundStyle(Color.ink).padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .cardSurface().padding(.horizontal, 18)
    }
}

@MainActor @Observable
private final class NotificationStore {
    private(set) var items: [AccountNotification] = []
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
                        NavigationLink(value: Route.topic(topic)) { row(item) }.buttonStyle(RowButtonStyle())
                    } else { row(item) }
                    Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 68).padding(.trailing, 20)
                }
                if store.hasMore {
                    ProgressView().padding(.vertical, 24).task(id: store.items.count) { await store.loadMore() }
                }
            }
            .padding(.bottom, 24)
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

/// Where a reply is going: the topic, or one of its replies.
struct ReplyDraft: Identifiable {
    let topic: Int
    var parent: Reply?
    var id: String { "\(topic)-\(parent?.id ?? 0)" }
}

/// Sits on the keyboard and grows with the text, so the topic stays readable while writing.
struct ReplyBar: View {
    let draft: ReplyDraft
    let close: () -> Void
    let sent: () -> Void
    @Environment(AppModel.self) private var app
    @State private var text = ""
    @State private var sending = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // While typing to the topic itself there is nothing to explain, and hiding the keyboard closes an empty bar.
            if draft.parent != nil || !focused {
                HStack(spacing: 4) {
                    Text(target).font(.app(13)).foregroundStyle(Color.soft).lineLimit(1)
                    Spacer(minLength: 0)
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.soft)
                            .frame(width: 44, height: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(sending).accessibilityLabel(tr("Close"))
                }
                .padding(.leading, 18)
            }
            if let error { Text(error).font(.app(13)).foregroundStyle(.red).padding(.horizontal, 18).padding(.top, draft.parent == nil ? 10 : 0) }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(tr("Write a reply"), text: $text, axis: .vertical).font(.app(17)).lineSpacing(3).lineLimit(1...6)
                    .foregroundStyle(Color.ink).focused($focused).disabled(sending)
                    .autocorrectionDisabled(Self.isTesting)
                    .padding(.vertical, 11).frame(minHeight: 48)
                    .accessibilityIdentifier("reply-text")
                Button { Task { await send() } } label: {
                    Group {
                        if sending { ProgressView() } else { Image(systemName: "arrow.up").font(.system(size: 16, weight: .semibold)) }
                    }
                    .foregroundStyle(isEmpty ? Color.soft : .white).frame(width: 36, height: 36)
                    .background(isEmpty || sending ? Color.selected : Color(red: 0.18, green: 0.44, blue: 0.85), in: Circle())
                    .frame(width: 44, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(isEmpty || sending)
                .accessibilityLabel(tr("Send")).accessibilityIdentifier("send-reply")
            }
            .padding(.leading, 18).padding(.trailing, 4)
        }
        .background(Color.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.hairline, lineWidth: 0.75))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .task {
            text = app.drafts[draft.id] ?? ""
            focused = true
            // A sheet that is still closing takes the keyboard away again.
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(200))
                if !focused { focused = true }
            }
        }
        .onChange(of: text) { app.drafts[draft.id] = text }
        .onChange(of: focused) { _, now in
            guard !now, !sending, isEmpty else { return }
            Task {
                try? await Task.sleep(for: .seconds(1))
                if !focused, isEmpty { close() }
            }
        }
    }

    private var target: String {
        guard let parent = draft.parent else { return tr("Reply") }
        return tr("#\(parent.floor) \(parent.author): \(parent.content.plainText(image: tr("[image]")).replacingOccurrences(of: "\n", with: " "))")
    }

    /// Typing with autocorrection on deadlocks the iOS 27 simulator.
    private static var isTesting: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["X2VE_HOST"] != nil
        #else
        false
        #endif
    }

    private func send() async {
        sending = true
        error = nil
        do {
            try await V2EXClient.shared.reply(text.trimmingCharacters(in: .whitespacesAndNewlines), topic: draft.topic, to: draft.parent)
            app.drafts[draft.id] = nil
            Haptics.light()
            close()
            sent()
        } catch {
            self.error = error.localizedDescription
            sending = false
            focused = true
        }
    }
}
