package com.marukohe.x2ve.core

import com.sun.net.httpserver.HttpServer
import java.net.InetSocketAddress
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

class SearchTest {
    private val answer = """
        {"total":21,"hits":[
          {"_source":{"id":1,"title":"A long  title with a lamp in it","member":"ann","replies":4,"created":"2026-01-02T03:04:05.000"},
           "highlight":{"title":["with a <em>lamp</em>"],"content":["<<em>lamp</em>> & <b>\r\n here"],"reply_list.content":["ignored"]}},
          {"_source":{"id":2,"title":"Plain <i>","content":"body","created":"invalid","other":true}},
          {"_source":{"id":3,"title":"Third"},"highlight":{"postscript_list.content":["added","ignored"],"reply_list.content":["ignored"]}},
          {"_source":{"id":4,"title":"Fourth"},"highlight":{"title":["wrong"],"reply_list.content":["<em>a</em>\t<em>b</em>"]}}
        ]}
    """.trimIndent()

    @Test fun searchHighlights() {
        val (one, two, three, four) = TopicSearch.parse(answer, 0).hits
        assertEquals(listOf(SearchPiece("A long title "), SearchPiece("with a "), SearchPiece("lamp", true), SearchPiece(" in it")), one.title)
        assertEquals(listOf(SearchPiece("<"), SearchPiece("lamp", true), SearchPiece("> & <b> here")), one.excerpt)
        assertFalse(one.isReply)
        assertEquals("ann", one.author)
        assertEquals(4, one.replies)
        assertEquals(Instant.parse("2026-01-02T03:04:05Z"), one.date)
        assertEquals(listOf(SearchPiece("Plain <i>")), two.title)
        assertEquals(listOf(SearchPiece("body")), two.excerpt)
        assertNull(two.date)
        assertEquals(listOf(SearchPiece("added")), three.excerpt)
        assertFalse(three.isReply)
        assertEquals(listOf(SearchPiece("Fourth")), four.title)
        assertEquals(listOf(SearchPiece("a", true), SearchPiece(" "), SearchPiece("b", true)), four.excerpt)
        assertTrue(four.isReply)
    }

    @Test fun pageBoundaries() {
        assertEquals(20, TopicSearch.parse(answer, 0).next)
        assertNull(TopicSearch.parse(answer, 20).next)
        assertNull(TopicSearch.parse("""{"total":55,"hits":[]}""", 0).next)
        val many = answer.replace(":21,", ":5000,")
        assertEquals(980, TopicSearch.parse(many, 960).next)
        assertNull(TopicSearch.parse(many, 980).next)
        for (text in listOf("<html>", "{}", """{"total":3,"hits":[{}]}""")) {
            assertFailsWith<V2EXError.Unreadable> { TopicSearch.parse(text, 0) }
        }
    }

    /** Exercise the real HTTP client, including cookies sent by a previous response. */
    @Test fun requestsAndErrors() = runBlocking {
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        val seen = mutableListOf<Pair<String, String?>>()
        server.createContext("/api/search") { exchange ->
            val query = exchange.requestURI.rawQuery
            seen += query to exchange.requestHeaders.getFirst("Cookie")
            val status = query.substringAfter("q=").substringBefore('&').toIntOrNull() ?: 200
            val bytes = answer.toByteArray()
            exchange.responseHeaders.add("Set-Cookie", "mock=1; Path=/")
            exchange.sendResponseHeaders(status, bytes.size.toLong())
            exchange.responseBody.use { it.write(bytes) }
        }
        server.start()
        val search = TopicSearch("http://127.0.0.1:" + server.address.port)
        try {
            search.find("  c++ 动画&x#?  ", SearchOrder.Newest, 20)
            assertEquals("q=c%2B%2B%20%E5%8A%A8%E7%94%BB%26x%23%3F&sort=created&order=0&operator=and&from=20&size=20", seen.single().first)
            for (status in listOf("403", "429")) {
                assertFailsWith<V2EXError.RateLimited> { search.find(status, SearchOrder.Relevance, 0) }
            }
            assertEquals(500, assertFailsWith<V2EXError.Server> { search.find("500", SearchOrder.Relevance, 0) }.code)
            assertFailsWith<IllegalArgumentException> { search.find("   ", SearchOrder.Relevance, 0) }
            assertFailsWith<IllegalArgumentException> { search.find("x", SearchOrder.Relevance, 981) }
            assertEquals(4, seen.size)
            assertTrue(seen.all { it.second == null })
            assertTrue(seen.last().first.contains("sort=sumup"))
        } finally { server.stop(0) }
        assertFailsWith<V2EXError.Offline> { search.find("offline", SearchOrder.Relevance, 0) }
        Unit
    }

    private val hits = TopicSearch.parse(answer, 0).hits

    @Test fun staleAnswersAndDuplicatePages() = runBlocking {
        val pending = mutableListOf<CompletableDeferred<SearchPage>>()
        val results = SearchResults("lamp") { _, _, _ -> CompletableDeferred<SearchPage>().also { pending += it }.await() }
        val old = launch(start = CoroutineStart.UNDISPATCHED) { results.open() }
        val recent = launch(start = CoroutineStart.UNDISPATCHED) { results.search(SearchOrder.Newest) }
        pending[1].complete(SearchPage(hits.take(1), 20))
        recent.join()
        pending[0].complete(SearchPage(hits, null))
        old.join()
        results.open()
        assertEquals(2, pending.size)
        assertEquals(hits.take(1), results.state.value.hits)
        val page = launch(start = CoroutineStart.UNDISPATCHED) { results.loadMore() }
        results.loadMore()
        val refresh = launch(start = CoroutineStart.UNDISPATCHED) { results.search() }
        pending[3].complete(SearchPage(hits.take(2), 20))
        refresh.join()
        val more = launch(start = CoroutineStart.UNDISPATCHED) { results.loadMore() }
        pending[2].complete(SearchPage(hits, null))
        page.join()
        pending[4].complete(SearchPage(hits.slice(listOf(1, 2, 2)), null))
        more.join()
        results.loadMore()
        assertEquals(hits.take(3), results.state.value.hits)
        assertEquals(5, pending.size)
    }

    @Test fun retryAndRefresh() = runBlocking {
        val requests = mutableListOf<Int>()
        val results = SearchResults("lamp") { _, _, from ->
            requests += from
            when (requests.size) {
                1 -> SearchPage(hits.take(2), 20)
                2, 4, 5 -> throw V2EXError.Offline()
                3 -> SearchPage(hits.drop(2), null)
                else -> SearchPage(hits, null)
            }
        }
        results.open()
        results.loadMore()
        assertIs<V2EXError.Offline>(results.state.value.moreError)
        assertEquals(hits.take(2), results.state.value.hits)
        results.loadMore()
        assertNull(results.state.value.moreError)
        results.search()
        assertIs<V2EXError.Offline>(results.state.value.error)
        assertEquals(hits, results.state.value.hits)
        results.search(SearchOrder.Newest)
        assertTrue(results.state.value.hits.isEmpty())
        results.open()
        assertEquals(5, requests.size)
        results.search(SearchOrder.Relevance)
        assertEquals(hits, results.state.value.hits)
        assertEquals(listOf(0, 20, 20, 0, 0, 0), requests)
    }
}
