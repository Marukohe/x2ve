import SwiftUI
import WebKit
import X2VEKit

/// Runs V2EX's own sign-in page behind a native form. The page is shown only when it needs something the form
/// cannot do, such as Cloudflare's human check, which is always left to the user.
/// The password goes straight into the page and is never stored or logged.
@MainActor @Observable
final class SignInModel: NSObject, WKNavigationDelegate {
    enum Step: Equatable { case loading, form, code, page, failed(String) }

    private(set) var step = Step.loading
    private(set) var captcha: UIImage?
    /// The site's message about the last attempt.
    private(set) var problem: String?
    /// The user asked for the web page.
    private(set) var prefersPage = false
    private(set) var isDone = false
    @ObservationIgnored let web: WKWebView
    @ObservationIgnored private var hasLanded = false
    @ObservationIgnored private var visit = 0

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
    }

    func start() {
        if hasLanded { Task { await finish() }; return }
        step = .loading
        web.load(URLRequest(url: URL(string: V2EXClient.origin + "/signin")!))
    }

    func showPage() { prefersPage = true; step = .page }

    func refreshCaptcha() async {
        captcha = await image("""
            const image = document.getElementById('captcha-image');
            if (!image) return null;
            await new Promise(done => { image.onload = done; image.onerror = done; setTimeout(done, 8000); image.click(); });
            """)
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
        guard let url = web.url, Self.isSite(url) else { return }
        problem = nil
        step = .loading
        let sent = try? await web.callAsyncJavaScript(script, arguments: values, contentWorld: .defaultClient) as? Bool
        if sent != true { step = .page }  // The form is not what we expect
    }

    private func image(_ prepare: String = "const image = document.getElementById('captcha-image'); if (!image) return null;") async -> UIImage? {
        let script = prepare + """

            if (!image.naturalWidth) return null;
            const canvas = document.createElement('canvas');
            canvas.width = image.naturalWidth; canvas.height = image.naturalHeight;
            canvas.getContext('2d').drawImage(image, 0, 0);
            return canvas.toDataURL('image/png').split(',')[1];
            """
        let text = try? await web.callAsyncJavaScript(script, contentWorld: .defaultClient) as? String
        return text.flatMap { Data(base64Encoded: $0) }.flatMap(UIImage.init)
    }

    /// Works out what the loaded page asks for.
    private func inspect() async {
        visit += 1
        let current = visit
        let answer = try? await web.callAsyncJavaScript("""
            const box = [...document.querySelectorAll('.problem')].find(e => e.offsetParent && e.innerText.trim());
            const lines = box ? [...box.querySelectorAll('li')].map(e => e.innerText.trim()) : [];
            const kind = document.querySelector('form input[type=password]') ? 'form'
                : document.querySelector('form[action^="/2fa"] input:not([type=hidden]):not([type=submit])') ? 'code' : '';
            return { kind: kind, problem: box ? (lines.length ? lines.join('\\n') : box.innerText.trim()) : '' };
            """, contentWorld: .defaultClient) as? [String: String]
        guard current == visit else { return }
        problem = answer?["problem"].flatMap { $0.isEmpty ? nil : $0 }
        if prefersPage { step = .page; return }
        switch answer?["kind"] {
        case "form":
            captcha = await image()
            if current == visit { step = .form }
        case "code": step = .code
        default:
            // Usually Cloudflare. It often lets people through by itself, so wait a little before showing it.
            try? await Task.sleep(for: .seconds(3))
            if current == visit { step = .page }
        }
    }

    private func finish() async {
        step = .loading
        for cookie in await web.configuration.websiteDataStore.httpCookieStore.allCookies() { HTTPCookieStorage.shared.setCookie(cookie) }
        do {
            if try await AccountModel.shared.finishSignIn() { isDone = true }
            else {
                hasLanded = false
                step = .failed(tr("V2EX did not accept the sign-in. Try again."))
            }
        } catch { step = .failed(error.localizedDescription) }
    }

    // MARK: Navigation

    private static func isSite(_ url: URL) -> Bool {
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url else { return }
        if Self.isStep(url) { Task { await inspect() } }
        else if !hasLanded { hasLanded = true; Task { await finish() } }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }

    private func fail(_ error: Error) {
        let error = error as NSError
        // Replaced by another navigation, or refused by the policy above.
        if error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" {
            if !hasLanded, web.url.map(Self.isStep) == true { Task { await inspect() } }
            return
        }
        step = .failed(V2EXError.offline.localizedDescription)
    }
}

