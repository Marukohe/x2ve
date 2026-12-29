import SwiftUI
import WebKit
import X2VEKit

/// Collects the daily reward on V2EX's own page, for when Cloudflare guards it with a human check. The check is always
/// left to the user. The app only does what they asked for before it: it follows the page's button, once.
@MainActor @Observable
final class DailyCheckModel: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    enum Result { case collected(DailyReward, gained: Int), failed(String) }

    private(set) var result: Result?
    private(set) var isLoading = true
    @ObservationIgnored let web: WKWebView
    @ObservationIgnored private var before: DailyReward?
    @ObservationIgnored private var hasAsked = false
    @ObservationIgnored private var hasReturned = false
    private let address = URL(string: V2EXClient.origin + V2EXClient.dailyPath)!

    private static let world = WKContentWorld.defaultClient

    override init() {
        let config = WKWebViewConfiguration()
        // The same browser as for signing in, so a passed check is remembered.
        config.websiteDataStore = SignInModel.store
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
        config.userContentController.add(WeakPageHandler(self), contentWorld: Self.world, name: "page")
        config.userContentController.addUserScript(WKUserScript(
            source: "webkit.messageHandlers.page.postMessage(document.documentElement.outerHTML)", injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
    }

    func load() async {
        await SignInModel.forgetSession()
        for cookie in HTTPCookieStorage.shared.cookies(for: address) ?? [] { await SignInModel.store.httpCookieStore.setCookie(cookie) }
        web.load(URLRequest(url: address))
    }

    /// The session lives in the app, not in this browser.
    func close() {
        web.stopLoading()
        Task { await SignInModel.forgetSession() }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard result == nil, let url = web.url, SignInModel.isSite(url), let html = message.body as? String else { return }
        guard url.path().hasPrefix(V2EXClient.dailyPath) else {
            // The site leads home when the button's token was too old. Its page then has a new one, for the user to press.
            if hasAsked, !hasReturned { hasReturned = true; web.load(URLRequest(url: address)) }
            return
        }
        guard let reward = V2EXClient.dailyReward(in: html) else { return }
        guard let claim = reward.claim else {
            var gained = 0
            if let before = before?.balance?.total, let total = reward.balance?.total { gained = max(0, total - before) }
            result = .collected(reward, gained: gained)
            return
        }
        // If the first time did not work, the page stays open with its own button.
        guard !hasAsked else { return }
        hasAsked = true
        before = reward
        web.callAsyncJavaScript("location.href = address", arguments: ["address": claim], in: nil, in: Self.world)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, action.targetFrame?.isMainFrame ?? true else { return .allow }
        if SignInModel.isSite(url) {
            if url.path().hasPrefix("/signin") { result = .failed(V2EXError.loginRequired.localizedDescription); return .cancel }
            if action.navigationType != .linkActivated || url.path().hasPrefix(V2EXClient.dailyPath) { return .allow }
        }
        if action.navigationType == .linkActivated { await UIApplication.shared.open(url) }
        return .cancel
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { isLoading = false }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }

    private func fail(_ error: Error) {
        let error = error as NSError
        // Replaced by another navigation, or refused by the policy above.
        if error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" || result != nil { return }
        result = .failed(V2EXError.offline.localizedDescription)
    }
}

/// The controller keeps its handlers alive, which would keep the model alive too.
private final class WeakPageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: DailyCheckModel?
    init(_ target: DailyCheckModel) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

struct DailyCheckSheet: View {
    let finish: (DailyCheckModel.Result) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var model = DailyCheckModel()

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: tr("Daily reward"))
            Text(tr("V2EX wants to check that you are human. After that, the reward is collected by itself."))
                .font(.app(13)).foregroundStyle(Color.soft).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.bottom, 12)
            PageView(web: model.web).ignoresSafeArea(edges: .bottom)
                .overlay { if model.isLoading { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.grouped) } }
        }
        .modifier(SignInSize(height: nil))
        .task { await model.load() }
        .onDisappear { model.close() }
        .onChange(of: model.result != nil) {
            guard let result = model.result else { return }
            dismiss()
            finish(result)
        }
    }
}
