#if targetEnvironment(macCatalyst) || os(macOS)
import Foundation

/// How the Mac app talks to Updater.xpc inside it. Compiled into both.
@objc(X2VEUpdaterProtocol)
protocol UpdaterProtocol {
    /// Replaces the app around the service with `version` from a disk image and opens it. Replies with a `UpdaterFailure`, or nil when it is open.
    func install(from image: URL, version: String, reply: @escaping @Sendable (String?) -> Void)
}

enum UpdaterFailure: String {
    /// The app cannot be replaced where it is, for example on a disk image.
    case place
    case download
    /// Not signed by whoever signed this app, or not the promised version.
    case untrusted
    case install
}

struct AppVersion: Comparable {
    private let parts: [Int]
    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        self.parts = parts.compactMap { $0 }
    }
    static func < (a: AppVersion, b: AppVersion) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}
#endif
