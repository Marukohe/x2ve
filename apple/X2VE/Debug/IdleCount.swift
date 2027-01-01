#if DEBUG && targetEnvironment(simulator)
import UIKit

/// Keeps UI tests from waiting for an animation that is long over.
///
/// XCTest goes on once as many of UIKit's animations have ended as have started. Now and then, mostly when the keyboard comes
/// back, UIKit reports the start of one of its own animations twice and the end once. XCTest then waits a minute at every
/// further step, until the test runs out of time. This takes the second report back; an animation that really does not end
/// still keeps the test waiting.
///
/// It is on only in an app that a UI test started against the mock site, and relies on names inside UIKit and XCTest. If a
/// new version changes them it does nothing but say so in the app's output, which `uitest.sh` shows, and tests may hang again.
enum IdleCount {
    static func correct() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["X2VE_HOST"] != nil, environment["X2VE_PERF"] == nil else { return }

        let name = "animationDidStart:", started = NSSelectorFromString(name)
        guard let state = NSClassFromString("UIViewAnimationState"),
              let method = class_getInstanceMethod(state, started), types(method) == "v@:@" else { return say("off, UIViewAnimationState \(name) has changed") }
        typealias Started = @convention(c) (NSObject, Selector, NSObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Started.self)
        let corrected: @convention(block) (NSObject, NSObject?) -> Void = { me, animation in
            original(me, started, animation)
            guard let animation else { return }
            // One animation may well report to two states, each of which also hears of its end.
            let key = UnsafeRawPointer(Unmanaged.passUnretained(me).toOpaque())
            if objc_getAssociatedObject(animation, key) != nil {
                // XCTest adds the start only after this returns.
                DispatchQueue.main.async {
                    guard let takeBack = takeBack() else { return }
                    takeBack()
                    say("took back a second start of \((animation as? CAPropertyAnimation)?.keyPath ?? "an animation")")
                }
            }
            objc_setAssociatedObject(animation, key, true, .OBJC_ASSOCIATION_RETAIN)
        }
        class_replaceMethod(state, started, imp_implementationWithBlock(corrected), method_getTypeEncoding(method))

        // XCTest gets into the app after this. Say early if its part is missing, not only when it would be needed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if takeBack() == nil { say("off, XCTAnimationsIdleNotifier animationDidStop has changed") }
        }
    }

    /// Lowers XCTest's count of running animations by one.
    private static func takeBack() -> (() -> Void)? {
        let ended = NSSelectorFromString("animationDidStop")
        guard let counter: AnyClass = NSClassFromString("XCTAnimationsIdleNotifier"),
              let method = class_getClassMethod(counter, ended), types(method) == "v@:" else { return nil }
        typealias Ended = @convention(c) (AnyClass, Selector) -> Void
        let call = unsafeBitCast(method_getImplementation(method), to: Ended.self)
        return { call(counter, ended) }
    }

    /// What a method returns and takes, without the offsets in between.
    private static func types(_ method: Method) -> String {
        method_getTypeEncoding(method).map { String(cString: $0).filter { !$0.isNumber } } ?? ""
    }

    private static func say(_ text: String) { print("IdleCount: \(text)") }
}
#endif
