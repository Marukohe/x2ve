package com.marukohe.x2ve.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import okhttp3.Call
import okhttp3.Callback
import okhttp3.ConnectionPool
import okhttp3.FormBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.File
import java.io.IOException
import java.net.ConnectException
import java.net.URLEncoder
import java.net.UnknownHostException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Small values that outlive the app. */
interface Storage {
    fun read(key: String): String?
    fun write(key: String, value: String?)
}

/** @param testHost replaces the site in tests. */
class V2EXClient(private val folder: File, private val storage: Storage, private val testHost: String? = null) {
    val cookies = SavedCookies(storage)
    val search by lazy { TopicSearch(testHost ?: "https://www.sov2ex.com") }
    private val http = OkHttpClient.Builder().cookieJar(cookies).callTimeout(40, TimeUnit.SECONDS)
        .connectTimeout(20, TimeUnit.SECONDS).readTimeout(20, TimeUnit.SECONDS).build()
    /** OkHttp quietly sends a request again when a connection breaks, which must never happen to an action. */
    private val once = http.newBuilder().retryOnConnectionFailure(false)
        // A kept connection may be dead already, and there is no second try.
        .connectionPool(ConnectionPool(0, 1, TimeUnit.SECONDS)).build()
    private val json = Json { ignoreUnknownKeys = true }

    private val pageStatus = MutableSharedFlow<PageStatus>(extraBufferCapacity = 16, onBufferOverflow = BufferOverflow.DROP_OLDEST)
    /** Sent for every page read from the network. */
    val status: SharedFlow<PageStatus> get() = pageStatus

    /** The site answers on several hosts and a session may belong to only one of them. */
    val hosts = if (testHost != null) listOf(testHost) else listOf("https://www.v2ex.com", "https://edge.v2ex.com")
    val origin: String get() = storage.read(ORIGIN).let { saved -> hosts.firstOrNull { it == saved } ?: hosts[0] }

    /** Where www.v2ex.com/signin redirects to. Going there directly saves a round trip and a second human check. */
    val signInURL get() = hosts.last() + "/signin"

    // Reading

    suspend fun topics(feed: Feed, page: Int = 1): TopicPage = read(feed.path(page), PageParser::topics)
    suspend fun cachedTopics(feed: Feed): TopicPage? = cached(feed.path(1), parse = PageParser::topics)
    suspend fun topic(id: Int, page: Int = 1): TopicDetail = read("/t/$id?p=$page") { PageParser.topic(it, id) }
    suspend fun cachedTopic(id: Int): TopicDetail? = cached("/t/$id?p=1") { PageParser.topic(it, id) }
    suspend fun member(name: String): Member = read("/member/$name", PageParser::member)
    suspend fun cachedMember(name: String): Member? = cached("/member/$name", parse = PageParser::member)
    suspend fun memberReplies(name: String, page: Int = 1) = parse(load("/member/$name/replies?p=$page"), PageParser::memberReplies)
    suspend fun notifications(page: Int = 1) = parse(load("/notifications?p=$page"), PageParser::notifications)

    /** Nodes rarely change, so refresh them once a week. */
    suspend fun nodes(): List<NodeInfo> {
        val path = "/api/nodes/list.json?fields=name,title,topics,aliases&sort_by=topics&reverse=1"
        val decode = { text: String ->
            try { json.decodeFromString<List<NodeInfo>>(text) } catch (_: SerializationException) { throw V2EXError.Unreadable() }
        }
        return cached(path, maxAge = 7 * 86_400_000L, parse = decode) ?: read(path, decode)
    }

    // Session

    /** Finds the host that accepts the current cookies and keeps using it, trying the one the user ended up on first. */
    suspend fun findAccount(landing: String?): Account? {
        for (host in hosts.sortedByDescending { it == landing }) {
            storage.write(ORIGIN, host)
            parse(load("/?tab=all"), PageParser::account)?.let { return it }
        }
        storage.write(ORIGIN, null)
        return null
    }

    /** Ends the session on the site if it can be reached; the local cookies are removed either way. */
    suspend fun signOut() {
        try { load("/signout?once=${token()}", isAction = true) } catch (_: V2EXError) {}
        forgetSession()
    }

    suspend fun forgetSession() {
        cookies.clear()
        storage.write(ORIGIN, null)
        clearCache()
    }

    // Actions. None of these is ever repeated automatically: they post publicly or spend coins.

    @Serializable
    private class Answer(val success: Boolean, val message: String? = null)
    private fun answer(text: String): Answer? = try { json.decodeFromString<Answer>(text) } catch (_: SerializationException) { null }

    /** Every action needs a fresh one-time token; the site replaces it often. */
    private suspend fun token(): String {
        val text = load("/poll_once").trim()
        if (text.isEmpty() || !text.all(Char::isDigit)) throw V2EXError.LoginRequired()
        return text
    }

    suspend fun thankTopic(id: Int) = thank("topic/$id")
    suspend fun thankReply(id: Int) = thank("reply/$id")

