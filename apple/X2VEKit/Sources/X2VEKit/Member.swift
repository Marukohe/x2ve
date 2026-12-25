import Foundation
import SwiftSoup

public struct Member: Encodable, Equatable, Sendable {
    public struct Link: Encodable, Equatable, Sendable {
        /// The service, such as GitHub.
        public let title: String
        public let text: String
        public let url: URL
    }
    public let name: String
    public let avatar: URL?
    public let number: Int?
    public let joined: Date?
    public let isModerator: Bool
    public let isPro: Bool
    public let tagline: String
    /// Company and job title.
    public let work: String
    public let links: [Link]
    public let bio: [Block]
}

/// One of a member's replies, with the topic it belongs to. V2EX gives no id or floor for these.
public struct MemberReply: Encodable, Equatable, Sendable {
    public let topicID: Int
    public let topicTitle: String
    public let node: NodeRef?
    /// The site's wording, such as "3 天前", or a date.
    public let ago: String
    /// The same as seconds, when it can be read.
    public let age: Int?
    public let content: [Block]
}

public struct MemberReplyPage: Encodable, Equatable, Sendable {
    public let replies: [MemberReply]
    public let total: Int
    public let pageCount: Int
}

extension PageParser {
    public static func member(_ html: String) throws -> Member {
        let doc = try SwiftSoup.parse(html)
        guard let title = try doc.select("#Main h1").first(), let box = title.parents().array().first(where: { $0.hasClass("box") }),
              let info = title.parent() else { throw V2EXError.unreadable }
        let facts = try info.children().select("span.gray").first()?.text() ?? ""
        let work = try info.children().array().first { try $0.tagName() == "span" && $0.text().hasPrefix("🏢") }
        let bio = try box.children().array().first { try $0.classNames() == ["cell"] && $0.select("table").isEmpty() }
        return Member(
            name: try title.text(),
            avatar: try avatar(in: box),
            number: facts.firstMatch(of: #/(?:#|第 ?)(\d+)/#).flatMap { Int($0.1) },
            joined: facts.firstMatch(of: #/\d{4}-\d\d-\d\d \d\d:\d\d:\d\d [+-]\d\d:\d\d/#).flatMap { date(String($0.0)) },
            isModerator: try info.select(".badge.mod").first() != nil,
            isPro: try info.select(".badge.pro").first() != nil,
            tagline: try info.select(".bigger").first()?.text() ?? "",
            work: try work?.text().dropFirst().trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{A0}"))) ?? "",
            links: try box.select(".widgets a.social_label").array().compactMap { link in
                guard let url = URL(string: RichParser.absolute(try link.attr("href"))), ["http", "https"].contains(url.scheme) else { return nil }
                return Member.Link(title: try link.select("img").first()?.attr("alt") ?? "",
                                   text: try link.text().trimmingCharacters(in: CharacterSet(charactersIn: " \u{A0}")), url: url)
            },
            bio: bio.map(RichParser.parse) ?? [])
    }

    public static func memberReplies(_ html: String) throws -> MemberReplyPage {
        let doc = try SwiftSoup.parse(html)
        guard let header = try doc.select("#Main .box > .header").first() else { throw V2EXError.unreadable }
        let replies = try doc.select("#Main .dock_area").array().compactMap { cell -> MemberReply? in
            guard let topic = try cell.select("a[href^=/t/]").first(), let id = number(after: "/t/", in: try topic.attr("href")),
                  let body = try cell.nextElementSibling()?.select(".reply_content").first() else { return nil }
            let ago = try cell.select(".fade").first()?.text() ?? ""
            return MemberReply(topicID: id, topicTitle: try topic.text(), node: try cell.select("a[href^=/go/]").first().flatMap { try PageParser.node($0) },
                               ago: ago, age: age(ago), content: RichParser.parse(body))
        }
        let total = try header.select("strong").first()?.text() ?? ""
        return MemberReplyPage(replies: replies, total: Int(total) ?? replies.count, pageCount: try pageCount(doc))
    }

    /// Reads "1 小时 4 分钟前" or "1 hour 4 minutes ago".
    static func age(_ text: String) -> Int? {
        if text.contains("刚") || text.lowercased().contains("just now") { return 0 }
        let units: [(String, Int)] = [("天", 86400), ("day", 86400), ("小时", 3600), ("小時", 3600), ("hour", 3600), ("分", 60), ("minute", 60), ("秒", 1), ("second", 1)]
        let parts = text.lowercased().matches(of: #/(\d+)\s*(\p{Han}+|[a-z]+)/#).compactMap { match -> Int? in
            guard let unit = units.first(where: { match.2.hasPrefix($0.0) }), let count = Int(match.1) else { return nil }
            return count * unit.1
        }
        return parts.isEmpty ? nil : parts.reduce(0, +)
    }
}
