package com.marukohe.x2ve.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.io.File
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue

class CoreTest {
    private val fixtures = File(System.getProperty("fixtures"))
    private fun html(name: String) = fixtures.resolve("$name.html").readText()

    /** The shared form: absent values are left out, and so are span marks and thanks that are false. */
    private fun json(value: Any?): JsonElement = when (value) {
        null -> JsonNull
        is String -> JsonPrimitive(value)
        is Number -> JsonPrimitive(value)
        is Boolean -> JsonPrimitive(value)
        is Instant -> JsonPrimitive(value.toString())
        is List<*> -> JsonArray(value.map(::json))
        is Span -> entry("text" to value.text, "bold" to value.bold.orNull(), "italic" to value.italic.orNull(), "code" to value.code.orNull(),
            "strike" to value.strike.orNull(), "link" to value.link)
        is Block.Paragraph -> entry("type" to "paragraph", "spans" to value.spans)
        is Block.Heading -> entry("type" to "heading", "level" to value.level, "spans" to value.spans)
        is Block.Quote -> entry("type" to "quote", "blocks" to value.blocks)
        is Block.ListBlock -> entry("type" to "list", "ordered" to value.ordered, "items" to value.items)
        is Block.Code -> entry("type" to "code", "text" to value.text)
        is Block.Image -> entry("type" to "image", "url" to value.url, "link" to value.link)
        is Block.Table -> entry("type" to "table", "rows" to value.rows)
        Block.Divider -> entry("type" to "divider")
        is NodeRef -> entry("name" to value.name, "title" to value.title)
        is TopicPage -> entry("topics" to value.topics, "pageCount" to value.pageCount)
        is TopicSummary -> entry("id" to value.id, "title" to value.title, "author" to value.author, "avatar" to value.avatar, "node" to value.node,
            "replies" to value.replies, "lastActive" to value.lastActive)
        is Supplement -> entry("date" to value.date, "content" to value.content)
        is Reply -> entry("id" to value.id, "floor" to value.floor, "author" to value.author, "avatar" to value.avatar, "isOP" to value.isOP,
            "date" to value.date, "thanks" to value.thanks, "content" to value.content, "parentID" to value.parentID, "thanked" to value.thanked.orNull())
        is TopicDetail -> entry("id" to value.id, "title" to value.title, "node" to value.node, "author" to value.author, "avatar" to value.avatar,
            "date" to value.date, "content" to value.content, "supplements" to value.supplements, "replyCount" to value.replyCount,
            "replies" to value.replies, "pageCount" to value.pageCount)
        is MemberLink -> entry("title" to value.title, "text" to value.text, "url" to value.url)
        is Member -> entry("name" to value.name, "avatar" to value.avatar, "number" to value.number, "joined" to value.joined,
            "isModerator" to value.isModerator, "isPro" to value.isPro, "tagline" to value.tagline, "work" to value.work, "links" to value.links, "bio" to value.bio)
        is MemberReply -> entry("topicID" to value.topicID, "topicTitle" to value.topicTitle, "node" to value.node, "ago" to value.ago, "age" to value.age,
            "content" to value.content)
        is MemberReplyPage -> entry("replies" to value.replies, "total" to value.total, "pageCount" to value.pageCount)
        else -> error("No JSON for $value")
    }
    private fun Boolean.orNull() = takeIf { it }
    private fun entry(vararg fields: Pair<String, Any?>) = JsonObject(fields.filter { it.second != null }.associate { it.first to json(it.second) })

    private fun check(name: String, value: Any) =
        assertEquals(Json.parseToJsonElement(fixtures.resolve("$name.expected.json").readText()), json(value), name)

    @Test fun fixtures() {
        check("home-tab", PageParser.topics(html("home-tab")))
        check("node", PageParser.topics(html("node")))
        check("topic-supplement", PageParser.topic(html("topic-supplement"), 5000013))
        check("topic-code", PageParser.topic(html("topic-code"), 5009001))
        check("topic-paged", PageParser.topic(html("topic-paged"), 5009002))
        check("member", PageParser.member(html("member")))
        check("member-replies", PageParser.memberReplies(html("member-replies")))
        assertFailsWith<V2EXError.Hidden> { PageParser.topics(html("member-hidden")) }
        assertFailsWith<V2EXError.Unreadable> { PageParser.topics("<html><body>oops</body></html>") }
    }

    @Test fun ages() {
        assertEquals(3840, PageParser.age("1 小时 4 分钟前"))
        assertEquals(172800, PageParser.age("2 days ago"))
        assertNull(PageParser.age("2025-10-01"))
    }

