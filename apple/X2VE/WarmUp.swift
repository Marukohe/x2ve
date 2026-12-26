import SwiftUI
import UIKit
import X2VEKit

/// The first topic, sheet and keyboard after a launch take several times longer than later ones, because the system
/// sets up types, fonts and the keyboard on first use. This pays for that right after launch, off screen and in small
/// steps, while the first list is still loading.
@MainActor
enum WarmUp {
    private static var hasRun = false

    static func run(_ app: AppModel) async {
        guard !hasRun else { return }
        hasRun = true
        await pause(300)
        Haptics.prepare()
        await ProsePool.warm()
        // V2EX's own markup goes through the parser, so the sample covers what real pages contain.
        let sample = await Task.detached(priority: .utility) { try? PageParser.topic(page, id: 0) }.value
        guard let sample else { return }
        if let reply = sample.replies.first { await render(ReplyRow(reply: reply, more: { _ in }), app) }
        await render(TopicView(sample: sample), app)
        await render(SettingsSheet(), app)
        await idle()
        keyboard()
    }

    /// Lays out and draws a view beside the screen, then drops it.
    private static func render(_ view: some View, _ app: AppModel) async {
        await idle()
        guard let window = window else { return }
        let host = UIHostingController(rootView: view.environment(app).tint(Color.brand))
        host.view.accessibilityElementsHidden = true
        host.view.isUserInteractionEnabled = false
        host.view.frame = window.bounds.offsetBy(dx: window.bounds.width * 2, dy: 0)
        window.insertSubview(host.view, at: 0)
        host.view.layoutIfNeeded()
        await pause(120)
        host.view.removeFromSuperview()
    }

    /// Focusing a field loads the keyboard; giving it up in the same turn keeps it from ever showing.
    private static func keyboard() {
        guard let window, window.firstResponder == nil else { return }
        let field = UITextField(frame: CGRect(x: -100, y: 0, width: 10, height: 10))
        field.accessibilityElementsHidden = true
        window.addSubview(field)
        UIView.performWithoutAnimation {
            field.becomeFirstResponder()
            field.resignFirstResponder()
        }
        field.removeFromSuperview()
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first { $0.windowLevel == .normal } }.first
    }

    private static func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    /// Waits while a finger is scrolling: tracking keeps the run loop out of its default mode.
    private static func idle() async {
        await withCheckedContinuation { done in RunLoop.main.perform(inModes: [.default]) { done.resume() } }
    }

    private nonisolated static let page = """
    <div id="Main"><div class="box"><div class="header"><a href="/go/x">x</a><h1>主题 Topic</h1><small class="gray"><a href="/member/a">a</a></small></div>
    <div class="topic_content"><p>正文 Text <b>bold</b> <code>code</code> <a href="https://x.com">link</a></p><ul><li>一</li></ul>
    <blockquote><p>引用</p></blockquote><pre><code>let x = 1</code></pre></div></div>
    <div id="r_1" class="cell"><strong><a href="/member/a">a</a></strong><span class="no">1</span><div class="reply_content">回复 0123456789</div></div>
    <div id="r_2" class="cell"><strong><a href="/member/b">b</a></strong><span class="no">2</span><div class="reply_content">@a 好的</div></div>
    <div id="r_3" class="cell"><strong><a href="/member/c">c</a></strong><span class="no">3</span><div class="reply_content">@b 谢谢</div></div></div>
    """
}

private extension UIView {
    var firstResponder: UIView? {
        if isFirstResponder { return self }
        for view in subviews { if let found = view.firstResponder { return found } }
        return nil
    }
}
