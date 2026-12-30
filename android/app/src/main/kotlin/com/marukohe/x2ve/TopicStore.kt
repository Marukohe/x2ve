package com.marukohe.x2ve

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.marukohe.x2ve.core.Conversation
import com.marukohe.x2ve.core.Reply
import com.marukohe.x2ve.core.ThreadRow
import com.marukohe.x2ve.core.TopicDetail
import com.marukohe.x2ve.core.V2EXError
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class TopicStore(val id: Int) : ViewModel() {
    var topic: TopicDetail? by mutableStateOf(null)
        private set
    var replies: List<Reply> by mutableStateOf(emptyList())
        private set
    /** What the reply list shows, arranged in [style]. */
    var rows: List<ThreadRow> by mutableStateOf(emptyList())
        private set
    var style by mutableStateOf(settings.replyStyle)
        private set
    var conversation by mutableStateOf(Conversation())
        private set
    var error: V2EXError? by mutableStateOf(null)
        private set
    var hasMore by mutableStateOf(false)
        private set
    var moreFailed by mutableStateOf(false)
        private set
    /** A short note that something was done. */
    var notice: String? by mutableStateOf(null)
    /** Why the last action failed. */
    var problem: String? by mutableStateOf(null)
    val reply = ReplyState(id, viewModelScope)

    private var pages: List<List<Reply>> = emptyList()
    private var page = 1
    private var allRows: List<ThreadRow> = emptyList()
    /** Replies in the tree whose answers are put away. */
    private var folded = emptySet<Int>()
    private var more: Job? = null
    private var action: Job? = null
    private var user = account.current?.username
    private var blocked = account.blocked
    private val early = TopicHeading.of(id)
    val heading: TopicHeading? get() = topic?.let { TopicHeading(it.title, it.author, it.avatar, it.node, it.date) } ?: early

    init {
        reply.sent = { notice = tr("Reply sent"); retry() }
        viewModelScope.launch {
            client.cachedTopic(id)?.let { show(it) }
            refresh()
        }
    }

    suspend fun refresh() {
        error = null
        try {
            val detail = client.topic(id)
            more?.cancel()
            show(detail)
            hasMore = detail.pageCount > 1
            moreFailed = false
            app.markRead(id)
        } catch (failure: V2EXError) { error = failure }
    }

    fun retry() { viewModelScope.launch { refresh() } }

    private suspend fun show(detail: TopicDetail) {
        page = 1
        pages = listOf(detail.replies)
        arrange()
        topic = detail
    }

    /** Rebuilds the threads without blocked users, away from the main thread. Each page forms its own threads. */
    private suspend fun arrange() {
        val pages = pages
        val style = settings.replyStyle
        val blocked = account.blocked.toSet()
        val visible = pages.map { page -> page.filter { it.author.lowercase() !in blocked } }
        val all = visible.flatten()
        val (talk, list) = withContext(Dispatchers.Default) { Conversation(all).let { talk -> talk to visible.flatMap { talk.rows(it, style) } } }
        if (pages !== this.pages || style != settings.replyStyle) return  // A newer one is on its way
        conversation = talk
        replies = all
        allRows = list
        this.style = style
        rows = Conversation.visible(list, folded)
    }

    fun styleChanged() {
        if (style == settings.replyStyle) return
        folded = emptySet()
        viewModelScope.launch { arrange() }
    }

    fun toggleFold(target: Reply) {
        folded = if (target.id in folded) folded - target.id else folded + target.id
        rows = Conversation.visible(allRows, folded)
    }

    fun loadMore() {
        if (!hasMore || more?.isActive == true) return
        moreFailed = false
        more = viewModelScope.launch {
            val result = try { client.topic(id, page + 1) } catch (_: V2EXError) { moreFailed = true; return@launch }
            val known = pages.flatten().mapTo(mutableSetOf()) { it.id }
            pages = pages + listOf(result.replies.filter { it.id !in known })
            page++
            arrange()
            hasMore = page < result.pageCount
        }
    }

    /** Signing in or out, and blocking someone, change what is shown. */
    fun accountChanged() {
        if (account.current?.username != user) { user = account.current?.username; retry() }
        if (account.blocked != blocked) {
            blocked = account.blocked
            reply.removeBlockedRecipients()
            viewModelScope.launch { arrange() }
        }
    }

    // Actions

    private fun run(success: String, work: suspend () -> Unit) {
        if (action?.isActive == true) return
        action = viewModelScope.launch {
            try { work(); notice = success }
            catch (_: V2EXError.LoginRequired) { app.showsSignIn = true }
            catch (failure: V2EXError) { problem = failure.text }
        }
    }

    fun thank(target: Reply?) = run(tr("Thanks sent")) {
        if (target == null) {
            client.thankTopic(id)
            topic = topic?.let { it.copy(access = it.access?.copy(thanked = true)) }
        } else {
            client.thankReply(target.id)
            pages = pages.map { page -> page.map { if (it.id == target.id) it.copy(thanked = true, thanks = it.thanks + 1) else it } }
            arrange()
        }
    }

    fun toggleFavorite() {
        val add = topic?.access?.favorited != true
        run(if (add) tr("Added to favorites") else tr("Removed from favorites")) {
            if (topic?.access == null) refresh()  // Right after signing in, or shown from the cache
            if (topic?.access == null) throw error ?: V2EXError.LoginRequired()
            val now = client.setFavorite(add, id)
            topic = topic?.let { it.copy(access = it.access?.copy(favorited = now)) }
        }
    }

    fun report() = run(tr("Reported to V2EX")) { client.report(id) }

    fun block(name: String) {
        account.block(name)
        accountChanged()
        notice = tr("Blocked %s", name)
    }
}