    private fun reply(floor: Int, author: String, text: String) =
        Reply(floor * 10, floor, author, null, false, null, 0, listOf(Block.Paragraph(listOf(Span(text)))))

    @Test fun conversation() {
        val replies = listOf(
            reply(1, "ann", "First"), reply(2, "bob", "@ann hello"), reply(3, "ann", "@bob hello to you"), reply(4, "cat", "@ann #1 explicit floor"),
            reply(5, "dan", "@ann #2 wrong floor"), reply(6, "eve", "@nobody not found"), reply(7, "Ann", "@ann myself"),
        )
        val talk = Conversation(replies)
        assertEquals(listOf(null, 1, 2, 1, 3, null, 3), replies.map { talk.parent(it)?.floor })
        assertEquals(listOf(1, 2, 3), talk.thread(replies[1]).map { it.floor })
    }

    @Test fun replyRecipients() {
        val replies = listOf(
            reply(1, "Me", "hello"), reply(2, "ann", "first"), reply(3, "bob", "thanks").copy(parentID = 10),
            reply(4, "cat", "@somebody @me hello"), reply(5, "dan", "@meow"), reply(6, "Ann", "latest"),
            reply(7, "Bob", "unrelated"), reply(8, "eve", "thanks @ME"), reply(9, "me", "again"),
            reply(10, "cat", "@me next"), reply(11, "cat", "other"), reply(12, "", "unknown"),
        )
        assertEquals(listOf(3, 8, 10, 5, 6), Conversation(replies.reversed()).recipients("me").map { it.floor })
    }

    @Test fun replyRecipientsIgnoreTrailingPeriods() {
        val replies = listOf(
            reply(1, "ann", "@me.too"), reply(2, "bob", "Thanks @Me."), reply(3, "cat", "@me..."),
            reply(4, "dan", "@me."), reply(5, "bob", "unrelated"), reply(6, "dan", "another topic"),
        )
        assertEquals(listOf(2, 3, 4, 1), Conversation(replies).recipients("me").map { it.floor })
    }

    @Test fun threadRows() {
        val first = listOf(
            reply(1, "ann", "First"), reply(2, "bob", "Second"), reply(3, "cat", "@ann to floor 1"),
            reply(4, "dan", "@bob to floor 2"), reply(5, "ann", "@cat to floor 3"), reply(6, "eve", "@ann #1 also to floor 1"),
        )
        val second = listOf(reply(7, "bob", "@ann parent on the previous page"), reply(8, "eve", "@bob to floor 7"))
        val talk = Conversation(first + second)
        val rows = talk.rows(first)
        assertEquals(listOf(1, 3, 5, 6, 2, 4), rows.map { it.reply.floor })
        assertEquals(listOf(null, 1, 1, 1, null, 2), rows.map { it.root?.floor })
        assertEquals(listOf(null, 1, 3, 1, null, 2), rows.map { it.parent?.floor })
        assertEquals(listOf(true, true, true, false, true, false), rows.map { it.continues })
        val next = talk.rows(second)
        assertEquals(listOf(null, 7), next.map { it.root?.floor })
        assertEquals(5, next.first().parent?.floor)
    }

    @Test fun severalMentions() {
        val replies = listOf(
            reply(1, "ann", "First"), reply(2, "bob", "Second"), reply(3, "op", "@ann\n@bob both of you"), reply(4, "op", "@ann #1 @bob #2 again"),
            reply(5, "op", "@ann @Ann twice the same"), reply(6, "op", "@ann yes\n@bob no"), reply(7, "op", "I agree with @bob and @ann"),
        )
        val talk = Conversation(replies)
        assertEquals(listOf(null, null, null, null, 1, 1, 2), replies.map { talk.parent(it)?.floor })
    }

