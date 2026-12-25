package com.marukohe.x2ve

import android.content.ClipData
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.ClipEntry
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.marukohe.x2ve.core.Feed
import com.marukohe.x2ve.core.Member
import com.marukohe.x2ve.core.MemberReply
import com.marukohe.x2ve.core.V2EXError
import com.marukohe.x2ve.core.plainText
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.time.Instant

class MemberStore(val name: String) : ViewModel() {
    val topics = FeedStore(Feed.Member(name))
    var member: Member? by mutableStateOf(null)
        private set
    var error: V2EXError? by mutableStateOf(null)
        private set
    var replies: List<MemberReply> by mutableStateOf(emptyList())
        private set
    var repliesError: V2EXError? by mutableStateOf(null)
        private set
    var repliesLoaded by mutableStateOf(false)
        private set
    var hasMoreReplies by mutableStateOf(false)
        private set
    private var page = 1
    private var more: Job? = null

    init {
        addCloseable { topics.viewModelScope.coroutineContext[Job]?.cancel() }
        viewModelScope.launch {
            member = client.cachedMember(name)
            loadMember()
        }
    }

    private suspend fun loadMember() {
        error = null
        try { member = client.member(name) } catch (failure: V2EXError) { error = failure }
    }

    suspend fun refresh(wantsReplies: Boolean) {
        val info = viewModelScope.launch { loadMember() }
        if (wantsReplies) loadReplies() else topics.refresh()
        info.join()
    }

    fun retry() { viewModelScope.launch { loadMember() }; topics.retry() }

    suspend fun loadReplies() {
        repliesError = null
        try {
            val result = client.memberReplies(name)
            more?.cancel()
            show(result.replies)
            page = 1
            hasMoreReplies = result.pageCount > 1
            repliesLoaded = true
        } catch (failure: V2EXError) { repliesError = failure }
    }

    private fun show(list: List<MemberReply>) { list.forEach { TopicHeading.remember(it.topicID, it.topicTitle, it.node) }; replies = list }

    fun loadMoreReplies() {
        if (!hasMoreReplies || more?.isActive == true) return
        more = viewModelScope.launch {
            val result = try { client.memberReplies(name, page + 1) } catch (_: V2EXError) { return@launch }
            // A new reply pushes the last one of this page onto the next.
            show(replies + result.replies.filter { it !in replies })
            page++
            hasMoreReplies = page < result.pageCount
        }
    }
}

@Composable
fun MemberScreen(name: String, isRoot: Boolean) {
    val store = viewModel(key = "member $name") { MemberStore(name) }
    val scope = rememberCoroutineScope()
    var showsReplies by remember { mutableStateOf(false) }
    var showsActions by remember { mutableStateOf(false) }
    val side = Modifier.readable().fillMaxWidth().padding(horizontal = 20.dp)
    LaunchedEffect(account.current?.username) { store.topics.accountChanged(account.current?.username) }

    Column(Modifier.fillMaxSize().background(Palette.canvas)) {
        TopBar("", { if (!isRoot) BackButton() }) { BarButton("more_horiz", tr("More")) { showsActions = true } }
        Page({ store.refresh(showsReplies) }) {
            val error = store.error
            if (store.member == null && error != null) { item { Status(error.text, error is V2EXError.LoginRequired, store::retry) }; return@Page }
            item("header") { Header(name, store.member, side.padding(top = 6.dp, bottom = 20.dp)) }
            if (account.isBlocked(name)) {
                item { Column(Modifier.padding(vertical = 70.dp), Arrangement.spacedBy(14.dp), Alignment.CenterHorizontally) {
                    Text(tr("You blocked this user"), color = Palette.soft, style = font(16))
                    SmallButton(tr("Unblock")) { account.unblock(name) }
                } }
                return@Page
            }
            item("tabs") { Pills(listOf(tr("Topics") to false, tr("Replies") to true), showsReplies, side.padding(bottom = 8.dp)) { showsReplies = it } }
            if (showsReplies) {
                itemsIndexed(store.replies) { _, reply -> ReplyRow(reply) }
                val failure = store.repliesError
                if (store.replies.isNotEmpty()) { if (store.hasMoreReplies) item { Loading(24.dp); LaunchedEffect(store.replies.size) { store.loadMoreReplies() } } }
                else item {
                    if (failure != null) Status(failure.text) { scope.launch { store.loadReplies() } }
                    else if (store.repliesLoaded) Status(tr("No replies yet"))
                    else { Loading(90.dp); LaunchedEffect(Unit) { store.loadReplies() } }
                }
            } else {
                val topics = store.topics
                topics(topics.topics, showsNode = true, showsAuthor = false) { topics.loadMore() }
                val failure = topics.error
                if (topics.topics.isNotEmpty()) { if (topics.hasMore) item { Loading(24.dp); LaunchedEffect(topics.topics.size) { topics.loadMore() } } }
                else item {
                    // Hidden topics are a choice, not a failure.
                    if (failure is V2EXError.Hidden) Status(failure.text)
                    else if (failure != null) Status(failure.text, failure is V2EXError.LoginRequired, topics::retry)
                    else if (topics.loaded) Status(tr("No topics here yet")) else Loading(90.dp)
                }
            }
        }
    }
    if (showsActions) MemberActions(name) { showsActions = false }
}

