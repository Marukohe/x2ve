import SwiftUI
import X2VEKit

enum Route: Hashable {
    case topic(Int)
    case node(NodeRef)
    case favorites
    case notifications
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
    var drawerOpen = false
    var showsNodes = false
    var showsSettings = false
    var showsSignIn = false
    var showsAccount = false
    /// Unsent replies, kept until the app quits.
    @ObservationIgnored var drafts: [String: String] = [:]
    private var read: [Int] { didSet { save(read, "read") } }

    init() {
        feed = Self.load("feed") ?? .tab(.hot)
        pinned = Self.load("pinned") ?? []
        read = Self.load("read") ?? []
    }

    func select(_ feed: Feed) {
        Haptics.selection()
        path = []
        self.feed = feed
        drawerOpen = false
    }

    func isPinned(_ node: NodeRef) -> Bool { pinned.contains { $0.name == node.name } }

    func togglePin(_ node: NodeRef) {
        Haptics.selection()
        if isPinned(node) { pinned.removeAll { $0.name == node.name } } else { pinned.append(node) }
    }

    func isRead(_ id: Int) -> Bool { read.contains(id) }

    func markRead(_ id: Int) {
        guard !read.contains(id) else { return }
        read = Array((read + [id]).suffix(1000))
    }

    private func save(_ value: some Encodable, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