    @Test fun tree() {
        val page = listOf(
            reply(1, "a", "x"), reply(2, "b", "@a #1"), reply(3, "c", "@b #2"), reply(4, "d", "@a #1"), reply(5, "e", "@c #3"),
            reply(6, "f", "@e #5"), reply(7, "g", "@f #6"), reply(8, "h", "@g #7"), reply(9, "i", "x"),
        )
        val rows = Conversation(page).rows(page, ReplyStyle.Tree)
        assertEquals(listOf(1, 2, 3, 5, 6, 7, 8, 4, 9), rows.map { it.reply.floor })
        assertEquals(listOf(0, 1, 2, 3, 4, 5, 5, 1, 0), rows.map { it.depth })
        assertEquals(listOf(false, true, true, true, true, true, false, true, false), rows.map { it.isUnderParent })
        assertEquals(listOf(listOf(0), listOf(0, 1), listOf(0, 2), listOf(0, 3), listOf(0, 4), listOf(0, 4), listOf(0), listOf(), listOf()), rows.map { it.levels })
        assertEquals(listOf(7, 5, 4, 3, 2, 0, 0, 0, 0), rows.map { it.descendants })
        val id = { floor: Int -> page[floor - 1].id }
        val folded = Conversation.visible(rows, setOf(id(3)))
        assertEquals(listOf(1, 2, 3, 4, 9), folded.map { it.reply.floor })
        assertEquals(listOf(listOf(0), listOf(0, 1), listOf(0), listOf(), listOf()), folded.map { it.levels })
        assertEquals(listOf(true, true, true, false, false), folded.map { it.continues })
        assertEquals(listOf(false, false, true, false, false), folded.map { it.isFolded })
        assertEquals(listOf(1, 9), Conversation.visible(rows, setOf(id(1), id(3))).map { it.reply.floor })
        val nested = Conversation(page).rows(page, ReplyStyle.Nested)
        assertEquals(listOf(2), nested.filter { it.opens }.map { it.reply.floor })
        assertEquals(listOf(0, 1, 1, 1, 1, 1, 1, 1, 0), nested.map { it.depth })
        assertEquals(listOf(false, true, false, false, false, false, false, true, false), nested.map { it.isUnderParent })
    }

    @Test fun flatStyles() {
        val page = listOf(reply(1, "a", "x"), reply(2, "b", "x"), reply(3, "c", "@a"), reply(4, "d", "@b"), reply(5, "e", "@c"), reply(6, "f", "@a"), reply(7, "g", "x"))
        val talk = Conversation(page)
        for (style in ReplyStyle.entries) if (!style.isThreaded) assertEquals((1..7).toList(), talk.rows(page, style).map { it.reply.floor })
        assertEquals(listOf(listOf(3, 6), listOf(4), listOf(5), listOf(), listOf(), listOf(), listOf()), talk.rows(page, ReplyStyle.Chips).map { row -> row.answers.map { it.floor } })
        assertEquals(listOf(3, 1), talk.rows(page, ReplyStyle.Quotes)[4].ancestors.map { it.floor })
        val rows = talk.rows(page, ReplyStyle.Lines)
        assertEquals(List(7) { 2 }, rows.map { it.lanes })
        assertEquals(listOf(listOf(0), listOf(0, 1), listOf(0, 1), listOf(0, 1), listOf(0), listOf(0), listOf()), rows.map { row -> row.rails.map { it.lane } })
        assertEquals(listOf(0, 1, 0, 1, 0, 0, null), rows.map { row -> row.rails.firstOrNull { it.isStation }?.color })
        assertEquals(listOf(false, false, false, false, false, true, false), rows.map { it.jumps })
        assertEquals(listOf(Rail(0, 0, isStation = true, above = false, below = true)), rows[0].rails)
        assertEquals(listOf(Rail(0, 0, isStation = true, above = true, below = false)), rows[5].rails)
    }

    /** Six conversations at once are one more than there are lanes. */
    @Test fun linesRunOutOfLanes() {
        val page = (1..6).map { reply(it, "u$it", "x") } + (1..6).map { reply(6 + it, "v$it", "@u$it") }
        val rows = Conversation(page).rows(page, ReplyStyle.Lines)
        assertEquals(5, rows[0].lanes)
        // The fifth line is needed last, so it makes room for the sixth.
        assertTrue(rows[4].rails.any { it.isStation && it.pausesBelow && !it.below })
        assertTrue(rows[10].rails.any { it.isStation && it.pausesAbove && !it.above && it.color == 4 })
        assertEquals(4, rows[5].rails.first { it.isStation }.lane)
        assertTrue(rows.all { row -> row.rails.distinctBy { it.lane }.size == row.rails.size })
    }

