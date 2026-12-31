import SwiftUI
import WebKit
import X2VEKit

/// Runs V2EX's own sign-in page behind a native form. The page is shown only when it needs something the form
/// cannot do, such as Cloudflare's human check, which is always left to the user.
/// The password goes straight into the page and is never stored or logged.
///
/// Nobody should wait for the page: the form shows at once, and the page loads as soon as the sidebar opens.
@MainActor @Observable
final class SignInModel: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    enum Step: Equatable { case form, code, page, failed(String) }
    enum Captcha { case waiting, missing, image(UIImage), broken }

    /// The one being prepared or used.
    private static var prepared: SignInModel?

    private(set) var step = Step.form
    private(set) var captcha = Captcha.waiting
    /// The page has its form, so there is something to submit to.
    private(set) var isReady = false
    /// The page shows something other than a form, usually Cloudflare's check.
    private(set) var needsPage = false
    private(set) var isSending = false
    /// The site's message about the last attempt.
    private(set) var problem: String?
    /// The user asked for the web page.
    private(set) var prefersPage = false
    private(set) var isDone = false
    @ObservationIgnored let web: WKWebView
    @ObservationIgnored private var landing: URL?
    @ObservationIgnored private var visit = 0
    @ObservationIgnored private var loaded = Date.distantPast

    /// Loads the page ahead of time. It has to sit in the window, or WebKit would hold it back.
    static func prepare() {
        guard AccountModel.shared.account == nil, prepared == nil else { return }
        let model = SignInModel()
        prepared = model
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        model.web.frame = window?.bounds ?? .zero
        model.web.accessibilityElementsHidden = true
        window?.insertSubview(model.web, at: 0)
        model.load()
    }

    /// Hands over the prepared page, or starts one. The form's token does not last forever, so old pages load again.
    static func take() -> SignInModel {
        prepare()
        let model = prepared ?? SignInModel()
        model.web.accessibilityElementsHidden = false
        var isBroken = false
        if case .broken = model.captcha { isBroken = true }  // For example offline when the sidebar opened
        if isBroken || model.loaded.timeIntervalSinceNow < -300 { model.problem = nil; model.load() }
        return model
    }

    static func discard(_ model: SignInModel) {
        model.web.stopLoading()
        model.web.removeFromSuperview()
        if prepared === model { prepared = nil }
    }

    private static let world = WKContentWorld.defaultClient
    /// Kept between visits, so files are cached and a passed human check is remembered like in any browser.
    static let store = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "6B0E6C0B-6B57-4C55-9B0A-0C2F3D1E7A10")!)

    private override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.store
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
        // The form is usable long before every picture and script on the page has loaded.
        config.userContentController.add(WeakHandler(self), contentWorld: Self.world, name: "ready")
        config.userContentController.addUserScript(WKUserScript(
            source: "webkit.messageHandlers.ready.postMessage('')", injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
    }

    func load() {
        loaded = .now
        step = prefersPage ? .page : .form
        captcha = .waiting
        isReady = false
        needsPage = false
        isSending = false
        landing = nil
        Task {
            await Self.forgetSession()
            web.load(URLRequest(url: V2EXClient.signInURL))
        }
    }

    func retry() {
        if landing != nil { Task { await finish() } } else { load() }
    }

    /// The session lives in the app, not in this browser. Only Cloudflare's own cookies stay.
    static func forgetSession() async {
        for cookie in await store.httpCookieStore.allCookies() where !["cf_clearance", "__cf_bm"].contains(cookie.name) {
            await store.httpCookieStore.deleteCookie(cookie)
        }
    }

    func showPage(asked: Bool = false) {
        if asked { prefersPage = true }
        step = .page
    }

    func refreshCaptcha() async {
        captcha = .waiting
        captcha = await image("image.click();")
    }

    func submit(name: String, password: String, captcha: String) async {
        await send("""
            const secret = document.querySelector('form input[type=password]');
            if (!secret) return false;
            const texts = [...secret.form.querySelectorAll('input[type=text]')];
            texts[0].value = name;
            secret.value = password;
            if (texts.length > 1) texts[texts.length - 1].value = captcha;
            secret.form.querySelector('[type=submit]').click();
            return true;
            """, ["name": name, "password": password, "captcha": captcha])
    }

    func submit(code: String) async {
        await send("""
            const field = document.querySelector('form[action^="/2fa"] input:not([type=hidden]):not([type=submit])');
            if (!field) return false;
            field.value = code;
            field.form.querySelector('[type=submit]').click();
            return true;
            """, ["code": code])
    }

    private func send(_ script: String, _ values: [String: Any]) async {
        guard !isSending, let url = web.url, Self.isSite(url) else { return }
        problem = nil
        isSending = true
        let sent = try? await web.callAsyncJavaScript(script, arguments: values, contentWorld: Self.world) as? Bool
        if sent != true { isSending = false; step = .page }  // The form is not what we expect
    }

    /// Reads the captcha as soon as it has loaded, after `prepare` has run.
    private func image(_ prepare: String = "") async -> Captcha {
        let answer = try? await web.callAsyncJavaScript("""
            const image = document.getElementById('captcha-image');
            if (!image) return 'missing';
            const loaded = new Promise(done => { image.addEventListener('load', done); image.addEventListener('error', done); setTimeout(done, 10000); });
            \(prepare)
            if (\(prepare.isEmpty ? "!image.complete" : "true")) await loaded;
            if (!image.naturalWidth) return '';
            const canvas = document.createElement('canvas');
            canvas.width = image.naturalWidth; canvas.height = image.naturalHeight;
            canvas.getContext('2d').drawImage(image, 0, 0);
            return canvas.toDataURL('image/png').split(',')[1];
            """, contentWorld: Self.world) as? String
        if answer == "missing" { return .missing }
        return answer.flatMap { Data(base64Encoded: $0) }.flatMap(UIImage.init).map(Captcha.image) ?? .broken
    }

    /// Works out what the page asks for, as soon as its markup is there.
    private func inspect() async {
        visit += 1
        let current = visit
        let answer = try? await web.callAsyncJavaScript("""
            const box = [...document.querySelectorAll('.problem')].find(e => getComputedStyle(e).display != 'none' && e.innerText.trim());
            const lines = box ? [...box.querySelectorAll('li')].map(e => e.innerText.trim()) : [];
            const kind = document.querySelector('form input[type=password]') ? 'form'
                : document.querySelector('form[action^="/2fa"] input:not([type=hidden]):not([type=submit])') ? 'code' : '';
            return { kind: kind, problem: box ? (lines.length ? lines.join('\\n') : box.innerText.trim()) : '' };
            """, contentWorld: Self.world) as? [String: String]
        guard current == visit else { return }
        problem = answer?["problem"].flatMap { $0.isEmpty ? nil : $0 }
        switch answer?["kind"] {
        case "form":
            captcha = .waiting
            isReady = true
            needsPage = false
            isSending = false
            step = prefersPage ? .page : .form
            let image = await image()
            if current == visit { captcha = image }
        case "code":
            isSending = false
            step = prefersPage ? .page : .code
        default:
            // Usually Cloudflare. It often lets people through by itself, so wait a little before asking for help.
            try? await Task.sleep(for: .seconds(2))
            guard current == visit else { return }
            needsPage = true
            if isSending { isSending = false; step = .page }
        }
    }

    private func finish() async {
        isSending = true
        step = .form
        for cookie in await Self.store.httpCookieStore.allCookies() { HTTPCookieStorage.shared.setCookie(cookie) }
        do {
            if try await AccountModel.shared.finishSignIn(near: landing) {
                await Self.forgetSession()
                isDone = true
                return
            }
            landing = nil
            step = .failed(tr("V2EX did not accept the sign-in. Try again."))
        } catch { step = .failed(error.localizedDescription) }
        isSending = false
    }

    // MARK: Navigation

    static func isSite(_ url: URL) -> Bool {
        if let origin = URL(string: V2EXClient.origin), url.host() == origin.host(), url.scheme == origin.scheme { return true }
        let host = url.host() ?? ""
        return url.scheme == "https" && (host == "v2ex.com" || host.hasSuffix(".v2ex.com"))
    }

    private static func isStep(_ url: URL) -> Bool {
        ["/signin", "/2fa", "/forgot", "/reset"].contains { url.path().hasPrefix($0) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, action.targetFrame?.isMainFrame ?? true else { return .allow }
        // Only a tapped link leaves the sign-in flow; redirects after signing in must go through.
        if Self.isSite(url), Self.isStep(url) || action.navigationType != .linkActivated { return .allow }
        if action.navigationType == .linkActivated { await UIApplication.shared.open(url) }
        return .cancel
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { visit += 1 }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // Signed in. The cookies came with this answer, so the page itself is not needed.
        guard let url = webView.url, !Self.isStep(url), landing == nil else { return }
        landing = url
        webView.stopLoading()
        Task { await finish() }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if landing == nil, web.url.map(Self.isStep) == true { Task { await inspect() } }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }

    private func fail(_ error: Error) {
        let error = error as NSError
        // Replaced by another navigation, or refused by the policy above.
        if error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" {
            if isSending, landing == nil { Task { await inspect() } }
            return
        }
        guard landing == nil else { return }
        isSending = false
        captcha = .broken
        problem = V2EXError.offline.localizedDescription
        if step == .page { step = .form }
    }
}

