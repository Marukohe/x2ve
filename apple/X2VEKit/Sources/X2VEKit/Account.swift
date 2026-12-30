import Foundation
import SwiftSoup

public struct Account: Codable, Equatable, Sendable {
    public let username: String
    public let avatar: URL?
    public init(username: String, avatar: URL?) { self.username = username; self.avatar = avatar }
}

/// What any loaded page says about the session. Posted for every page read from the network.
public struct PageStatus: Sendable {
    public static let notification = Notification.Name("X2VEPageStatus")
    public let signedIn: Bool
    public let unread: Int?
    /// When the request started, so that answers from before a sign-in or sign-out can be ignored.
    public let requested: Date

    init?(html: String, requested: Date) {
        if html.contains("/signout") { signedIn = true }
        else if html.contains("/signin\"") { signedIn = false }
        else { return nil }
        unread = html.firstMatch(of: #/href="\/notifications"[^>]*>(?:\s|<[^>]+>)*(\d+)/#).flatMap { Int($0.1) }
        self.requested = requested
    }
}

/// What the signed-in user has done with a topic. Missing when signed out.
public struct TopicAccess: Encodable, Equatable, Sendable {
    public var favorited: Bool
    public var thanked: Bool
    public let canReport: Bool
    /// Whether a reply can name the one it answers. Otherwise it has to start with the floor.
    public let linksReplies: Bool
}

public struct AccountNotification: Encodable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Encodable, Sendable { case reply, mention, thank, favorite, other }
    public let id: Int
    public let kind: Kind
    public let author: String
    public let avatar: URL?
    public let topicID: Int?
    public let topicTitle: String
    public let date: Date?
    /// The site's own wording of the time, for when there is no absolute date.
    public let ago: String
    public let content: [Block]
}

public struct NotificationPage: Encodable, Equatable, Sendable {
    public let items: [AccountNotification]
    public let pageCount: Int
}

extension PageParser {
    /// nil when the page was served to a signed-out visitor.
    public static func account(_ html: String) throws -> Account? {
        guard html.contains("/signout") else { return nil }
        let doc = try SwiftSoup.parse(html)
        guard let link = try doc.select("#Top a[href^=/member/], #Rightbar a[href^=/member/]").first() else { throw V2EXError.unreadable }
        let username = String(try link.attr("href").dropFirst("/member/".count))
        let avatar = try doc.select("#Rightbar img.avatar, #Top img.avatar").first()?.attr("src")
        return Account(username: username, avatar: avatar.flatMap { URL(string: RichParser.absolute($0)) })
    }

    public static func notifications(_ html: String) throws -> NotificationPage {
        let doc = try SwiftSoup.parse(html)
        guard let list = try doc.select("#notifications").first() else { throw V2EXError.unreadable }
        let items = try list.select("[id^=n_]").array().compactMap { cell -> AccountNotification? in
            guard let id = Int(cell.id().dropFirst(2)) else { return nil }
            let payload = try cell.select(".payload").first()
            let topic = try cell.select("a[href^=/t/]").first()
            let author = try cell.select("a[href^=/member/]").first()
            let time = try cell.select(".snow").first()
            // The wording depends on the account's language setting. Leave out the title and quote, which could contain any word.
            let words = (cell.copy() as? Element) ?? cell
            try words.select(".payload, a").remove()
            let wording = try words.text().lowercased()
            return AccountNotification(
                id: id,
                kind: kind(of: wording),
                author: try author.map { String(try $0.attr("href").dropFirst("/member/".count)) } ?? "",
                avatar: try avatar(in: cell),
                topicID: try topic.flatMap { number(after: "/t/", in: try $0.attr("href")) },
                topicTitle: try topic?.text() ?? "",
                date: try date(in: cell.select("span[title]").first()),
                ago: try time?.text() ?? "",
                content: payload.map(RichParser.parse) ?? [])
        }
        return NotificationPage(items: items, pageCount: try pageCount(doc))
    }

    private static func kind(of wording: String) -> AccountNotification.Kind {
        let words: [(AccountNotification.Kind, [String])] = [
            (.thank, ["感谢", "感謝", "thank"]), (.favorite, ["收藏", "favorit", "bookmark"]),
            (.mention, ["提到", "mention"]), (.reply, ["回复", "回覆", "repl"])
        ]
        return words.first { $0.1.contains(where: wording.contains) }?.0 ?? .other
    }

    /// Finds an action's address, such as /favorite/topic/1?once=2, wherever the page puts it.
    static func action(_ name: String, topic: Int, in html: String) -> String? {
        guard let pattern = try? Regex("/\(name)/topic/\(topic)\\?(?:once|t|token)=[A-Za-z0-9]+"),
              let match = html.firstMatch(of: pattern) else { return nil }
        return String(html[match.range])
    }

    /// The reply form with the values the site filled in; nil if replying is not possible.
    static func replyForm(_ html: String, topic: Int) throws -> [String: String]? {
        try replyForm(in: SwiftSoup.parse(html), topic: topic)
    }

    static func replyForm(in doc: Document, topic: Int) throws -> [String: String]? {
        guard let form = try doc.select("form[action^=/t/\(topic)]").array().first(where: {
            try !$0.select("textarea[name=content]").isEmpty()
        }) else { return nil }
        return try fields(of: form)
    }

    /// The form for a new topic, likewise.
    static func topicForm(_ html: String) throws -> [String: String]? {
        try SwiftSoup.parse(html).select("form").array().first { try !$0.select("[name=title]").isEmpty() }.map(fields)
    }

    /// The topic's number in a path such as /t/123.
    static func topicID(_ path: String) -> Int? { path.wholeMatch(of: #/\/t\/(\d+)/#).flatMap { Int($0.1) } }

    private static func fields(of form: Element) throws -> [String: String] {
        var fields: [String: String] = [:]
        for input in try form.select("input[name]").array() where !["submit", "button", "file"].contains(try input.attr("type").lowercased()) {
            let isChoice = ["checkbox", "radio"].contains(try input.attr("type").lowercased())
            if !isChoice || input.hasAttr("checked") { fields[try input.attr("name")] = try input.attr("value") }
        }
        for select in try form.select("select[name]").array() {
            let option = try select.select("option[selected]").first() ?? select.select("option").first()
            fields[try select.attr("name")] = try option?.attr("value")
        }
        return fields
    }

    /// A rendered preview. The site answers with one gray line when it refuses, for example if the text is too long.
    static func preview(_ html: String) throws -> [Block] {
        let doc = try SwiftSoup.parse("<div class=\"reply_content\"><div class=\"markdown_body\">" + html + "</div></div>")
        guard let body = try doc.select(".reply_content").first() else { throw V2EXError.unreadable }
        if let box = body.children().first(), box.children().count == 1, let note = box.children().first(), note.tagName() == "span", note.hasClass("gray") {
            throw V2EXError.rejected(try note.text())
        }
        return RichParser.parse(body)
    }

    /// The site's own error message on a page, if there is one.
    static func problem(_ html: String) -> String? {
        guard html.contains("problem"), let doc = try? SwiftSoup.parse(html),
              let box = try? doc.select("#Main .problem, .box > .problem").first() else { return nil }
        let lines = (try? box.select("li").array().map { try $0.text() }) ?? []
        let text = lines.isEmpty ? (try? box.text()) ?? "" : lines.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }
}
