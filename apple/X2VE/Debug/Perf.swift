#if DEBUG
import SwiftUI
import UIKit
import X2VEKit

/// Runs a fixed script of scrolling and transitions and writes how long the main thread was busy each time it woke up.
/// Started by scripts/perf.sh against the mock site; X2VE_PERF names the output file in Documents.
@MainActor
final class Perf {
    static var name: String? { ProcessInfo.processInfo.environment["X2VE_PERF"] }
    private struct Result: Encodable {
        let name: String
        /// Milliseconds. A frame at 120 Hz has 8.3, and at 60 Hz 16.7.
        let worst: Double, busy: Double, over8: Int, over16: Int, lost: Double
    }
    private let app: AppModel
    private var results: [Result] = []
    private var turns: [Double] = []
    private var woke = CACurrentMediaTime()
    private var observer: CFRunLoopObserver?

    init(app: AppModel) { self.app = app }

    func run() async {
        observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.allActivities.rawValue, true, 0) { [weak self] _, activity in
            MainActor.assumeIsolated {
                guard let self else { return }
                if activity == .afterWaiting { self.woke = CACurrentMediaTime() }
                if activity == .beforeWaiting { self.turns.append((CACurrentMediaTime() - self.woke) * 1000) }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        await wait(3)
        if Layout.shared.isWide { await resizeSidebar() } else { await browse() }
        let file = URL.documentsDirectory.appending(path: Self.name ?? "perf.json")
        try? JSONEncoder().encode(results).write(to: file)
        exit(0)
    }

    /// Drags the sidebar's edge back and forth beside a long list and an open topic.
    private func resizeSidebar() async {
        app.list = .node(NodeRef(name: "perf", title: "Perf"))
        app.path = [.topic(100)]
        await wait(4)
        func drag(from: Double, to: Double, seconds: Double) async {
            let started = CACurrentMediaTime()
            SidebarResize.shared.begin(at: from)
            while true {
                let part = min(1, (CACurrentMediaTime() - started) / seconds)
                SidebarResize.shared.move(to: from + (to - from) * part)
                if part == 1 { break }
                await nextFrame()
            }
            SidebarResize.shared.settle(at: to) { UserDefaults.standard.set(to, forKey: SidebarSize.key) }
            await wait(1)
        }
        await drag(from: 220, to: 220, seconds: 0.1)
        await measure("sidebar narrower") { await drag(from: 220, to: 170, seconds: 1) }
        await measure("sidebar wider") { await drag(from: 170, to: 320, seconds: 1.5) }
        await measure("sidebar to icons") { await drag(from: 320, to: 76, seconds: 1.5) }
        await measure("sidebar to names") { await drag(from: 76, to: 220, seconds: 1.5) }
    }

    private func browse() async {
        await measure("list open") { app.path = [.node(NodeRef(name: "perf", title: "Perf"))]; await wait(3) }
        await measure("list scroll down") { await scroll(by: 9000, speed: 3000) }
        await measure("list scroll up") { await scroll(by: -9000, speed: 3000) }
        await measure("topic open") { app.path.append(.topic(100)); await wait(3) }
        await measure("topic scroll down") { await scroll(by: 12000, speed: 3000) }
        await measure("topic scroll up") { await scroll(by: -12000, speed: 3000) }
        await measure("topic close") { app.path.removeLast(); await wait(1.5) }
        await measure("topic reopen") { app.path.append(.topic(100)); await wait(3) }
        await measure("reply keyboard") {
            replyEditor?.becomeFirstResponder()
            await wait(1.5)
        }
        replyEditor?.resignFirstResponder()
        await wait(1)
        app.path = []
        await wait(1.5)
        await measure("sidebar x3") {
            for _ in 0..<3 { app.drawerOpen = true; await wait(0.5); app.drawerOpen = false; await wait(0.5) }
        }
        await measure("nodes open") { app.showsNodes = true; await wait(3) }
        await measure("nodes scroll") { await scroll(by: 9000, speed: 3000) }
        await measure("nodes search") {
            guard let field = find(UITextField.self) else { return }
            field.becomeFirstResponder()
            await wait(1)
            for letter in "python" { field.insertText(String(letter)); await wait(0.25) }
        }
        app.showsNodes = false
        await wait(1.5)
        await measure("settings open") { app.showsSettings = true; await wait(1.5) }
        app.showsSettings = false
        await wait(1)
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func measure(_ name: String, _ work: () async -> Void) async {
        if ProcessInfo.processInfo.environment["X2VE_MARK"] != nil { perfMark() }
        turns = []
        await work()
        let all = turns
        results.append(Result(name: name, worst: all.max() ?? 0, busy: all.reduce(0, +), over8: all.filter { $0 > 8.3 }.count,
                              over16: all.filter { $0 > 16.7 }.count, lost: all.map { max(0, $0 - 8.3) }.reduce(0, +)))
    }

    /// Moves the visible scroll view at a steady speed, one step per frame, as a finger would.
    private func scroll(by distance: CGFloat, speed: CGFloat) async {
        guard let view = find(UIScrollView.self, where: { $0.bounds.height > 300 && !($0 is UITextView) }) else { return }
        let started = CACurrentMediaTime(), from = view.contentOffset.y, length = abs(distance) / speed
        while true {
            let time = CACurrentMediaTime() - started
            let limit = max(-view.adjustedContentInset.top, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
            let y = from + distance * min(1, time / length)
            view.contentOffset.y = min(max(y, -view.adjustedContentInset.top), limit)
            if time >= length { return }
            await nextFrame()
        }
    }

    private func nextFrame() async {
        await withCheckedContinuation { done in
            let target = Tick { done.resume() }
            let link = CADisplayLink(target: target, selector: #selector(Tick.tick(_:)))
            link.add(to: .main, forMode: .common)
        }
    }

    private final class Tick: NSObject {
        let done: () -> Void
        init(done: @escaping () -> Void) { self.done = done }
        @objc func tick(_ link: CADisplayLink) { link.invalidate(); done() }
    }

    /// Invisible while reading, so `find` would skip it.
    private var replyEditor: MarkdownEditor? {
        func search(_ view: UIView) -> MarkdownEditor? {
            if let editor = view as? MarkdownEditor { return editor }
            for child in view.subviews.reversed() { if let editor = search(child) { return editor } }
            return nil
        }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .first { $0.windowLevel == .normal }.flatMap(search)
    }

    /// The frontmost match: the last one in the last presented screen.
    private func find<T: UIView>(_ type: T.Type, where fits: (T) -> Bool = { _ in true }) -> T? {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.windowLevel == .normal }
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        var found: T?
        func search(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0 else { return }
            if let match = view as? T, fits(match), view.convert(view.bounds, to: nil).intersects(UIScreen.main.bounds.insetBy(dx: 40, dy: 40)) { found = match }
            view.subviews.forEach(search)
        }
        if let view = top?.view { search(view) }
        return found
    }
}

/// Shows up in a profile as the border between two measurements.
@inline(never) private func perfMark() {
    let end = CACurrentMediaTime() + 0.05
    while CACurrentMediaTime() < end {}
}
#endif