/// The controller keeps its handlers alive, which would keep the model alive too.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    private weak var target: SignInModel?
    init(_ target: SignInModel) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

struct SignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var model = SignInModel.take()
    @State private var name = ""
    @State private var password = ""
    @State private var captcha = ""
    @State private var code = ""
    @FocusState private var focus: Field?

    private enum Field { case name, password, captcha, code }

    private var isReady: Bool {
        guard !model.isSending else { return false }
        if model.step == .code { return !code.isEmpty }
        guard model.isReady, !name.isEmpty, !password.isEmpty else { return false }
        if case .missing = model.captcha { return true }
        return !captcha.isEmpty
    }

    /// Measured, so the sheet fits the form at any text size and has nothing to scroll. 
    @State private var headerHeight: CGFloat = 70
    @State private var formHeight: CGFloat = 340

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: tr("Sign in to V2EX"))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            if model.step == .page {
                note(model.prefersPage ? tr("This is V2EX's own page. Google sign-in does not work inside apps.")
                     : tr("V2EX needs you to finish this step on its page. The form comes back afterwards."))
                    .padding(.horizontal, 20).padding(.bottom, 12)
            }
            ZStack {
                // Always present, because the page has to keep running behind the form.
                PageView(web: model.web).accessibilityHidden(model.step != .page).ignoresSafeArea(edges: .bottom)
                if model.step != .page {
                    native.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Color.grouped.ignoresSafeArea())
                }
            }
        }
        .modifier(SignInSize(height: model.step == .page ? nil : ceil(headerHeight + formHeight) + 1, isExact: model.step == .code))
        .onDisappear { SignInModel.discard(model) }
        .onChange(of: model.isDone) { Haptics.light(); dismiss() }
        .onChange(of: model.needsPage, initial: true) { _, needed in
            // Do not take the form away from someone who is typing; the captcha's place offers the page instead.
            if needed, focus == nil, name.isEmpty, password.isEmpty { model.showPage() }
        }
        .onChange(of: model.isSending) { _, sending in
            guard !sending, model.step == .form, !name.isEmpty else { return }
            captcha = ""  // Every attempt gets a new image
            focus = password.isEmpty ? .password : .captcha
        }
        .onChange(of: model.step) { _, step in
            if step == .code { code = ""; focus = .code } else if step == .page { focus = nil }
        }
    }

    @ViewBuilder
    private var native: some View {
        switch model.step {
        case .failed(let message): StatusView(title: message) { model.retry() }
        case .form, .code:
            ScrollView { form.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { formHeight = $0 } }
                .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        case .page: EmptyView()
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let problem = model.problem { Text(problem).font(.app(14)).foregroundStyle(.red).padding(.horizontal, 4) }
            VStack(spacing: 0) {
                if model.step == .code {
                    // An iPad's number pad takes the first tap outside it to close itself, so "Sign in" would need a second one.
                    TextField(tr("Two-step code"), text: $code).textContentType(.oneTimeCode)
                        .keyboardType(UIDevice.current.userInterfaceIdiom == .phone ? .numberPad : .numbersAndPunctuation)
                        .focused($focus, equals: .code).fieldRow()
                } else {
                    TextField(tr("Username"), text: $name).textContentType(.username).submitLabel(.next)
                        .focused($focus, equals: .name).onSubmit { focus = .password }.fieldRow()
                    line
                    SecureField(tr("Password"), text: $password).textContentType(.password).submitLabel(.next)
                        .focused($focus, equals: .password).onSubmit { focus = .captcha }.fieldRow()
                    if case .missing = model.captcha {} else {
                        line
                        HStack(spacing: 12) {
                            TextField(tr("Code in the image"), text: $captcha).submitLabel(.go).keyboardType(.asciiCapable)
                                .focused($focus, equals: .captcha).onSubmit(send)
                            captchaImage.frame(width: 154, height: 44)
                        }
                        .fieldRow()
                    }
                }
            }
            .disabled(model.isSending)
            .cardSurface()
            Button(action: send) {
                Group { if model.isSending { ProgressView() } else { Text(tr("Sign in")) } }
                    .font(.app(16, .semibold)).foregroundStyle(isReady ? .white : Color.soft)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(isReady ? Color(red: 0.18, green: 0.44, blue: 0.85) : Color.selected, in: Capsule())
            }
            .buttonStyle(.plain).disabled(!isReady).accessibilityIdentifier("submit-signin")
            note(tr("Your password is sent only to V2EX. x2ve does not save it.")).padding(.horizontal, 4)
            HStack {
                Button(tr("Forgot password")) { openURL(URL(string: "https://www.v2ex.com/forgot")!) }
                Spacer()
                Button(tr("Use the web page")) { focus = nil; model.showPage(asked: true) }
            }
            .font(.app(14)).foregroundStyle(Color.brand).buttonStyle(.plain).frame(minHeight: 44).padding(.horizontal, 4)
        }
        .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 8)
    }

    @ViewBuilder
    private var captchaImage: some View {
        switch model.captcha {
        case .image(let image):
            Button { captcha = ""; Task { await model.refreshCaptcha() } } label: {
                Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain).accessibilityLabel(tr("New image"))
        case .broken:
            Button(tr("Retry")) { if model.isReady { Task { await model.refreshCaptcha() } } else { model.retry() } }
                .buttonStyle(.plain).foregroundStyle(Color.brand).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .waiting, .missing:
            if model.needsPage {
                Button(tr("Human check")) { model.showPage() }
                    .buttonStyle(.plain).foregroundStyle(Color.brand).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.subtle).overlay { ProgressView() }
            }
        }
    }

    private var line: some View { Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 16) }

    private func note(_ text: String) -> some View {
        Text(text).font(.app(13)).foregroundStyle(Color.soft).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func send() {
        guard isReady else { return }
        focus = nil
        Task {
            if model.step == .code { await model.submit(code: code.trimmingCharacters(in: .whitespaces)) }
            else { await model.submit(name: name.trimmingCharacters(in: .whitespaces), password: password, captcha: captcha.trimmingCharacters(in: .whitespaces)) }
        }
    }
}