    private suspend fun thank(target: String) {
        val answer = answer(load("/thank/$target?once=${token()}", form = emptyMap())) ?: throw V2EXError.Uncertain()
        if (!answer.success) throw V2EXError.Rejected(answer.message.orEmpty())
    }

    /** Returns the state the site reports afterwards. */
    suspend fun setFavorite(favorite: Boolean, topic: Int): Boolean {
        val page = signedInPage("/t/$topic")
        val action = PageParser.action(if (favorite) "favorite" else "unfavorite", topic, page)
        if (action == null) {
            // Already in the wanted state, for example changed on the website.
            if (PageParser.action(if (favorite) "unfavorite" else "favorite", topic, page) != null) return favorite
            throw V2EXError.Unreadable()
        }
        load(action, isAction = true)
        return PageParser.action("unfavorite", topic, signedInPage("/t/$topic")) != null
    }

    /** The signed-in user's favorite nodes. */
    suspend fun favoriteNodes(): List<NodeRef> = parse(signedInPage("/my/nodes"), PageParser::favoriteNodes)

    /** Returns the state the site reports afterwards. */
    suspend fun setFavorite(favorite: Boolean, node: NodeRef): Boolean {
        val page = signedInPage("/go/${node.name}")
        val action = PageParser.nodeAction(if (favorite) "favorite" else "unfavorite", page)
        if (action == null) {
            if (PageParser.nodeAction(if (favorite) "unfavorite" else "favorite", page) != null) return favorite
            throw V2EXError.Unreadable()
        }
        load(action, isAction = true)
        return PageParser.nodeAction("unfavorite", signedInPage("/go/${node.name}")) != null
    }

    /** Reads the reward from the site's page as a web view got it. Null if this is some other page, such as a human check. */
    fun dailyReward(html: String): DailyReward? =
        if ("/signout" in html) try { PageParser.daily(html) } catch (_: V2EXError) { null } else null

    suspend fun daily(): DailyReward = parse(signedInPage(DAILY), PageParser::daily)

    /** Collects today's coins, unless that was already done elsewhere. */
    suspend fun claimDaily(): DailyReward {
        val before = daily()
        load(before.claim ?: return before, isAction = true)
        return daily().also { if (!it.isClaimed) throw V2EXError.Uncertain() }
    }

    suspend fun report(topic: Int) {
        load(PageParser.action("report", topic, signedInPage("/t/$topic")) ?: throw V2EXError.Unreadable(), isAction = true)
    }

    suspend fun reply(text: String, topic: Int, recipients: List<Reply> = emptyList()) {
        val page = signedInPage("/t/$topic")
        val form = PageParser.replyForm(page, topic)?.toMutableMap()
            ?: throw PageParser.problem(page)?.let { V2EXError.Rejected(it) } ?: V2EXError.Unreadable()
        val linked = "reply_parent_id" in form
        if (linked) form["reply_parent_id"] = recipients.singleOrNull()?.id?.toString().orEmpty()
        form["content"] = content(text, recipients, linked)
        // The site's own page asks for JSON, which says clearly whether the reply was accepted.
        val result = load("/t/$topic", form = form, accept = "application/json")
        val answer = answer(result)
        if (answer != null) { if (!answer.success) throw V2EXError.Rejected(answer.message.orEmpty()) }
        else PageParser.problem(result)?.let { throw V2EXError.Rejected(it) }
    }

    /** Posts a new topic and returns its number. */
    suspend fun createTopic(title: String, content: String, node: NodeRef): Int {
        val page = signedInPage("/write?node=" + URLEncoder.encode(node.name, "UTF-8"))
        val known = PageParser.topicForm(page)
        // Without a form the page says why this user cannot post.
        if (known == null) PageParser.problem(page)?.let { throw V2EXError.Rejected(it) }
        val form = known.orEmpty() + mapOf("title" to title, "content" to content, "node_name" to node.name, "syntax" to "markdown", "once" to token())
        var landed = ""
        val result = load("/write", form = form) { landed = it }
        PageParser.topicID(landed)?.let { return it }
        throw PageParser.problem(result)?.let { V2EXError.Rejected(it) } ?: V2EXError.Uncertain()
    }

    suspend fun previewTopic(text: String) = preview(mapOf("md" to text, "topic_content" to "1"))

    /** The reply as the site would show it, from the same renderer its own preview uses. */
    suspend fun previewReply(text: String, recipients: List<Reply>, linked: Boolean) =
        preview(mapOf("text" to content(text, recipients, linked), "reply" to "1", "topic_content" to "1"))

    private suspend fun preview(form: Map<String, String>): List<Block> {
        val html = try { load("/preview/markdown", form = form, accept = "text/html") }
        catch (_: V2EXError.Uncertain) { throw V2EXError.Offline() }  // Nothing was posted
        return parse(html, PageParser::preview)
    }

    private suspend fun signedInPage(path: String) = load(path).also { if ("/signout" !in it) throw V2EXError.LoginRequired() }

