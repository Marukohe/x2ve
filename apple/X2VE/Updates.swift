#if targetEnvironment(macCatalyst)
import SwiftUI
import X2VEKit

/// Looks for new versions on GitHub, once a day by itself. Updater.xpc installs them.
@MainActor @Observable
final class Updates {
    static let shared = Updates()

    struct Release: Equatable { let version: String, notes: [String], image: URL }
    enum State: Equatable { case idle, checking, latest, available(Release), installing(Release), failed(String) }

    static let page = URL(string: "https://github.com/Marukohe/x2ve/releases/latest")!
    let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    private(set) var state = State.idle
    var isShown = false
    @ObservationIgnored private let defaults = UserDefaults.standard

    private var address: URL {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["X2VE_UPDATES"].flatMap(URL.init) { return test }
        #endif
        return Self.page
    }

    /// Nil if this is the newest version. Reads the public page, which redirects to …/releases/tag/v1.2.3: GitHub's API
    /// allows 60 requests an hour for each address, and people behind a shared proxy find that used up.
    private func find() async throws -> Release? {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
        guard (response as? HTTPURLResponse)?.statusCode == 200, let landed = response.url, let tag = landed.pathComponents.last, tag.hasPrefix("v"),
              let next = AppVersion(String(tag.dropFirst())), let installed = AppVersion(current) else { throw URLError(.cannotParseResponse) }
        guard installed < next else { return nil }
        let version = String(tag.dropFirst())
        let image = landed.deletingLastPathComponent().deletingLastPathComponent().appending(path: "download/\(tag)/x2ve-\(version).dmg")
        let notes = await Task.detached { (try? PageParser.releaseNotes(String(decoding: data, as: UTF8.self))) ?? [] }.value
        return Release(version: version, notes: notes, image: image)
    }

    func check() async {
        if case .installing = state { return }
        if state == .checking { return }
        state = .checking
        do {
            state = try await find().map(State.available) ?? .latest
            defaults.set(Date.now, forKey: "updateChecked")
        } catch { state = .failed(tr("Could not check for updates")) }
    }

    /// Asks once about each version; after that it waits in the settings.
    func checkDaily() async {
        while !Task.isCancelled {
            if Date.now.timeIntervalSince(defaults.object(forKey: "updateChecked") as? Date ?? .distantPast) > 86_400, !isShown,
               let release = try? await find(), !isShown {
                state = .available(release)
                if defaults.string(forKey: "updateOffered") != release.version { isShown = true }
                defaults.set(release.version, forKey: "updateOffered")
                defaults.set(Date.now, forKey: "updateChecked")
            }
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    func install(_ release: Release) async {
        state = .installing(release)
        guard let connection = Self.connect() else { state = .failed(tr("The update could not be installed")); return }
        connection.remoteObjectInterface = NSXPCInterface(with: UpdaterProtocol.self)
        connection.resume()
        let failure: String? = await withCheckedContinuation { continuation in
            let service = connection.remoteObjectProxyWithErrorHandler { _ in continuation.resume(returning: UpdaterFailure.install.rawValue) }
            guard let service = service as? UpdaterProtocol else { return continuation.resume(returning: UpdaterFailure.install.rawValue) }
            service.install(from: release.image, version: release.version) { continuation.resume(returning: $0) }
        }
        connection.invalidate()
        guard let failure else { exit(0) }  // The new version is open
        let reason = switch UpdaterFailure(rawValue: failure) {
        case .place: tr("x2ve cannot be updated where it is. Move it to the Applications folder and open it from there.")
        case .download: tr("The update could not be downloaded")
        case .untrusted: tr("The download is not from the developer of this app, so it was not installed")
        case .install, nil: tr("The update could not be installed")
        }
        state = .failed(reason)
    }

    /// NSXPCConnection(serviceName:), which every Mac has but the Mac Catalyst headers leave out.
    private static func connect() -> NSXPCConnection? {
        let make = NSSelectorFromString("initWithServiceName:")
        guard NSXPCConnection.instancesRespond(to: make),
              let app = Bundle.main.bundleIdentifier,
              let empty = (NSXPCConnection.self as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else { return nil }
        return empty.perform(make, with: "\(app).updater" as NSString)?.takeUnretainedValue() as? NSXPCConnection
    }
}

struct UpdateSheet: View {
    private let updates = Updates.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: tr("Software update"))
            VStack(alignment: .leading, spacing: 14) {
                switch updates.state {
                case .idle, .checking: waiting(tr("Checking for updates…"))
                case .latest: message(tr("x2ve is up to date"), tr("Version \(updates.current)"))
                case .available(let release):
                    message(tr("x2ve \(release.version) is available"), tr("You have \(updates.current)"))
                    if release.notes.isEmpty { Spacer(minLength: 0) } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(release.notes, id: \.self) { note in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) { Text("·"); Text(note) }
                                }
                            }
                            .font(.app(15)).foregroundStyle(Color.ink).lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        }
                        .cardSurface()
                    }
                    buttons(tr("Update and reopen")) { Task { await updates.install(release) } }
                case .installing(let release): waiting(tr("Installing x2ve \(release.version). It reopens by itself."))
                case .failed(let reason):
                    message(tr("That did not work"), reason)
                    Spacer(minLength: 0)
                    buttons(tr("Open download page")) { openURL(Updates.page); dismiss() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 20)
        }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.app(18, .semibold)).foregroundStyle(Color.ink)
            Text(detail).font(.app(14)).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func waiting(_ text: String) -> some View {
        VStack(spacing: 14) { ProgressView(); Text(text).font(.app(14)).foregroundStyle(Color.soft) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func buttons(_ title: String, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Spacer()
            Button(tr("Later")) { dismiss() }.buttonStyle(.plain).foregroundStyle(Color.soft).padding(.horizontal, 14).frame(height: 34)
            Button(action: action) {
                Text(title).foregroundStyle(.white).padding(.horizontal, 18).frame(height: 34).background(Color.brand, in: Capsule())
            }
            .buttonStyle(.plain).keyboardShortcut(.defaultAction)
        }
        .font(.app(15, .medium))
    }
}
#endif