private extension View {
    /// Autocorrection stays off: it is unwanted here and deadlocks the iOS 27 simulator.
    func fieldRow() -> some View {
        autocorrectionDisabled().textInputAutocapitalization(.never).font(.app(16)).foregroundStyle(Color.ink)
            .padding(.horizontal, 16).frame(minHeight: 56)
    }
}

/// Takes the page out of the window, where it may have been prepared.
struct PageView: UIViewRepresentable {
    let web: WKWebView

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        web.frame = view.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(web)
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}

/// Fits the form, and gives the site's own page all the room there is.
struct SignInSize: ViewModifier {
    let height: CGFloat?
    /// Keeps to `height` in wide windows while the keyboard is open.
    var isExact = false

    func body(content: Content) -> some View {
        if Layout.shared.isWide, #available(iOS 18, *) {
            let size = CGSize(width: height == nil ? 560 : 420, height: height ?? 640)
            // Where the keyboard leaves less room, the exact one gives way and scrolls.
            content.frame(minWidth: size.width, idealWidth: size.width, maxWidth: size.width,
                          minHeight: isExact ? 0 : size.height, idealHeight: size.height, maxHeight: size.height)
                .presentationSizing(Sizing(exact: isExact ? size : nil))
        } else {
            content.presentationDetents([height.map { .height($0) } ?? .large])
        }
    }

    /// Fits the content like `.fitted`, unless the size is given. Measuring adds what the keyboard covers of the sheet,
    /// so the sheet grows, is covered further, and ends up with a large empty space.
    @available(iOS 18, *)
    private struct Sizing: PresentationSizing {
        let exact: CGSize?

        func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
            if let exact { return ProposedViewSize(exact) }
            let fitted: FittedPresentationSizing = .fitted
            return fitted.proposedSize(for: root, context: context)
        }
    }
}
