package com.marukohe.x2ve.core

import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import org.jsoup.nodes.Element
import java.net.URI
import java.time.Instant
import java.time.OffsetDateTime
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException

/** Reads V2EX pages. spec/fixtures has samples and the results every platform must agree on. */
object PageParser {
    fun topics(html: String): TopicPage {
        val doc = Jsoup.parse(html)
        val cells = doc.select("#Main .cell.item, #TopicsNode > .cell")
        // The last one is a member's list, which can be empty or hidden.
        if (cells.isEmpty() && doc.selectFirst("#TopicsNode, #Tabs, #Main .box > .header a[href^=/member/]") == null) throw V2EXError.Unreadable()
        if (cells.isEmpty() && doc.selectFirst("#Main img[src*=/lock]") != null) throw V2EXError.Hidden()
        val topics = cells.mapNotNull { cell ->
            val link = cell.selectFirst("a.topic-link") ?: return@mapNotNull null
            TopicSummary(
                id = number("/t/", link.attr("href")) ?: return@mapNotNull null,
                title = link.text(),
                author = cell.selectFirst(".topic_info strong a")?.text().orEmpty(),
                avatar = avatar(cell),
                node = cell.selectFirst(".topic_info a.node")?.let(::node),
                replies = cell.selectFirst("a[class^=count_]")?.text()?.toIntOrNull() ?: 0,
                lastActive = date(cell.selectFirst(".topic_info span[title]")),
            )
        }
        if (topics.isEmpty() && cells.isNotEmpty()) throw V2EXError.Unreadable()
        return TopicPage(topics, pageCount(doc))
    }

    fun topic(html: String, id: Int): TopicDetail {
        val doc = Jsoup.parse(html)
        val header = doc.selectFirst("#Main .box > .header") ?: throw V2EXError.Unreadable()
        val title = header.selectFirst("h1") ?: throw V2EXError.Unreadable()
        val info = header.selectFirst("small.gray")
        val replies = doc.select("div[id^=r_]")
            .filter { cell -> cell.parents().none { it.hasClass("reply-quote") || it.normalName() == "template" } }
            .mapNotNull(::reply)
        val count = doc.selectFirst("#topic-replies .cell > span.gray")?.text().orEmpty().takeWhile(Char::isDigit).toIntOrNull()
        return TopicDetail(
            id = id,
            title = title.text(),
            node = header.selectFirst("a[href^=/go/]")?.let(::node),
            author = info?.selectFirst("a[href^=/member/]")?.text().orEmpty(),
            avatar = avatar(header),
            date = date(info?.selectFirst("span[title]")),
            content = doc.select("#Main .topic_content").firstOrNull { body -> body.parents().none { it.hasClass("subtle") } }
                ?.let(RichParser::parse).orEmpty(),
            supplements = doc.select("#Main .subtle").map {
                Supplement(date(it.selectFirst("span[title]")), it.selectFirst(".topic_content")?.let(RichParser::parse).orEmpty())
            },
            replyCount = count ?: replies.size,
            replies = replies,
            pageCount = pageCount(doc),
            access = if ("/signout" !in html) null else TopicAccess(
                favorited = action("unfavorite", id, html) != null,
                thanked = doc.selectFirst(".topic_thanked") != null,
                canReport = action("report", id, html) != null,
                linksReplies = "reply_parent_id" in replyForm(doc, id).orEmpty(),
            ),
        )
    }

    /** Signed-in users can choose layouts that nest replies or quote the parent inside a reply. Reads only the reply itself. */
    private fun reply(cell: Element): Reply? {
        var element = cell
        var parent = cell.attr("data-parent-id").toIntOrNull()
        val extras = "[id^=r_], .reply-group, .reply-answered, template"
        val quotes = ".reply-strip, .reply-quote, .reply-to, .reply-chip"
        if (cell.select("$extras, $quotes").any { it !== cell }) {
            element = cell.clone()
            element.select(extras).filter { it !== element }.forEach(Element::remove)
            if (parent == null) {
                parent = element.select(quotes).select("a[href*=#r_]").firstOrNull()?.let { number("#r_", "#" + it.attr("href").substringAfter('#')) }
            }
            element.select(quotes).remove()
        }
        return Reply(
            id = element.id().drop(2).toIntOrNull() ?: return null,
            floor = element.selectFirst("span.no")?.text()?.toIntOrNull() ?: return null,
            author = element.selectFirst("strong a[href^=/member/]")?.text().orEmpty(),
            avatar = avatar(element),
            isOP = element.selectFirst(".badge.op") != null,
            date = date(element.selectFirst("span.ago")),
            thanks = element.selectFirst("img[src*=heart_]")?.parent()?.text()?.trim()?.toIntOrNull() ?: 0,
            content = RichParser.parse(element.selectFirst(".reply_content") ?: return null),
            parentID = parent.takeIf { it != 0 },
            thanked = element.selectFirst(".thanked") != null,
        )
    }

