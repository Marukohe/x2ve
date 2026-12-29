import AppKit
import Security

/// Installs updates for the Mac app. The app runs in the sandbox and cannot replace itself; this service runs outside it and
/// only ever puts a newer version signed by the same developer in the app's place.
final class Updater: NSObject, NSXPCListenerDelegate, UpdaterProtocol {
    private struct Failure: Error { let reason: UpdaterFailure }

    /// x2ve.app/Contents/XPCServices/Updater.xpc
    private let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: UpdaterProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func install(from image: URL, version: String, reply: @escaping @Sendable (String?) -> Void) {
        Task {
            do {
                try await install(image, version)
                reply(nil)
            } catch {
                NSLog("Update failed: %@", "\(error)")
                reply(((error as? Failure)?.reason ?? .install).rawValue)
            }
        }
    }

    private func install(_ image: URL, _ version: String) async throws {
        let files = FileManager.default
        guard app.pathExtension == "app", files.isWritableFile(atPath: app.path), files.isWritableFile(atPath: app.deletingLastPathComponent().path),
              !app.path.contains("/AppTranslocation/") else { throw Failure(reason: .place) }
        #if !DEBUG
        guard image.scheme == "https", image.host() == "github.com" else { throw Failure(reason: .untrusted) }
        #endif

        // On the same disk as the app, so that the last step only swaps names.
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: work) }
        let saved = work.appending(path: "x2ve.dmg")
        do {
            let (file, response) = try await URLSession.shared.download(from: image)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(reason: .download) }
            try files.moveItem(at: file, to: saved)
        } catch { throw Failure(reason: .download) }

        let disk = work.appending(path: "disk"), new = work.appending(path: "x2ve.app")
        try files.createDirectory(at: disk, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", disk.path, saved.path)
        defer { try? run("/usr/bin/hdiutil", "detach", "-force", disk.path) }
        try run("/usr/bin/ditto", disk.appending(path: "x2ve.app").path, new.path)

        try check(new, version)
        _ = try files.replaceItemAt(app, withItemAt: new)
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true  // The old one is still open until it hears back
        try await NSWorkspace.shared.openApplication(at: app, configuration: options)
    }

    /// Checked on the copy that will be installed, not on the disk image, so nothing can change in between.
    private func check(_ new: URL, _ version: String) throws {
        var old: SecStaticCode?, code: SecStaticCode?, requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &old) == errSecSuccess, let old,
              SecCodeCopyDesignatedRequirement(old, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code else { throw Failure(reason: .untrusted) }
        // An app someone built without a certificate only accepts itself here, so it is never replaced.
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess,
              let found = Self.version(new), found == version, let next = AppVersion(found),
              let current = Self.version(app).flatMap(AppVersion.init), current < next else { throw Failure(reason: .untrusted) }
    }

    private static func version(_ app: URL) -> String? {
        NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    private func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure(reason: .install) }
    }
}

let updater = Updater()
let listener = NSXPCListener.service()
listener.delegate = updater
listener.resume()
