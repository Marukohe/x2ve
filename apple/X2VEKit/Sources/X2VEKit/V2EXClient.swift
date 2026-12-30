import CryptoKit
import Foundation

public struct V2EXClient: Sendable {
    public static let shared = V2EXClient()
    /// The site answers on several hosts and a session may belong to only one of them.
    private static let hosts = ["https://www.v2ex.com", "https://edge.v2ex.com"]
    private static let originKey = "origin"
    public static var origin: String {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["X2VE_HOST"] { return test }
        #endif
        let saved = UserDefaults.standard.string(forKey: originKey)
        return hosts.first { $0 == saved } ?? hosts[0]
    }

    /// Where www.v2ex.com/signin redirects to. Going there directly saves a round trip and a second human check.
    public static var signInURL: URL {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["X2VE_HOST"] { return URL(string: test + "/signin")! }
        #endif
        return URL(string: "https://edge.v2ex.com/signin")!
    }

    private let session: URLSession
    private let folder: URL

    public init() {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["Accept-Language": "zh-CN,zh;q=0.9"]
        session = URLSession(configuration: config)
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "pages")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: Reading

    public func topics(_ feed: Feed, page: Int = 1) async throws -> TopicPage {
        let path = feed.path(page: page)
        let data = try await load(path)
        let result = try PageParser.topics(String(decoding: data, as: UTF8.self))
        store(data, for: path)
        return result
    }

    public func cachedTopics(_ feed: Feed) async -> TopicPage? {
        cached(feed.path(page: 1)).flatMap { try? PageParser.topics(String(decoding: $0, as: UTF8.self)) }
    }

    public func topic(_ id: Int, page: Int = 1) async throws -> TopicDetail {
        let path = "/t/\(id)?p=\(page)"
        let data = try await load(path)
        let result = try PageParser.topic(String(decoding: data, as: UTF8.self), id: id)
        store(data, for: path)
        return result
    }

    public func cachedTopic(_ id: Int) async -> TopicDetail? {
        cached("/t/\(id)?p=1").flatMap { try? PageParser.topic(String(decoding: $0, as: UTF8.self), id: id) }
    }

    /// Nodes rarely change, so refresh them once a week.
    public func nodes() async throws -> [NodeInfo] {
        let path = "/api/nodes/list.json?fields=name,title,topics,aliases&sort_by=topics&reverse=1"
        if let data = cached(path, maxAge: 7 * 86400), let nodes = try? JSONDecoder().decode([NodeInfo].self, from: data) {
            return nodes
        }
        let data = try await load(path)
        guard let nodes = try? JSONDecoder().decode([NodeInfo].self, from: data) else { throw V2EXError.unreadable }
        store(data, for: path)
        return nodes
    }

    public func member(_ name: String) async throws -> Member {
        let path = "/member/\(Self.escape(name))"
        let data = try await load(path)
        let result = try PageParser.member(String(decoding: data, as: UTF8.self))
        store(data, for: path)
        return result
    }

    public func cachedMember(_ name: String) async -> Member? {
        cached("/member/\(Self.escape(name))").flatMap { try? PageParser.member(String(decoding: $0, as: UTF8.self)) }
    }

    public func memberReplies(_ name: String, page: Int = 1) async throws -> MemberReplyPage {
        try PageParser.memberReplies(await html("/member/\(Self.escape(name))/replies?p=\(page)"))
    }

    public func notifications(page: Int = 1) async throws -> NotificationPage {
        try PageParser.notifications(await html("/notifications?p=\(page)"))
    }

    // MARK: Session

    /// Finds the host that accepts the current cookies and keeps using it. nil if none does.
    /// Tries the host the user ended up on first.
    public func findAccount(near landing: URL? = nil) async throws -> Account? {
        let near = Self.hosts.filter { URL(string: $0)?.host() == landing?.host() }
        for host in near + Self.hosts.filter({ !near.contains($0) }) {
            UserDefaults.standard.set(host, forKey: Self.originKey)
            if let account = try PageParser.account(await html("/?tab=all")) { return account }
        }
        UserDefaults.standard.removeObject(forKey: Self.originKey)
        return nil
    }

    /// Ends the session on the site if it can be reached; the local cookies are removed either way.
    public func signOut() async {
        if let once = try? await once() { _ = try? await html("/signout?once=\(once)") }
        forgetSession()
    }

    public func forgetSession() {
        let storage = HTTPCookieStorage.shared
        let hosts = (Self.hosts + [Self.origin]).compactMap { URL(string: $0)?.host() }
        for cookie in storage.cookies ?? [] {
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if domain == "v2ex.com" || domain.hasSuffix(".v2ex.com") || hosts.contains(domain) { storage.deleteCookie(cookie) }
        }
        UserDefaults.standard.removeObject(forKey: Self.originKey)
        clearCache()
    }

    // MARK: Actions
    // None of these is ever repeated automatically: they post publicly or spend coins.

