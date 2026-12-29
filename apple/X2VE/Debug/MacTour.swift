#if DEBUG && targetEnvironment(macCatalyst)
import SwiftUI
import UIKit
import X2VEKit

/// Walks through the main screens and prints a picture of the app's own windows after each one.
/// An app may always capture its own windows, so this works where nobody is there to allow screen recording.
/// Started by scripts/mac-shots.sh.
@MainActor
struct MacTour {
    static var isOn: Bool { ProcessInfo.processInfo.environment["X2VE_TOUR"] != nil }
    /// The window's size; X2VE_TOUR=small starts with a narrow one, since a locked Mac cannot resize windows.
    static var size: CGSize { isSmall ? CGSize(width: 860, height: 700) : CGSize(width: 1240, height: 820) }
    private static var isSmall: Bool { ProcessInfo.processInfo.environment["X2VE_TOUR"] == "small" }
    let app: AppModel

    func run() async {
        if ProcessInfo.processInfo.environment["X2VE_TOUR"] == "update" { return await update() }
        let topics = (try? await V2EXClient.shared.topics(.tab(.hot), page: 1).topics) ?? []
        await wait(4)
        if Self.isSmall {
            if let topic = topics.first { app.path = [.topic(topic.id)] }
            await wait(4)
            shot("7-small")
            exit(0)
        }
        shot("1-start")
        if topics.count > 3 {
            app.path = [.topic(topics[1].id)]
            await wait(5)
            shot("2-topic")
            app.path.append(.member(topics[1].author))
            await wait(4)
            shot("3-member")
            app.path = [.topic(topics[3].id)]
            await wait(4)
        }
        // Icons only, then back.
        let defaults = UserDefaults.standard, before = defaults.double(forKey: SidebarSize.key)
        defaults.set(SidebarSize.compact, forKey: SidebarSize.key)
        await wait(2)
        shot("8-icons")
        defaults.set(SidebarSize.named.lowerBound, forKey: SidebarSize.key)
        await wait(2)
        shot("8-least")
        defaults.set(before > 0 ? before : SidebarSize.standard, forKey: SidebarSize.key)
        await wait(1)
        app.showsNodes = true
        await wait(4)
        shot("4-nodes")
        app.showsNodes = false
        await wait(1)
        app.showsSettings = true
        await wait(2)
        shot("5-settings")
        app.showsSettings = false
        await wait(1)
        app.composing = ComposeRequest(node: NodeRef(name: "python", title: "Python"))
        await wait(2)
        shot("9-compose")
        app.composing = nil
        await wait(1)
        app.showsSignIn = true
        await wait(6)
        shot("6-signin")
        app.showsSignIn = false
        exit(0)
    }

    /// Updates from the release described at X2VE_UPDATES. Succeeds by quitting, with the new version open.
    private func update() async {
        await wait(3)
        let updates = Updates.shared
        updates.isShown = true
        await updates.check()
        await wait(2)
        shot("10-update")
        if case .available(let release) = updates.state { await updates.install(release) }
        await wait(1)
        shot("11-update-failed")
        print("STATE \(updates.state)")
        exit(1)
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    /// The Mac windows behind the app, without sheets.
    private var windows: [NSObject] {
        let shared = (NSClassFromString("NSApplication") as? NSObject.Type)?.value(forKey: "sharedApplication") as? NSObject
        return (shared?.value(forKey: "windows") as? [NSObject] ?? []).filter { $0.value(forKey: "visible") as? Bool == true && $0.value(forKey: "sheetParent") == nil }
    }

    /// Drawn by the app itself rather than captured from the screen, so it also works while the Mac is locked.
    private func shot(_ name: String) {
        if let window = windows.first {
            guard let frame = (window.value(forKey: "contentView") as? NSObject)?.value(forKey: "superview") as? NSObject,
                  let bounds = (frame.value(forKey: "bounds") as? NSValue)?.cgRectValue else { return }
            typealias Make = @convention(c) (NSObject, Selector, CGRect) -> NSObject?
            typealias Draw = @convention(c) (NSObject, Selector, CGRect, NSObject) -> Void
            let make = NSSelectorFromString("bitmapImageRepForCachingDisplayInRect:"), draw = NSSelectorFromString("cacheDisplayInRect:toBitmapImageRep:")
            guard let bitmap = unsafeBitCast(frame.method(for: make), to: Make.self)(frame, make, bounds) else { return }
            unsafeBitCast(frame.method(for: draw), to: Draw.self)(frame, draw, bounds, bitmap)
            guard let image = bitmap.perform(NSSelectorFromString("CGImage"))?.takeUnretainedValue() else { return }
            send("\(name)-bar", UIImage(cgImage: image as! CGImage))
        }
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: { $0.rootViewController != nil && !$0.isHidden }) else { return }
        send("\(name)-page", picture(of: window))
        if let sheet = window.rootViewController?.presentedViewController?.view { send("\(name)-sheet", picture(of: sheet)) }
    }

    private func picture(of view: UIView) -> UIImage {
        UIGraphicsImageRenderer(bounds: view.bounds).image { _ in view.drawHierarchy(in: view.bounds, afterScreenUpdates: true) }
    }

    private func send(_ name: String, _ image: UIImage) {
        print("SHOT \(name) \(image.pngData()?.base64EncodedString() ?? "")")
        fflush(stdout)
    }
}
#endif