    fun member(html: String): Member {
        val doc = Jsoup.parse(html)
        val title = doc.selectFirst("#Main h1") ?: throw V2EXError.Unreadable()
        val box = title.parents().firstOrNull { it.hasClass("box") } ?: throw V2EXError.Unreadable()
        val info = title.parent() ?: throw V2EXError.Unreadable()
        val facts = info.children().select("span.gray").firstOrNull()?.text().orEmpty()
        val work = info.children().firstOrNull { it.normalName() == "span" && it.text().startsWith("🏢") }
        val bio = box.children().firstOrNull { it.classNames() == setOf("cell") && it.selectFirst("table") == null }
        return Member(
            name = title.text(),
            avatar = avatar(box),
            number = Regex("(?:#|第 ?)(\\d+)").find(facts)?.groupValues?.get(1)?.toIntOrNull(),
            joined = Regex("\\d{4}-\\d\\d-\\d\\d \\d\\d:\\d\\d:\\d\\d [+-]\\d\\d:\\d\\d").find(facts)?.let { date(it.value) },
            isModerator = info.selectFirst(".badge.mod") != null,
            isPro = info.selectFirst(".badge.pro") != null,
            tagline = info.selectFirst(".bigger")?.text().orEmpty(),
            work = work?.text()?.removePrefix("🏢")?.trim().orEmpty(),
            links = box.select(".widgets a.social_label").mapNotNull { link ->
                val url = RichParser.absolute(link.attr("href"))
                if (!url.startsWith("http://") && !url.startsWith("https://")) return@mapNotNull null
                MemberLink(link.selectFirst("img")?.attr("alt").orEmpty(), link.text().trim(), url)
            },
            bio = bio?.let(RichParser::parse).orEmpty(),
        )
    }

    fun memberReplies(html: String): MemberReplyPage {
        val doc = Jsoup.parse(html)
        val header = doc.selectFirst("#Main .box > .header") ?: throw V2EXError.Unreadable()
        val replies = doc.select("#Main .dock_area").mapNotNull { cell ->
            val topic = cell.selectFirst("a[href^=/t/]") ?: return@mapNotNull null
            val body = cell.nextElementSibling()?.selectFirst(".reply_content") ?: return@mapNotNull null
            val ago = cell.selectFirst(".fade")?.text().orEmpty()
            MemberReply(
                topicID = number("/t/", topic.attr("href")) ?: return@mapNotNull null, topicTitle = topic.text(),
                node = cell.selectFirst("a[href^=/go/]")?.let(::node), ago = ago, age = age(ago), content = RichParser.parse(body),
            )
        }
        return MemberReplyPage(replies, header.selectFirst("strong")?.text()?.toIntOrNull() ?: replies.size, pageCount(doc))
    }

    /** Reads "1 小时 4 分钟前" or "1 hour 4 minutes ago". */
    internal fun age(text: String): Int? {
        val words = text.lowercase()
        if ("刚" in words || "just now" in words) return 0
        val parts = Regex("(\\d+)\\s*(\\p{IsHan}+|[a-z]+)").findAll(words).mapNotNull { match ->
            val unit = units.firstOrNull { match.groupValues[2].startsWith(it.first) } ?: return@mapNotNull null
            match.groupValues[1].toIntOrNull()?.times(unit.second)
        }.toList()
        return if (parts.isEmpty()) null else parts.sum()
    }

    private val units = listOf(
        "天" to 86400, "day" to 86400, "小时" to 3600, "小時" to 3600, "hour" to 3600, "分" to 60, "minute" to 60, "秒" to 1, "second" to 1,
    )

    /** null when the page was served to a signed-out visitor. */
    fun account(html: String): Account? {
        if ("/signout" !in html) return null
        val doc = Jsoup.parse(html)
        val link = doc.selectFirst("#Top a[href^=/member/], #Rightbar a[href^=/member/]") ?: throw V2EXError.Unreadable()
        val avatar = doc.selectFirst("#Rightbar img.avatar, #Top img.avatar")?.attr("src")
        return Account(link.attr("href").removePrefix("/member/"), avatar?.let(RichParser::absolute))
    }

    internal fun status(html: String, requested: Long): PageStatus? {
        val signedIn = "/signout" in html
        if (!signedIn && "/signin\"" !in html) return null
        val unread = Regex("href=\"/notifications\"[^>]*>(?:\\s|<[^>]+>)*(\\d+)").find(html)?.groupValues?.get(1)?.toIntOrNull()
        return PageStatus(signedIn, unread, requested)
    }