    /// Every action needs a fresh one-time token; the site replaces it often.
    private func once() async throws -> String {
        let text = try await html("/poll_once").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.allSatisfy(\.isNumber) else { throw V2EXError.loginRequired }
        return text
    }

    public func thank(topic id: Int) async throws { try await thank("topic/\(id)") }
    public func thank(reply id: Int) async throws { try await thank("reply/\(id)") }

    private func thank(_ target: String) async throws {
        struct Answer: Decodable { let success: Bool; let message: String? }
        let once = try await once()
        let data = try await load("/thank/\(target)?once=\(once)", form: [:])
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw V2EXError.uncertain }
        if !answer.success { throw V2EXError.rejected(answer.message ?? "") }
    }

    /// Returns the state the site reports afterwards.
    public func setFavorite(_ favorite: Bool, topic id: Int) async throws -> Bool {
        let page = try await signedInPage("/t/\(id)")
        guard let action = PageParser.action(favorite ? "favorite" : "unfavorite", topic: id, in: page) else {
            // Already in the wanted state, for example changed on the website.
            if PageParser.action(favorite ? "unfavorite" : "favorite", topic: id, in: page) != nil { return favorite }
            throw V2EXError.unreadable
        }
        _ = try await load(action)
        let after = try await signedInPage("/t/\(id)")
        return PageParser.action("unfavorite", topic: id, in: after) != nil
    }

    /// The signed-in user's favorite nodes.
    public func favoriteNodes() async throws -> [NodeRef] { try PageParser.favoriteNodes(await signedInPage("/my/nodes")) }

    /// Returns the state the site reports afterwards.
    public func setFavorite(_ favorite: Bool, node: NodeRef) async throws -> Bool {
        let path = "/go/\(Self.escape(node.name))"
        let page = try await signedInPage(path)
        guard let action = PageParser.nodeAction(favorite ? "favorite" : "unfavorite", in: page) else {
            if PageParser.nodeAction(favorite ? "unfavorite" : "favorite", in: page) != nil { return favorite }
            throw V2EXError.unreadable
        }
        _ = try await load(action)
        return PageParser.nodeAction("unfavorite", in: try await signedInPage(path)) != nil
    }

    public func daily() async throws -> DailyReward { try PageParser.daily(await signedInPage("/mission/daily")) }

    /// Collects today's coins, unless that was already done elsewhere.
    public func claimDaily() async throws -> DailyReward {
        let before = try await daily()
        guard let claim = before.claim else { return before }
        _ = try await load(claim)
        let after = try await daily()
        guard after.isClaimed else { throw V2EXError.uncertain }
        return after
    }

    public static let dailyPath = "/mission/daily"

    /// Reads the reward from the site's page as a web view got it. nil if this is some other page, such as a human check.
    public static func dailyReward(in html: String) -> DailyReward? {
        html.contains("/signout") ? try? PageParser.daily(html) : nil
    }

    public func report(topic id: Int) async throws {
        guard let action = PageParser.action("report", topic: id, in: try await signedInPage("/t/\(id)")) else { throw V2EXError.unreadable }
        _ = try await load(action)
    }

    /// Answers the topic, one reply, or several people at once.
    public func reply(_ text: String, topic id: Int, to people: [Reply] = []) async throws {
        let page = try await signedInPage("/t/\(id)")
        guard var form = try PageParser.replyForm(page, topic: id) else {
            throw PageParser.problem(page).map(V2EXError.rejected) ?? V2EXError.unreadable
        }
        let linked = form["reply_parent_id"] != nil
        // No one reply stands for several people, so the site leaves the parent empty then.
        if linked, !people.isEmpty { form["reply_parent_id"] = people.count == 1 ? String(people[0].id) : "" }
        form["content"] = Self.content(text, to: people, linked: linked)
        // The site's own page asks for JSON, which says clearly whether the reply was accepted.
        struct Answer: Decodable { let success: Bool; let message: String? }
        let data = try await load("/t/\(id)", form: form, accept: "application/json")
        if let answer = try? JSONDecoder().decode(Answer.self, from: data) {
            if !answer.success { throw V2EXError.rejected(answer.message ?? "") }
            return
        }
        let result = String(decoding: data, as: UTF8.self)
        if let problem = PageParser.problem(result) { throw V2EXError.rejected(problem) }
    }

    /// With a real parent the name is enough; otherwise the floor number tells readers which reply is meant.
    /// Several people are only named, as on the site.
    static func content(_ text: String, to people: [Reply], linked: Bool) -> String {
        guard let first = people.first else { return text }
        let mention = people.map { "@\($0.author)" }.joined(separator: " ") + (linked || people.count > 1 ? "" : " #\(first.floor)")
        // Lists and the like only work at the start of a line.
        return mention + (MarkdownEditing.startsWithBlock(text) ? "\n\n" : " ") + text
    }

    /// Limits of the site's own page, which counts UTF-16 units.
    public static let titleLimit = 120, contentLimit = 20_000

    /// Posts a new topic and returns its number.
    public func createTopic(title: String, content: String, node: NodeRef) async throws -> Int {
        let page = try await signedInPage("/write?node=\(Self.escape(node.name))")
        let known = try PageParser.topicForm(page)
        // Without a form the page says why this user cannot post.
        if known == nil, let problem = PageParser.problem(page) { throw V2EXError.rejected(problem) }
        var form = known ?? [:]
        form["title"] = title
        form["content"] = content
        form["node_name"] = node.name
        form["syntax"] = "markdown"
        form["once"] = try await once()
        let (data, landed) = try await fetch("/write", form: form)
        if let id = PageParser.topicID(landed) { return id }
        throw PageParser.problem(String(decoding: data, as: UTF8.self)).map(V2EXError.rejected) ?? V2EXError.uncertain
    }

    public func previewTopic(_ text: String) async throws -> [Block] { try await preview(["md": text, "topic_content": "1"]) }

    /// The reply as the site would show it, from the same renderer its own preview uses. `linked` says whether the topic's form takes a parent.
    public func previewReply(_ text: String, to people: [Reply], linked: Bool) async throws -> [Block] {
        try await preview(["text": Self.content(text, to: people, linked: linked), "reply": "1", "topic_content": "1"])
    }

    private func preview(_ form: [String: String]) async throws -> [Block] {
        do {
            return try PageParser.preview(String(decoding: try await load("/preview/markdown", form: form, accept: "text/html"), as: UTF8.self))
        } catch V2EXError.uncertain { throw V2EXError.offline }  // Nothing was posted
    }

    private func signedInPage(_ path: String) async throws -> String {
        let page = try await html(path)
        guard page.contains("/signout") else { throw V2EXError.loginRequired }
        return page
    }

    // MARK: Requests

    private func html(_ path: String) async throws -> String { String(decoding: try await load(path), as: UTF8.self) }

    /// Sends a POST when there is a form. `accept` marks a request the site's own scripts would make.
    private func load(_ path: String, form: [String: String]? = nil, accept: String? = nil) async throws -> Data {
        try await fetch(path, form: form, accept: accept).data
    }

    /// Also returns the path the request ended up on.
    private func fetch(_ path: String, form: [String: String]? = nil, accept: String? = nil) async throws -> (data: Data, landed: String) {
        let origin = Self.origin
        var request = URLRequest(url: URL(string: origin + path)!)
        if let form {
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue(origin, forHTTPHeaderField: "Origin")
            request.setValue(origin + (path.components(separatedBy: "?").first ?? path), forHTTPHeaderField: "Referer")
            request.httpBody = Data(form.map { Self.escape($0.key) + "=" + Self.escape($0.value) }.joined(separator: "&").utf8)
        }
        if let accept {
            request.setValue(accept, forHTTPHeaderField: "Accept")
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        }
        let started = Date()
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            let neverSent: Set<URLError.Code> = [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed]
            throw form == nil || neverSent.contains(error.code) ? V2EXError.offline : .uncertain
        }
        let landed = response.url?.path() ?? ""
        // The new topic exists from here on, even if its page does not load.
        if form != nil, path == "/write", PageParser.topicID(landed) != nil { return (data, landed) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "cf-mitigated") == "challenge" { throw V2EXError.challenged }
        switch status {
        case 200: break
        case 404: throw V2EXError.notFound
        case 403, 429: throw V2EXError.rateLimited
        default: throw V2EXError.server(status)
        }
        if let page = PageStatus(html: String(decoding: data, as: UTF8.self), requested: started) {
            NotificationCenter.default.post(name: PageStatus.notification, object: page)
        }
        if landed.hasPrefix("/signin") || landed.hasPrefix("/2fa") { throw V2EXError.loginRequired }
        // Content that does not exist redirects home. Actions may end up there too.
        let isContent = path.hasPrefix("/t/") || path.hasPrefix("/go/")
        if landed.isEmpty || landed == "/", isContent { throw form == nil ? V2EXError.notFound : .uncertain }
        return (data, landed)
    }

    private static func escape(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        // Forms use CRLF line breaks. alphanumerics includes non-ASCII letters, which must be encoded too.
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
            .addingPercentEncoding(withAllowedCharacters: allowed.intersection(CharacterSet(charactersIn: "\u{21}"..."\u{7E}"))) ?? ""
    }

    // MARK: Disk cache

    private func file(for path: String) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: digest)
    }

    private func store(_ data: Data, for path: String) {
        try? data.write(to: file(for: path), options: .atomic)
    }

    private func cached(_ path: String, maxAge: TimeInterval = .infinity) -> Data? {
        let url = file(for: path)
        guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              Date().timeIntervalSince(modified) < maxAge else { return nil }
        return try? Data(contentsOf: url)
    }

    public func clearCache() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
}