    /** Signed-in pages are hand-written after the site's scripts and other clients; there is no captured sample yet. */
    @Test fun signedInTopic() {
        val page = """
            <div id="Top"><div class="tools"><a href="/member/me">me</a><a href="#" onclick="location.href='/signout?once=5'">Sign Out</a></div></div>
            <div id="Rightbar"><img class="avatar" src="//cdn.v2ex.com/me.png"><a href="/notifications" class="fade"><strong>3</strong> unread</a></div>
            <div id="Main"><div class="box"><div class="header"><h1>Title</h1></div></div>
            <div class="topic_buttons"><a href="/unfavorite/topic/7?once=5" class="tb">x</a>
            <a onclick="location.href = '/report/topic/7?once=5';">Report</a><span class="topic_thanked">ok</span></div>
            <div class="problem"><ul><li>Slow down</li></ul></div>
            <div id="r_11" class="cell"><strong><a href="/member/ann">ann</a></strong><span class="no">1</span><div class="reply_content">first</div>
              <div class="reply-group"><div id="r_12" class="cell" data-parent-id="11"><strong><a href="/member/bob">bob</a></strong><span class="no">2</span>
              <div class="thank_area thanked"></div><div class="reply_content">no mention</div></div></div></div>
            <div id="r_13" class="cell"><div class="reply-strip"><a href="#r_12">bob #2</a></div><strong><a href="/member/cat">cat</a></strong>
              <span class="no">3</span><div class="reply_content">quoting</div></div>
            <form method="post" action="/t/7"><textarea name="content"></textarea><input type="hidden" name="once" value="5">
              <input type="hidden" name="reply_parent_id" value=""><input type="submit" name="go" value="Send"></form></div>
        """
        val topic = PageParser.topic(page, 7)
        assertEquals(TopicAccess(favorited = true, thanked = true, canReport = true, linksReplies = true), topic.access)
        val unlinked = PageParser.topic(page.replace("reply_parent_id", "other"), 7)
        assertEquals(false, unlinked.access?.linksReplies)
        assertEquals("@ann #1 hi", V2EXClient.content("hi", unlinked.replies.take(1), linked = unlinked.access!!.linksReplies))
        assertEquals(listOf(null, 11, 12), topic.replies.map { it.parentID })
        assertEquals(listOf(false, true, false), topic.replies.map { it.thanked })
        assertEquals("first", topic.replies[0].content.plainText())
        assertEquals(Account("me", "https://cdn.v2ex.com/me.png"), PageParser.account(page))
        assertEquals(PageStatus(true, 3, 0), PageParser.status(page, 0))
        assertEquals("/unfavorite/topic/7?once=5", PageParser.action("unfavorite", 7, page))
        assertNull(PageParser.action("favorite", 7, page))
        assertEquals(mapOf("once" to "5", "reply_parent_id" to ""), PageParser.replyForm(page, 7))
        assertEquals("Slow down", PageParser.problem(page))
        assertNull(PageParser.account(html("topic-code")))
        assertEquals(false, PageParser.status(html("topic-code"), 0)?.signedIn)
    }

    @Test fun newTopicForm() {
        val page = """
            <form action="/search"><input name="q"></form>
            <form method="post" action="/write"><textarea name="title"></textarea><textarea name="content"></textarea>
            <input type="radio" name="syntax" value="default"><input type="radio" name="syntax" value="markdown" checked>
            <input type="hidden" name="once" value="5"></form>
        """
        assertEquals(mapOf("once" to "5", "syntax" to "markdown"), PageParser.topicForm(page))
        assertNull(PageParser.topicForm("<form><input name='q'></form>"))
        assertEquals(123, PageParser.topicID("/t/123"))
        assertNull(PageParser.topicID("/write"))
    }

    private fun edit(text: String, change: (String, Int, Int) -> TextEdit): String {
        val start = text.indexOf('[')
        val plain = text.replace("[", "").replace("|", "")
        val end = text.indexOf('|') - 1
        val edit = change(plain, start, end)
        val result = plain.replaceRange(edit.start, edit.end, edit.text)
        return result.substring(0, edit.selectionStart) + "[" + result.substring(edit.selectionStart, edit.selectionEnd) + "|" + result.substring(edit.selectionEnd)
    }

    /** "[" and "|" stand for the ends of the selection. */
    @Test fun markdown() {
        val bold = { t: String, a: Int, b: Int -> MarkdownEditing.wrap(t, a, b, "**") }
        assertEquals("a **[word|** b", edit("a [word| b", bold))
        assertEquals("a [word| b", edit("a **[word|** b", bold))
        assertEquals("***[x|***", edit("**[x|**") { t, a, b -> MarkdownEditing.wrap(t, a, b, "*") })
        assertEquals("```\n[a\nb|\n```\n", edit("[a\nb|", MarkdownEditing::code))
        val bullets = { t: String, a: Int, b: Int -> MarkdownEditing.toggle(MarkdownEditing.LineStyle.Bullets, t, a, b) }
        assertEquals("text\n\n- a\n- b[|", edit("text\n[a\nb|", bullets))
        assertEquals("a\nb[|", edit("[- a\n- b|", bullets))
        assertEquals(TextEdit(4, 4, "\n2. ", 8, 8), MarkdownEditing.newline("1. a", 4))
        assertEquals(TextEdit(4, 6, "", 4, 4), MarkdownEditing.newline("- a\n- ", 6))
        assertNull(MarkdownEditing.newline("plain", 5))
    }