    fun notifications(html: String): NotificationPage {
        val doc = Jsoup.parse(html)
        val list = doc.selectFirst("#notifications") ?: throw V2EXError.Unreadable()
        val items = list.select("[id^=n_]").mapNotNull { cell ->
            val topic = cell.selectFirst("a[href^=/t/]")
            // The wording depends on the account's language setting. Leave out the title and quote, which could contain any word.
            val words = cell.clone().apply { select(".payload, a").remove() }.text().lowercase()
            AccountNotification(
                id = cell.id().drop(2).toIntOrNull() ?: return@mapNotNull null,
                kind = kinds.firstOrNull { (_, marks) -> marks.any { it in words } }?.first ?: AccountNotification.Kind.Other,
                author = cell.selectFirst("a[href^=/member/]")?.attr("href")?.removePrefix("/member/").orEmpty(),
                avatar = avatar(cell),
                topicID = topic?.let { number("/t/", it.attr("href")) },
                topicTitle = topic?.text().orEmpty(),
                date = date(cell.selectFirst("span[title]")),
                ago = cell.selectFirst(".snow")?.text().orEmpty(),
                content = cell.selectFirst(".payload")?.let(RichParser::parse).orEmpty(),
            )
        }
        return NotificationPage(items, pageCount(doc))
    }

    private val kinds = listOf(
        AccountNotification.Kind.Thank to listOf("感谢", "感謝", "thank"), AccountNotification.Kind.Favorite to listOf("收藏", "favorit", "bookmark"),
        AccountNotification.Kind.Mention to listOf("提到", "mention"), AccountNotification.Kind.Reply to listOf("回复", "回覆", "repl"),
    )

    /** Finds an action's address, such as /favorite/topic/1?once=2, wherever the page puts it. */
    internal fun action(name: String, topic: Int, html: String): String? =
        Regex("/$name/topic/$topic\\?(?:once|t|token)=[A-Za-z0-9]+").find(html)?.value

    /** The reply form with the values the site filled in; null if replying is not possible. */
    internal fun replyForm(html: String, topic: Int) = replyForm(Jsoup.parse(html), topic)

    private fun replyForm(doc: Document, topic: Int): Map<String, String>? {
        val form = doc.select("form[action^=/t/$topic]").firstOrNull { it.selectFirst("textarea[name=content]") != null } ?: return null
        return fields(form)
    }

    /** The form for a new topic, likewise. */
    internal fun topicForm(html: String): Map<String, String>? =
        Jsoup.parse(html).select("form").firstOrNull { it.selectFirst("[name=title]") != null }?.let(::fields)

    /** The topic's number in a path such as /t/123. */
    internal fun topicID(path: String): Int? = Regex("/t/(\\d+)").matchEntire(path)?.groupValues?.get(1)?.toIntOrNull()

    private fun fields(form: Element): Map<String, String> {
        val fields = mutableMapOf<String, String>()
        for (input in form.select("input[name]")) {
            val type = input.attr("type").lowercase()
            if (type in setOf("submit", "button", "file")) continue
            if (type !in setOf("checkbox", "radio") || input.hasAttr("checked")) fields[input.attr("name")] = input.attr("value")
        }
        for (select in form.select("select[name]")) {
            val option = select.selectFirst("option[selected]") ?: select.selectFirst("option") ?: continue
            fields[select.attr("name")] = option.attr("value")
        }
        return fields
    }

    /** A rendered preview. The site answers with one gray line when it refuses, for example if the text is too long. */
    internal fun preview(html: String): List<Block> {
        val body = Jsoup.parse("<div class=\"reply_content\"><div class=\"markdown_body\">$html</div></div>").selectFirst(".reply_content")
            ?: throw V2EXError.Unreadable()
        val note = body.children().firstOrNull()?.children()?.singleOrNull()
        if (note != null && note.normalName() == "span" && note.hasClass("gray")) throw V2EXError.Rejected(note.text())
        return RichParser.parse(body)
    }

    /** The site's own error message on a page, if there is one. */
    internal fun problem(html: String): String? {
        if ("problem" !in html) return null
        val box = Jsoup.parse(html).selectFirst("#Main .problem, .box > .problem") ?: return null
        return box.select("li").joinToString("\n") { it.text() }.ifEmpty { box.text() }.ifEmpty { null }
    }

    private fun node(link: Element): NodeRef? =
        link.attr("href").takeIf { it.startsWith("/go/") }?.let { NodeRef(it.removePrefix("/go/"), link.text()) }

    // Lists and replies link small avatars; switch to the large ones so they look sharp.
    private fun avatar(element: Element): String? = element.selectFirst("img.avatar")?.attr("src")
        ?.let { RichParser.absolute(it).replace("_normal.png", "_large.png").replace("?s=48&", "?s=96&") }
        ?.takeIf { runCatching { URI(it) }.isSuccess }

    private fun pageCount(doc: Document) = doc.selectFirst("input.page_input")?.attr("max")?.toIntOrNull() ?: 1

    private fun number(prefix: String, href: String): Int? =
        if (href.startsWith(prefix)) href.drop(prefix.length).takeWhile(Char::isDigit).toIntOrNull() else null

    private fun date(element: Element?) = element?.let { date(it.attr("title")) }

    private val format = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss XXX")
    internal fun date(text: String): Instant? = try {
        OffsetDateTime.parse(text, format).toInstant()
    } catch (_: DateTimeParseException) { null }
}
