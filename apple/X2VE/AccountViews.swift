import SwiftUI
import WebKit
import X2VEKit

/// Signs in on the site's own page. The app never reads what is typed there; it only takes over the cookies.
struct SignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var checking = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: tr("Sign in to V2EX"))
            Text(tr("This is V2EX's own page. x2ve does not read or save your password. Google sign-in does not work inside apps."))
                .font(.app(13)).foregroundStyle(Color.soft)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 12)
            SignInWeb { Task { await finish() } } openOutside: { openURL($0) }
                .overlay {
                    if checking || error != nil {
                        Group {
                            // The page has already moved on from the form, so only the check can be repeated.
                            if checking { ProgressView() } else { StatusView(title: error ?? "") { Task { await finish() } } }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.grouped)
                    }
                }
                .ignoresSafeArea(edges: .bottom)
        }
        .interactiveDismissDisabled(checking)
    }

    private func finish() async {
        guard !checking else { return }
        checking = true
        error = nil
        defer { checking = false }
        do {
            if try await AccountModel.shared.finishSignIn() { Haptics.light(); dismiss() }
            else { error = tr("V2EX did not accept the sign-in. Try again.") }
        } catch { self.error = error.localizedDescription }
    }
}

private struct SignInWeb: UIViewRepresentable {
    let done: () -> Void
    let openOutside: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done, openOutside: openOutside) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: URL(string: V2EXClient.origin + "/signin")!))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let done: () -> Void
        let openOutside: (URL) -> Void
        private static let steps = ["/signin", "/2fa", "/forgot", "/reset"]

        init(done: @escaping () -> Void, openOutside: @escaping (URL) -> Void) { self.done = done; self.openOutside = openOutside }

        private func isStep(_ url: URL) -> Bool { Self.steps.contains { url.path().hasPrefix($0) } }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, action.targetFrame?.isMainFrame ?? true else { return .allow }
            let host = url.host() ?? ""
            let isSite = host == "v2ex.com" || host.hasSuffix(".v2ex.com") || host == URL(string: V2EXClient.origin)?.host()
            // Only a tapped link leaves the sign-in flow; redirects after signing in must go through.
            if isSite, isStep(url) || action.navigationType != .linkActivated { return .allow }
            if action.navigationType == .linkActivated { openOutside(url) }
            return .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let url = webView.url, !isStep(url) else { return }
            Task {
                for cookie in await webView.configuration.websiteDataStore.httpCookieStore.allCookies() {
                    HTTPCookieStorage.shared.setCookie(cookie)
                }
                done()
            }
        }
    }
}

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

struct ReplyComposer: View {
    let draft: ReplyDraft
    let sent: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var sending = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: draft.parent.map { tr("Reply to \($0.author)") } ?? tr("Reply"))
                .overlay(alignment: .topTrailing) {
                    Button { Task { await send() } } label: {
                        Group { if sending { ProgressView().tint(.white) } else { Text(tr("Send")) } }
                            .font(.app(15, .semibold)).foregroundStyle(isEmpty ? Color.soft : .white)
                            .padding(.horizontal, 18).frame(minHeight: 44)
                            .background(isEmpty ? Color.selected : Color(red: 0.18, green: 0.44, blue: 0.85), in: Capsule())
                    }
                    .buttonStyle(.plain).disabled(isEmpty || sending)
                    .accessibilityIdentifier("send-reply")
                    .padding(.trailing, 18).padding(.top, 18)
                }
            VStack(alignment: .leading, spacing: 12) {
                if let parent = draft.parent {
                    Text(tr("#\(parent.floor) \(parent.author): \(parent.content.plainText(image: tr("[image]")).replacingOccurrences(of: "\n", with: " "))"))
                        .font(.app(13)).foregroundStyle(Color.soft).lineLimit(2)
                }
                if let error { Text(error).font(.app(13)).foregroundStyle(.red) }
                TextEditor(text: $text).font(.app(17)).lineSpacing(5).foregroundStyle(Color.ink)
                    .scrollContentBackground(.hidden).focused($focused).disabled(sending)
                    .autocorrectionDisabled(Self.isTesting)
                    .padding(.horizontal, 11).padding(.vertical, 8)
                    .background(Color.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityIdentifier("reply-text")
            }
            .padding(.horizontal, 18).padding(.bottom, 14)
        }
        .interactiveDismissDisabled(sending)
        .onAppear { text = app.drafts[draft.id] ?? ""; focused = true }
        .onChange(of: text) { app.drafts[draft.id] = text }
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
        defer { sending = false }
        do {
            try await V2EXClient.shared.reply(text.trimmingCharacters(in: .whitespacesAndNewlines), topic: draft.topic, to: draft.parent)
            text = ""
            app.drafts[draft.id] = nil
            Haptics.light()
            dismiss()
            sent()
        } catch { self.error = error.localizedDescription }
    }
}