@Composable
private fun Header(name: String, member: Member?, modifier: Modifier) {
    val open = LocalOpenLink.current
    Column(modifier, Arrangement.spacedBy(16.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
            Avatar(member?.avatar ?: MemberAvatars.known[name], 72.dp)
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(member?.name ?: name, Modifier.weight(1f, fill = false).semantics { heading() }, color = Palette.ink, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        style = font(22, FontWeight.SemiBold))
                    if (member?.isModerator == true) Text(tr("Moderator"), color = Palette.accent, style = font(12, FontWeight.Medium))
                    if (member?.isPro == true) Text("PRO", color = Palette.accent, style = font(12, FontWeight.Medium))
                }
                // Holds its line while loading, so nothing below moves.
                Text(listOfNotNull(member?.number?.let { tr("Member #%s", it.toString()) }, member?.joined?.let { tr("joined %s", it.day) }).joinToString(" · ").ifEmpty { " " },
                    color = Palette.soft, style = font(13))
            }
        }
        if (member == null) return@Column
        if (member.tagline.isNotEmpty()) Text(member.tagline, color = Palette.ink, style = font(16, spacing = 1.45f))
        if (member.work.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
            Symbol("apartment", 17, Palette.soft)
            Text(member.work, color = Palette.soft, style = font(14))
        }
        if (member.bio.isNotEmpty()) RichContent(member.bio, 16)
        if (member.links.isNotEmpty()) Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) {
            for (link in member.links) Row(Modifier.clip(CircleShape).background(Palette.subtle).clickable(role = Role.Button) { open(link.url) }
                .padding(horizontal = 13.dp, vertical = 9.dp), Arrangement.spacedBy(5.dp)) {
                if (link.title.isNotEmpty()) Text(link.title, color = Palette.soft, maxLines = 1, style = font(13))
                Text(link.text, color = Palette.ink, maxLines = 1, style = font(13))
            }
        }
    }
}

@Composable
private fun ReplyRow(reply: MemberReply) {
    Column(Modifier.readable()) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 8.dp).clip(RoundedCornerShape(14.dp)).clickable(role = Role.Button) { app.open(Route.Topic(reply.topicID)) }
            .padding(horizontal = 12.dp, vertical = 14.dp), Arrangement.spacedBy(7.dp)) {
            Text(reply.content.plainText(tr("[image]")), color = Palette.ink, maxLines = 6, overflow = TextOverflow.Ellipsis, style = font(16, spacing = 1.45f))
            Text(reply.topicTitle, color = Palette.soft, maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(13))
            Text(listOfNotNull(reply.node?.title, reply.age?.let { Instant.now().minusSeconds(it.toLong()).ago } ?: reply.ago).joinToString(" · "), color = Palette.soft, maxLines = 1, style = font(12))
        }
        Hairline(Modifier.padding(horizontal = 20.dp))
    }
}

@Composable
private fun MemberActions(name: String, close: () -> Unit) {
    val context = LocalContext.current
    val clipboard = LocalClipboard.current
    val scope = rememberCoroutineScope()
    val url = "https://www.v2ex.com/member/$name"
    Sheet(name, close) { sheet ->
        ActionList(listOfNotNull(
            ActionItem("link", tr("Copy link")) { scope.launch { clipboard.setClipEntry(ClipEntry(ClipData.newPlainText(url, url))); sheet.close {} } },
            ActionItem("open_in_browser", tr("Open in browser")) { sheet.close { openOutside(context, url) } },
            when {
                account.isMe(name) -> null
                account.isBlocked(name) -> ActionItem("block", tr("Unblock")) { sheet.close { account.unblock(name) } }
                else -> ActionItem("block", tr("Block %s", name)) { sheet.close { account.block(name) } }
            },
        ))
    }
}
