package com.marukohe.x2ve.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.time.format.DateTimeParseException
import java.util.concurrent.TimeUnit

enum class SearchOrder(val sort: String) { Relevance("sumup"), Newest("created") }

data class SearchPiece(val text: String, val isMatch: Boolean = false)

data class SearchHit(
    val id: Int, val title: List<SearchPiece>, val excerpt: List<SearchPiece>, val isReply: Boolean,
    val author: String, val replies: Int, val date: Instant?,
)

data class SearchPage(val hits: List<SearchHit>, val next: Int?)

/** The index is independent of V2EX. Never use the site's cookie jar or page cache here. */
class TopicSearch internal constructor(private val host: String) {
    private val http = OkHttpClient.Builder().retryOnConnectionFailure(false).followRedirects(false)
        .callTimeout(20, TimeUnit.SECONDS).build()

    private fun address(query: String, order: SearchOrder, from: Int) = "$host/api/search".toHttpUrl().newBuilder()
        .addQueryParameter("q", query.trim()).addQueryParameter("sort", order.sort)
        .addQueryParameter("order", "0").addQueryParameter("operator", "and")
        .addQueryParameter("from", from.toString()).addQueryParameter("size", PAGE_SIZE.toString()).build()

    suspend fun find(query: String, order: SearchOrder, from: Int): SearchPage {
        require(query.isNotBlank() && from in 0..LIMIT - PAGE_SIZE)
        val request = Request.Builder().url(address(query, order, from)).build()
        return try {
            http.newCall(request).await { response ->
                when (response.code) {
                    200 -> parse(response.body.string(), from)
                    403, 429 -> throw V2EXError.RateLimited()
                    else -> throw V2EXError.Server(response.code)
                }
            }
        } catch (_: IOException) { throw V2EXError.Offline() }
    }

    @Serializable private data class Answer(val total: Int, val hits: List<Hit>)
    @Serializable private data class Hit(@SerialName("_source") val source: Source, val highlight: Map<String, List<String>>? = null)
    @Serializable private data class Source(
        val id: Int, val title: String, val content: String? = null, val member: String? = null,
        val replies: Int? = null, val created: String? = null,
    )

    companion object {
        private const val PAGE_SIZE = 20
        private const val LIMIT = 1000
        private val json = Json { ignoreUnknownKeys = true }
        private val whitespace = Regex("[\\s\\p{Z}\\u0085]+")

        internal fun parse(text: String, from: Int): SearchPage {
            val answer = try { json.decodeFromString<Answer>(text) } catch (_: SerializationException) { throw V2EXError.Unreadable() }
            val hits = answer.hits.map { (source, highlight) ->
                val body = highlight?.get("content")?.firstOrNull() ?: highlight?.get("postscript_list.content")?.firstOrNull()
                val reply = if (body == null) highlight?.get("reply_list.content")?.firstOrNull() else null
                val date = source.created?.let {
                    try { LocalDateTime.parse(it.take(19)).toInstant(ZoneOffset.UTC) } catch (_: DateTimeParseException) { null }
                }
                val excerpt = body ?: reply ?: source.content.orEmpty().take(200).dropLastWhile { it.isHighSurrogate() }
                SearchHit(source.id, title(source.title, highlight?.get("title")?.firstOrNull()), pieces(excerpt),
                    reply != null, source.member.orEmpty(), source.replies ?: 0, date)
            }
            val next = (from + PAGE_SIZE).takeIf { hits.isNotEmpty() && it < answer.total && it + PAGE_SIZE <= LIMIT }
            return SearchPage(hits, next)
        }

        /** The service can mark just a fragment. Keep the original title even if that fragment is missing. */
        private fun title(title: String, marked: String?): List<SearchPiece> {
            val whole = title.trim().replace(whitespace, " ")
            val plain = listOf(SearchPiece(whole))
            if (marked == null) return plain
            val part = pieces(marked)
            val text = part.joinToString("") { it.text }
            val start = whole.indexOf(text)
            if (start < 0) return plain
            return buildList {
                if (start > 0) add(SearchPiece(whole.take(start)))
                addAll(part)
                val end = start + text.length
                if (end < whole.length) add(SearchPiece(whole.substring(end)))
            }
        }

        /** This is plain text. Only the index's <em> marks are special. */
        private fun pieces(marked: String): List<SearchPiece> = buildList {
            marked.trim().replace(whitespace, " ").split("<em>").forEachIndexed { index, part ->
                val end = if (index == 0) -1 else part.indexOf("</em>")
                if (end > 0) add(SearchPiece(part.take(end), true))
                val rest = if (end < 0) part else part.substring(end + 5)
                if (rest.isNotEmpty()) add(SearchPiece(rest))
            }
        }
    }
}
