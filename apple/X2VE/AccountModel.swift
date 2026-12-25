import SwiftUI
import X2VEKit

/// The signed-in user, and the people whose posts are hidden on this device.
@MainActor @Observable
final class AccountModel {
    static let shared = AccountModel()
    private let defaults = UserDefaults.standard

    private(set) var account: Account? { didSet { defaults.set(try? JSONEncoder().encode(account), forKey: "account") } }
    var unread = 0
    /// Usernames in lowercase.
    private(set) var blocked: [String] { didSet { defaults.set(blocked, forKey: "blocked") } }
    /// When the session last changed; page results requested before that say nothing about it.
    @ObservationIgnored private var changed = Date.distantPast

    private init() {
        account = defaults.data(forKey: "account").flatMap { try? JSONDecoder().decode(Account.self, from: $0) }
        blocked = defaults.stringArray(forKey: "blocked") ?? []
        NotificationCenter.default.addObserver(forName: PageStatus.notification, object: nil, queue: .main) { [weak self] note in
            guard let status = note.object as? PageStatus else { return }
            MainActor.assumeIsolated { self?.apply(status) }
        }
    }

    private func apply(_ status: PageStatus) {
        guard account != nil, status.requested > changed else { return }
        if !status.signedIn { account = nil; unread = 0 }  // The session expired
        else if let count = status.unread { unread = count }
    }

    /// Call after the site's cookies are in place. Returns false if no host accepts them.
    func finishSignIn(near landing: URL?) async throws -> Bool {
        guard let found = try await V2EXClient.shared.findAccount(near: landing) else { return false }
        V2EXClient.shared.clearCache()
        changed = .now
        account = found
        return true
    }

    func signOut() async {
        changed = .now
        account = nil
        unread = 0
        await V2EXClient.shared.signOut()
        changed = .now
    }

    func isMe(_ name: String) -> Bool { account?.username.lowercased() == name.lowercased() }
    func isBlocked(_ name: String) -> Bool { blocked.contains(name.lowercased()) }
    func block(_ name: String) { if !isBlocked(name) { blocked.append(name.lowercased()) } }
    func unblock(_ name: String) { blocked.removeAll { $0 == name.lowercased() } }
}