    @Test fun replyContent() {
        val ann = reply(1, "ann", "")
        val both = listOf(reply(2, "bob", ""), ann)
        assertEquals("@ann #1 hi", V2EXClient.content("hi", listOf(ann), linked = false))
        assertEquals("@ann hi", V2EXClient.content("hi", listOf(ann), linked = true))
        assertEquals("@ann\n\n- hi", V2EXClient.content("- hi", listOf(ann), linked = true))
        for (linked in listOf(true, false)) {
            assertEquals("hi", V2EXClient.content("hi", emptyList(), linked))
            assertEquals("@bob @ann hi", V2EXClient.content("hi", both, linked))
            for (block in listOf("- hi", "1. hi", "> hi", "## hi", "```\nhi\n```")) {
                assertEquals("@bob @ann\n\n$block", V2EXClient.content(block, both, linked))
            }
        }
    }

    @Test fun dailyReward() {
        fun page(button: String) = """
            <div id="Rightbar"><div class="balance_area bigger">2 <img src="/static/img/gold@2x.png" alt="G"> 31 <img src="/static/img/bronze@2x.png" alt="B"></div></div>
            <div id="Main"><div class="cell"><input type="button" onclick="location.href = '$button';"></div><div class="cell">已连续登录 7 天</div></div>"""
        assertEquals(DailyReward("/mission/daily/redeem?once=5", 7, Balance(2, 0, 31)), PageParser.daily(page("/mission/daily/redeem?once=5")))
        assertTrue(PageParser.daily(page("/balance")).isClaimed)
        assertTrue(runCatching { PageParser.daily("<div id=\"Main\">Something else</div>") }.exceptionOrNull() is V2EXError.Unreadable)
    }

    @Test fun favoriteNodes() {
        val page = """<div id="my-nodes"><a class="grid_item" href="/go/a-b" id="n_1"><img src="/a.png"><span class="fav-node-name">Alpha <span>12</span></span></a>
            <a href="/go/c"><div>Gamma</div></a></div>"""
        val a = NodeRef("a-b", "Alpha"); val c = NodeRef("c", "Gamma"); val local = NodeRef("x", "X")
        assertEquals(listOf(a, c), PageParser.favoriteNodes(page))
        assertEquals("/favorite/node/3?once=9", PageParser.nodeAction("favorite", "<a href=\"/favorite/node/3?once=9\">"))
        assertNull(PageParser.nodeAction("favorite", "<a href=\"/unfavorite/node/3?once=9\">"))
        // The first visit adds to what is pinned here; later ones also take away.
        assertEquals(listOf(local, a, c), mergeNodes(listOf(local, a), emptySet(), listOf(a, c)))
        assertEquals(listOf(local, c), mergeNodes(listOf(local, a, c), setOf("a-b", "c"), listOf(c)))
    }

    @Test fun cookies() {
        val saved = mutableMapOf<String, String>()
        val storage = object : Storage {
            override fun read(key: String) = saved[key]
            override fun write(key: String, value: String?) { if (value == null) saved.remove(key) else saved[key] = value }
        }
        SavedCookies(storage).import("https://edge.v2ex.com", "A2=secret; B=2")
        val url = okhttp3.HttpUrl.Builder().scheme("https").host("edge.v2ex.com").encodedPath("/t/1").build()
        val again = SavedCookies(storage)
        assertEquals(listOf("A2=secret", "B=2"), again.loadForRequest(url).map { "${it.name}=${it.value}" })
        assertTrue(again.loadForRequest(url.newBuilder().host("example.com").build()).isEmpty())
        // A new value from the site for the whole domain replaces the copied one instead of joining it.
        again.saveFromResponse(url, listOf(okhttp3.Cookie.parse(url, "A2=new; Domain=v2ex.com; Path=/")!!))
        assertEquals(setOf("A2=new", "B=2"), again.loadForRequest(url).map { "${it.name}=${it.value}" }.toSet())
        again.clear()
        assertNull(saved["cookies"])
    }
}
