import SwiftUI
import X2VEKit

enum Route: Hashable {
    case topic(Int)
    case node(NodeRef)
    case favorites
    case notifications
    case member(String)

    var isList: Bool {
        switch self {
        case .node, .favorites, .notifications: true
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
    var haptics: Bool { didSet { defaults.set(haptics, forKey: "haptics") } }

    private init() {
        appearance = defaults.string(forKey: "appearance").flatMap(Appearance.init) ?? .system
        textScale = defaults.object(forKey: "textScale") as? Double ?? 1
        haptics = defaults.object(forKey: "haptics") as? Bool ?? true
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
    var showsSignIn = false
    var showsAccount = false
    @ObservationIgnored let drafts = ReplyDrafts()
    @ObservationIgnored private var read: [Int]  // In the order they were read
    private var readIDs: Set<Int>

    init() {
        feed = Self.load("feed") ?? .tab(.hot)
        pinned = Self.load("pinned") ?? []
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

    var listTitle: String {
        switch list {
        case .node(let node): node.title
        case .favorites: tr("Favorites")
        case .notifications: tr("Notifications")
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
        if isPinned(node) { pinned.removeAll { $0.name == node.name } } else { pinned.append(node) }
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