struct SignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var model = SignInModel()
    @State private var name = ""
    @State private var password = ""
    @State private var captcha = ""
    @State private var code = ""
    @FocusState private var focus: Field?

    private enum Field { case name, password, captcha, code }

    private var isReady: Bool {
        model.step == .code ? !code.isEmpty : !name.isEmpty && !password.isEmpty && (model.captcha == nil || !captcha.isEmpty)
    }

    /// Measured, so the sheet fits the form at any text size and has nothing to scroll. Kept while loading to avoid jumping.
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
        .presentationDetents([model.step == .page ? .large : .height(ceil(headerHeight + formHeight) + 1)])
        .onAppear { model.start() }
        .onChange(of: model.isDone) { Haptics.light(); dismiss() }
        .onChange(of: model.step) { _, step in
            if step == .form {
                captcha = ""  // Every attempt gets a new image
                // At first, wait for a tap: the keyboard would push the sheet to the top of the screen.
                if !name.isEmpty { focus = password.isEmpty ? .password : .captcha }
            } else if step == .code { code = ""; focus = .code }
        }
    }

    @ViewBuilder
    private var native: some View {
        switch model.step {
        case .loading:
            VStack(spacing: 14) {
                ProgressView()
                Text(tr("Connecting to V2EX")).font(.app(14)).foregroundStyle(Color.soft)
            }
            .padding(.top, 110)
        case .failed(let message): StatusView(title: message) { model.start() }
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
                    TextField(tr("Two-step code"), text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode)
                        .focused($focus, equals: .code).fieldRow()
                } else {
                    TextField(tr("Username"), text: $name).textContentType(.username).submitLabel(.next)
                        .focused($focus, equals: .name).onSubmit { focus = .password }.fieldRow()
                    line
                    SecureField(tr("Password"), text: $password).textContentType(.password).submitLabel(.next)
                        .focused($focus, equals: .password).onSubmit { focus = .captcha }.fieldRow()
                    if let image = model.captcha {
                        line
                        HStack(spacing: 12) {
                            TextField(tr("Code in the image"), text: $captcha).submitLabel(.go).keyboardType(.asciiCapable)
                                .focused($focus, equals: .captcha).onSubmit(send)
                            Button { captcha = ""; Task { await model.refreshCaptcha() } } label: {
                                Image(uiImage: image).resizable().scaledToFit().frame(width: 154, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain).accessibilityLabel(tr("New image"))
                        }
                        .fieldRow()
                    }
                }
            }
            .cardSurface()
            Button(action: send) {
                Text(tr("Sign in")).font(.app(16, .semibold)).foregroundStyle(isReady ? .white : Color.soft)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(isReady ? Color(red: 0.18, green: 0.44, blue: 0.85) : Color.selected, in: Capsule())
            }
            .buttonStyle(.plain).disabled(!isReady).accessibilityIdentifier("submit-signin")
            note(tr("Your password is sent only to V2EX. x2ve does not save it.")).padding(.horizontal, 4)
            HStack {
                Button(tr("Forgot password")) { openURL(URL(string: "https://www.v2ex.com/forgot")!) }
                Spacer()
                Button(tr("Use the web page")) { focus = nil; model.showPage() }
            }
            .font(.app(14)).foregroundStyle(Color.brand).buttonStyle(.plain).frame(minHeight: 44).padding(.horizontal, 4)
        }
        .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 8)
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

private struct PageView: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