    // Requests

    private suspend fun <T> parse(html: String, parser: (String) -> T): T = withContext(Dispatchers.Default) { parser(html) }

    private suspend fun <T> read(path: String, parser: (String) -> T): T {
        val text = load(path)
        val result = parse(text, parser)
        withContext(Dispatchers.IO) { store(path, text) }
        return result
    }

    /** Sends a POST when there is a form. [accept] marks a request the site's own scripts would make. [landed] gets the path it ended up on. */
    private suspend fun load(path: String, form: Map<String, String>? = null, accept: String? = null, isAction: Boolean = form != null, landed: (String) -> Unit = {}): String {
        val origin = origin
        val request = Request.Builder().url(origin + path).header("Accept-Language", "zh-CN,zh;q=0.9").header("User-Agent", USER_AGENT)
        if (form != null) {
            // Forms use CRLF line breaks.
            val body = FormBody.Builder().apply { form.forEach { (key, value) -> add(key, value.replace("\r\n", "\n").replace("\n", "\r\n")) } }.build()
            request.post(body).header("Origin", origin).header("Referer", origin + path.substringBefore('?'))
        }
        if (accept != null) request.header("Accept", accept).header("X-Requested-With", "XMLHttpRequest")
        val started = System.currentTimeMillis()
        try {
            return (if (isAction) once else http).newCall(request.build()).await { response -> landed(response.request.url.encodedPath); check(response, path, form != null, started) }
        } catch (error: IOException) {
            val neverSent = error is UnknownHostException || error is ConnectException
            throw if (form == null || neverSent) V2EXError.Offline() else V2EXError.Uncertain()
        }
    }

    private fun check(response: Response, path: String, isPost: Boolean, started: Long): String {
        // The new topic exists from here on, even if its page does not load.
        if (isPost && path == "/write" && PageParser.topicID(response.request.url.encodedPath) != null) return ""
        if (response.header("cf-mitigated") == "challenge") throw V2EXError.Challenged()
        when (response.code) {
            200 -> {}
            404 -> throw V2EXError.NotFound()
            403, 429 -> throw V2EXError.RateLimited()
            else -> throw V2EXError.Server(response.code)
        }
        val text = response.body.string()
        PageParser.status(text, started)?.let(pageStatus::tryEmit)
        val landed = response.request.url.encodedPath
        if (landed.startsWith("/signin") || landed.startsWith("/2fa")) throw V2EXError.LoginRequired()
        // Content that does not exist redirects home. Actions may end up there too.
        if (landed == "/" && (path.startsWith("/t/") || path.startsWith("/go/"))) throw if (isPost) V2EXError.Uncertain() else V2EXError.NotFound()
        return text
    }

    // Disk cache

    private fun file(path: String) =
        folder.resolve(MessageDigest.getInstance("SHA-256").digest(path.toByteArray()).joinToString("") { "%02x".format(it) })

    private fun store(path: String, text: String) {
        try {
            folder.mkdirs()
            val new = File.createTempFile("page", null, folder)
            new.writeText(text)
            if (!new.renameTo(file(path))) new.delete()
        } catch (_: IOException) {}  // Only a cache
    }

    private suspend fun <T> cached(path: String, maxAge: Long = Long.MAX_VALUE, parse: (String) -> T): T? = withContext(Dispatchers.IO) {
        val file = file(path)
        if (!file.exists() || System.currentTimeMillis() - file.lastModified() > maxAge) null
        else try { parse(file.readText()) } catch (_: IOException) { null } catch (_: V2EXError) { null }
    }

    suspend fun clearCache() = withContext(Dispatchers.IO) { folder.listFiles()?.forEach { it.delete() }; Unit }

    companion object {
        /** Limits of the site's own page, which counts UTF-16 units. */
        const val TITLE_LIMIT = 120
        const val CONTENT_LIMIT = 20_000
        const val DAILY = "/mission/daily"
        private const val ORIGIN = "origin"
        /** Must not say "Android": the site then sends its mobile pages, which have other markup. */
        const val USER_AGENT = "x2ve"

        /** Only a single recipient can be the parent. Without a parent field, identify that reply by floor. */
        internal fun content(text: String, recipients: List<Reply>, linked: Boolean): String {
            if (recipients.isEmpty()) return text
            val names = recipients.joinToString(" ") { "@${it.author}" }
            val floor = if (!linked && recipients.size == 1) " #${recipients.single().floor}" else ""
            // Lists and the like only work at the start of a line.
            return names + floor + (if (MarkdownEditing.startsWithBlock(text)) "\n\n" else " ") + text
        }
    }
}

internal suspend fun <T> Call.await(read: (Response) -> T): T = suspendCancellableCoroutine { continuation ->
    continuation.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) { if (continuation.isActive) continuation.resumeWithException(e) }
        override fun onResponse(call: Call, response: Response) {
            val result = runCatching { response.use(read) }
            if (continuation.isActive) result.fold(continuation::resume, continuation::resumeWithException)
        }
    })
}
