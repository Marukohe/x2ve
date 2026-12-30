import Foundation
import SwiftSoup

public enum PageParser {
    public static func topics(_ html: String) throws -> TopicPage {
        let doc = try SwiftSoup.parse(html)
        let cells = try doc.select("#Main .cell.item, #TopicsNode > .cell")
        // The last one is a member's list, which can be empty or hidden.
        let isList = try !cells.isEmpty() || doc.select("#TopicsNode, #Tabs, #Main .box > .header a[href^=/member/]").first() != nil
        guard isList else { throw V2EXError.unreadable }
        if cells.isEmpty(), try doc.select("#Main img[src*=/lock]").first() != nil { throw V2EXError.hidden }
        let topics = try cells.array().compactMap { cell -> TopicSummary? in
            guard let link = try cell.select("a.topic-link").first(),
                  let id = number(after: "/t/", in: try link.attr("href")) else { return nil }
            let nodeLink = try cell.select(".topic_info a.node").first()
            return TopicSummary(
                id: id,
                title: try link.text(),
                author: try cell.select(".topic_info strong a").first()?.text() ?? "",
                avatar: try avatar(in: cell),
                node: try nodeLink.flatMap(node),
                replies: try cell.select("a[class^=count_]").first().flatMap { Int(try $0.text()) } ?? 0,
                lastActive: try date(in: cell.select(".topic_info span[title]").first()))
        }
        return TopicPage(topics: topics, pageCount: try pageCount(doc))
    }

    public static func topic(_ html: String, id: Int) throws -> TopicDetail {
        let doc = try SwiftSoup.parse(html)
        guard let header = try doc.select("#Main .box > .header").first(),
              let title = try header.select("h1").first() else { throw V2EXError.unreadable }
        let info = try header.select("small.gray").first()

        let content = try doc.select("#Main .topic_content").array().first { element in
            !element.parents().array().contains { $0.hasClass("subtle") }
        }
        let supplements = try doc.select("#Main .subtle").array().map { element in
            Supplement(date: try date(in: element.select("span[title]").first()),
                       content: try element.select(".topic_content").first().map(RichParser.parse) ?? [])
        }
        let replies = try doc.select("div[id^=r_]").array().filter { element in
            !element.parents().array().contains { $0.hasClass("reply-quote") || $0.tagName() == "template" }
        }.compactMap(reply)
        let countText = try doc.select("#topic-replies .cell > span.gray").first()?.text() ?? ""
        return TopicDetail(
            id: id,
            title: try title.text(),
            node: try header.select("a[href^=/go/]").first().flatMap(node),
            author: try info?.select("a[href^=/member/]").first()?.text() ?? "",
            avatar: try avatar(in: header),
            date: try date(in: info?.select("span[title]").first()),
            content: content.map(RichParser.parse) ?? [],
            supplements: supplements,
            replyCount: Int(countText.prefix(while: \.isNumber)) ?? replies.count,
            replies: replies,
            pageCount: try pageCount(doc),
            access: html.contains("/signout") ? TopicAccess(
                favorited: action("unfavorite", topic: id, in: html) != nil,
                thanked: try doc.select(".topic_thanked").first() != nil,
                canReport: action("report", topic: id, in: html) != nil,
                linksReplies: try replyForm(in: doc, topic: id)?["reply_parent_id"] != nil) : nil)
    }

    /// Signed-in users can choose layouts that nest replies or quote the parent inside a reply. Reads only the reply itself.
    private static func reply(_ cell: Element) throws -> Reply? {
        var element = cell
        var parent = Int(try cell.attr("data-parent-id"))
        let extras = "[id^=r_], .reply-group, .reply-answered, template"
        let quotes = ".reply-strip, .reply-quote, .reply-to, .reply-chip"
        if try cell.select(extras + ", " + quotes).array().contains(where: { $0 !== cell }), let own = cell.copy() as? Element {
            try own.select(extras).array().filter { $0 !== own }.forEach { try $0.remove() }
            if parent == nil, let link = try own.select(quotes).select("a[href*=#r_]").first() {
                parent = number(after: "#r_", in: String(try link.attr("href").drop { $0 != "#" }))
            }
            try own.select(quotes).remove()
            element = own
        }
        guard let id = Int(element.id().dropFirst(2)),
              let floor = Int(try element.select("span.no").first()?.text() ?? ""),
              let body = try element.select(".reply_content").first() else { return nil }
        let heart = try element.select("img[src*=heart_]").first()?.parent()
        return Reply(
            id: id,
            floor: floor,
            author: try element.select("strong a[href^=/member/]").first()?.text() ?? "",
            avatar: try avatar(in: element),
            isOP: try element.select(".badge.op").first() != nil,
            date: try date(in: element.select("span.ago").first()),
            thanks: Int(try heart?.text().trimmingCharacters(in: .whitespaces) ?? "") ?? 0,
            content: RichParser.parse(body),
            parentID: parent == 0 ? nil : parent,
            thanked: try element.select(".thanked").first() != nil ? true : nil)
    }

    static func node(_ link: Element) throws -> NodeRef? {
        let href = try link.attr("href")
        guard href.hasPrefix("/go/") else { return nil }
        return NodeRef(name: String(href.dropFirst(4)), title: try link.text())
    }

    static func avatar(in element: Element) throws -> URL? {
        guard let src = try element.select("img.avatar").first()?.attr("src") else { return nil }
        // Lists and replies link small avatars; switch to the large ones so they look sharp.
        return URL(string: RichParser.absolute(src)
            .replacingOccurrences(of: "_normal.png", with: "_large.png")
            .replacingOccurrences(of: "?s=48&", with: "?s=96&"))
    }

    static func pageCount(_ doc: Document) throws -> Int {
        Int(try doc.select("input.page_input").first()?.attr("max") ?? "") ?? 1
    }

    static func number(after prefix: String, in href: String) -> Int? {
        guard href.hasPrefix(prefix) else { return nil }
        return Int(href.dropFirst(prefix.count).prefix(while: \.isNumber))
    }

    static func date(in element: Element?) throws -> Date? {
        try element.flatMap { date(try $0.attr("title")) }
    }

    static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter.date(from: text)
    }
}
