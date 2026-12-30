import SwiftUI
import X2VEKit

enum Route: Hashable {
    case topic(Int)
    case node(NodeRef)
    case favorites
    case notifications
    case member(String)
    /// Topics containing these words.
    case search(String)

    var isList: Bool {
        switch self {
        case .node, .favorites, .notifications, .search: true
        case .topic, .member: false
        }
    }
}

enum Appearance: String, CaseIterable {
    case system, light, dark
    var title: String {
        switch self {
        case .system: tr("System")
        case .light: tr("Light")
        case .dark: tr("Dark")
        }
    }
    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

@MainActor @Observable
final class Settings {
    static let shared = Settings()
    static var textScales: [(title: String, value: Double)] { [(tr("Small"), 0.92), (tr("Default"), 1), (tr("Large"), 1.1), (tr("X-Large"), 1.22)] }
    private let defaults = UserDefaults.standard

    var appearance: Appearance { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    var textScale: Double { didSet { defaults.set(textScale, forKey: "textScale") } }
    var replyStyle: ReplyStyle { didSet { defaults.set(replyStyle.rawValue, forKey: "replyStyle") } }
    var haptics: Bool { didSet { defaults.set(haptics, forKey: "haptics") } }

    private init() {
        appearance = defaults.string(forKey: "appearance").flatMap(Appearance.init) ?? .system
        textScale = defaults.object(forKey: "textScale") as? Double ?? 1
        let saved = defaults.string(forKey: "replyStyle").flatMap(ReplyStyle.init)
        // The default used to be the tree. Whoever has opened a topic before has data here and keeps it.
        let data = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        let style = saved ?? (data.isEmpty ? .nested : .tree)
        replyStyle = style
        haptics = defaults.object(forKey: "haptics") as? Bool ?? true
        if saved == nil { defaults.set(style.rawValue, forKey: "replyStyle") }
    }
}

@MainActor @Observable
final class AppModel {
    var feed: Feed { didSet { save(feed, "feed") } }
    var pinned: [NodeRef] { didSet { save(pinned, "pinned") } }
    var path: [Route] = []
    /// What the list column shows instead of the feed. Only used in wide windows.
    var list: Route?
    /// Counts choices in the sidebar, including choosing the same feed again.
    private(set) var selections = 0
    /// Counts requests to load again from the menu or keyboard.
    var refreshes = 0
    var drawerOpen = false
    var showsNodes = false
    var showsSettings = false
    /// Set through `askToSignIn`.
    var showsSignIn = false
    /// Identifies the view that presents the sheet to sign in.
    private(set) var signInHost = 0
    var showsAccount = false
    var composing: ComposeRequest?
    /// Names of the pinned nodes that are favorites on the site, as of the last visit.
    private(set) var siteNodes: Set<String> { didSet { save(siteNodes, "siteNodes") } }
    /// Why the site did not take the last change to the favorite nodes.
    var nodeProblem: String?
    @ObservationIgnored private var nodesRead = Date.distantPast
    @ObservationIgnored private var nodeChanges = 0
    @ObservationIgnored private var nodeTask: Task<Void, Never>?
    @ObservationIgnored let drafts = ReplyDrafts()
    @ObservationIgnored private var read: [Int]  // In the order they were read
    private var readIDs: Set<Int>

    init() {
        feed = Self.load("feed") ?? .tab(.hot)
        pinned = Self.load("pinned") ?? []
        siteNodes = Self.load("siteNodes") ?? []
        let read: [Int] = Self.load("read") ?? []
        self.read = read
        readIDs = Set(read)
    }

    func select(_ feed: Feed) {
        Haptics.selection()
        if !Layout.shared.isWide { path = [] }  // Beside a list, the open page can stay
        list = nil
        self.feed = feed
        drawerOpen = false
        selections += 1
    }

    /// Opens a page from outside the current one, such as a sheet.
    func show(_ route: Route) {
        drawerOpen = false
        if Layout.shared.isWide, route.isList { list = route; selections += 1 } else { path = [route] }
    }

    /// Opens the sheet to sign in.
    func askToSignIn() {
        OpenPopover.afterClosing { [self] in
            // If the system dropped it earlier, SwiftUI still takes it for open and only presents it again from a new view.
            if showsSignIn, !OpenPopover.isAnythingPresented { signInHost += 1 }
            showsSignIn = true
        }
    }

    /// Starts a new topic, in the node on screen if there is one.
    func compose() {
        guard AccountModel.shared.account != nil else { askToSignIn(); return }
        var node: NodeRef?
        if case .node(let shown) = path.last ?? list { node = shown } else if case .node(let shown) = list { node = shown }
        else if list == nil, case .node(let shown) = feed { node = shown }
        composing = ComposeRequest(node: node)
    }

    var listTitle: String {
        switch list {
        case .node(let node): node.title
        case .favorites: tr("Favorites")
        case .notifications: tr("Notifications")
        case .search(let query): query
        default: feed.title
        }
    }

    /// Moves lists between the stack and their own column, so resizing the window keeps the user's place.
    func layoutChanged(isWide: Bool) {
        if isWide, let first = path.first, first.isList { list = first; path.removeFirst() }
        else if !isWide, let list { path.insert(list, at: 0); self.list = nil }
    }

    func isPinned(_ node: NodeRef) -> Bool { pinned.contains { $0.name == node.name } }

    func togglePin(_ node: NodeRef) {
        Haptics.selection()
        let add = !isPinned(node)
        pin(node, add)
        guard AccountModel.shared.account != nil, add || siteNodes.contains(node.name) else { return }
        nodeChanges += 1
        // One after the other, so that the last tap decides.
        nodeTask = Task { [previous = nodeTask] in
            await previous?.value
            do {
                let isFavorite = try await V2EXClient.shared.setFavorite(add, node: node)
                if isFavorite { siteNodes.insert(node.name) } else { siteNodes.remove(node.name) }
                if isFavorite != add { throw V2EXError.uncertain }
            } catch V2EXError.loginRequired {  // Signed out meanwhile, so this is only about the device
            } catch {
                if isPinned(node) == add { pin(node, !add) }
                nodeProblem = error.localizedDescription
            }
        }
    }

    private func pin(_ node: NodeRef, _ add: Bool) {
        pinned.removeAll { $0.name == node.name }
        if add { pinned.append(node) }
    }

    /// Takes over the favorite nodes from the site. Nodes pinned only on this device stay and are never sent there by themselves.
    func syncNodes(force: Bool = false) async {
        await nodeTask?.value
        guard let user = AccountModel.shared.account?.username, force || nodesRead.timeIntervalSinceNow < -600 else { return }
        let changes = nodeChanges
        guard let nodes = try? await V2EXClient.shared.favoriteNodes(), changes == nodeChanges, AccountModel.shared.isMe(user) else { return }
        nodesRead = .now
        let merged = NodeRef.merge(pinned, known: siteNodes, site: nodes)
        if merged != pinned { pinned = merged }
        siteNodes = Set(nodes.map(\.name))
    }

    func isRead(_ id: Int) -> Bool { readIDs.contains(id) }

    func markRead(_ id: Int) {
        guard !readIDs.contains(id) else { return }
        read.append(id)
        if read.count > 1000 { read.removeFirst(read.count - 1000) }
        readIDs = Set(read)
        let read = read
        Self.disk.async { UserDefaults.standard.set(try? JSONEncoder().encode(read), forKey: "read") }
    }

    private static let disk = DispatchQueue(label: "settings", qos: .utility)
    private func save(_ value: some Encodable, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
