package com.marukohe.x2ve.core

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

data class SearchState(
    val order: SearchOrder = SearchOrder.Relevance,
    val hits: List<SearchHit> = emptyList(),
    val loaded: Boolean = false,
    val refreshing: Boolean = false,
    val error: V2EXError? = null,
    val next: Int? = null,
    val moreError: V2EXError? = null,
)

/** One submitted query. Calls start on the UI thread; answers can come back in any order. */
class SearchResults(private val query: String, private val find: suspend (String, SearchOrder, Int) -> SearchPage) {
    private val current = MutableStateFlow(SearchState())
    val state = current.asStateFlow()
    private var generation = 0
    private var loadingMore = false

    /** Returning from a topic keeps both the results and any explicit retry. */
    suspend fun open() {
        val page = current.value
        if (!page.loaded && !page.refreshing && page.error == null) search()
    }

    suspend fun search(order: SearchOrder = current.value.order) {
        val request = ++generation
        loadingMore = false
        val previous = current.value.takeIf { it.order == order } ?: SearchState(order)
        current.value = previous.copy(refreshing = true, error = null)
        try {
            val page = find(query, order, 0)
            if (generation == request) current.value = SearchState(order, page.hits.distinctBy { it.id }, loaded = true, next = page.next)
        } catch (error: V2EXError) {
            if (generation == request) current.value = previous.copy(refreshing = false, error = error)
        } finally {
            if (generation == request && current.value.refreshing) current.value = previous.copy(refreshing = false)
        }
    }

    suspend fun loadMore() {
        val previous = current.value
        val from = previous.next ?: return
        if (previous.refreshing || loadingMore) return
        val request = generation
        loadingMore = true
        current.value = previous.copy(moreError = null)
        try {
            val page = find(query, previous.order, from)
            if (generation != request) return
            val hits = (previous.hits + page.hits).distinctBy { it.id }
            current.value = previous.copy(hits = hits, next = page.next, moreError = null)
        } catch (error: V2EXError) {
            if (generation == request) current.value = previous.copy(moreError = error)
        } finally {
            if (generation == request) loadingMore = false
        }
    }
}
