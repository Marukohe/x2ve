@file:OptIn(ExperimentalMaterial3Api::class)

package com.marukohe.x2ve

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.marukohe.x2ve.core.Feed
import com.marukohe.x2ve.core.NodeRef
import com.marukohe.x2ve.core.TopicSummary
import com.marukohe.x2ve.core.V2EXError
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** The topics of a feed, a page at a time. */
class FeedStore(val feed: Feed) : ViewModel() {
    var topics: List<TopicSummary> by mutableStateOf(emptyList())
        private set
    var error: V2EXError? by mutableStateOf(null)
        private set
    var loaded by mutableStateOf(false)
        private set
    var hasMore by mutableStateOf(false)
        private set
    private var page = 1
    private var more: Job? = null
    private var user = account.current?.username

    init {
        viewModelScope.launch {
            client.cachedTopics(feed)?.let { if (topics.isEmpty()) show(it.topics) }
            refresh()
        }
    }

    private fun show(list: List<TopicSummary>) { TopicHeading.remember(list); topics = list }

    suspend fun refresh() {
        error = null
        try {
            val result = client.topics(feed)
            more?.cancel()
            show(result.topics)
            page = 1
            hasMore = result.pageCount > 1
            loaded = true
        } catch (problem: V2EXError) { error = problem }
    }

    fun retry() { viewModelScope.launch { refresh() } }

    /** Signing in or out changes what the site shows. */
    fun accountChanged(name: String?) { if (name != user) { user = name; retry() } }

    fun loadMore() {
        if (!hasMore || more?.isActive == true) return
        more = viewModelScope.launch {
            val result = try { client.topics(feed, page + 1) } catch (_: V2EXError) { return@launch }
            // If new replies arrive while paging, the same topic can appear on two pages.
            val known = topics.mapTo(mutableSetOf()) { it.id }
            show(topics + result.topics.filter { it.id !in known })
            page++
            hasMore = page < result.pageCount
        }
    }
}

/** The bar at the top of every page. */
@Composable
fun TopBar(title: String, start: @Composable () -> Unit = {}, end: @Composable () -> Unit = {}) {
    Box(Modifier.fillMaxWidth().background(Palette.canvas).statusBarsPadding().height(54.dp).padding(horizontal = 6.dp), contentAlignment = Alignment.Center) {
        Text(title, Modifier.padding(horizontal = 100.dp).semantics { heading() }, color = Palette.ink, maxLines = 1, overflow = TextOverflow.Ellipsis,
            style = font(17, FontWeight.SemiBold))
        Row(Modifier.align(Alignment.CenterStart)) { start() }
        Row(Modifier.align(Alignment.CenterEnd)) { end() }
    }
}

@Composable
fun BackButton() = BarButton("arrow_back", tr("Back")) { app.back() }

/** A list under a bar, with pull to refresh and room for the system's bars. */
@Composable
fun Page(refresh: suspend () -> Unit, state: LazyListState = rememberLazyListState(), modifier: Modifier = Modifier, bottom: Int = 24, content: LazyListScope.() -> Unit) {
    val scope = rememberCoroutineScope()
    var isRefreshing by remember { mutableStateOf(false) }
    val pull = rememberPullToRefreshState()
    PullToRefreshBox(isRefreshing, { scope.launch { isRefreshing = true; try { refresh() } finally { isRefreshing = false } } }, modifier.fillMaxSize(), pull,
        Alignment.TopCenter, indicator = {
            PullToRefreshDefaults.Indicator(pull, isRefreshing, Modifier.align(Alignment.TopCenter), containerColor = Palette.card, color = Palette.accent)
        }) {
        val bars = WindowInsets.navigationBars.asPaddingValues()
        LazyColumn(Modifier.fillMaxSize(), state, PaddingValues(bottom = bars.calculateBottomPadding() + bottom.dp), horizontalAlignment = Alignment.CenterHorizontally, content = content)
    }
}

@Composable
fun FeedScreen(feed: Feed, isList: Boolean, start: @Composable () -> Unit = {}) {
    val store = viewModel(key = "feed $feed") { FeedStore(feed) }
    LaunchedEffect(account.current?.username) { store.accountChanged(account.current?.username) }
    val topics = store.topics.filter { !account.isBlocked(it.author) }
    // The favorites are topics and nodes.
    val isFavorites = feed == Feed.Favorites
    var showsNodes by rememberSaveable { mutableStateOf(false) }
    if (isFavorites) LaunchedEffect(Unit) { app.syncNodes(force = true) }
    Column(Modifier.fillMaxSize().background(Palette.canvas)) {
        TopBar(feed.title, start) {
            if (feed is Feed.Node) {
                val isPinned = app.isPinned(feed.node)
                BarButton("star", if (isPinned) tr("Remove from sidebar") else tr("Pin to sidebar"), color = if (isPinned) Palette.accent else Palette.ink, isFilled = isPinned) {
                    app.togglePin(feed.node)
                }
            }
            if (!isFavorites) BarButton("edit_square", tr("New topic")) { app.compose((feed as? Feed.Node)?.node) }
        }
        Page({ if (isFavorites) app.syncNodes(force = true); store.refresh() }) {
            if (isFavorites) item("tabs") {
                Pills(listOf(tr("Topics") to false, tr("Nodes") to true), showsNodes, Modifier.readable().padding(start = 20.dp, end = 20.dp, top = 6.dp, bottom = 8.dp)) { showsNodes = it }
            }
            if (showsNodes) {
                if (app.pinned.isEmpty()) item { Status(tr("No nodes here yet")) }
                items(app.pinned, { it.name }) { FavoriteNode(it) }
                return@Page
            }
            store.error?.let { error ->
                if (topics.isEmpty()) item { Status(error.text, error is V2EXError.LoginRequired, store::retry) } else item { Earlier(error) }
            }
            topics(topics, showsNode = feed !is Feed.Node, isList = isList) { store.loadMore() }
            if (topics.isEmpty() && store.error == null) item { if (store.loaded) Status(tr("No topics here yet")) else Loading() }
            if (store.hasMore) item { Loading(24.dp); LaunchedEffect(topics.size) { store.loadMore() } }
        }
    }
}

/** One of the nodes that are also in the sidebar. */
@Composable
private fun FavoriteNode(node: NodeRef) {
    Column(Modifier.readable()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            // Beside the page, the list itself changes to the node, as it does from the sidebar.
            Row(Modifier.weight(1f).clickable(role = Role.Button) { if (app.isWide) app.select(Feed.Node(node)) else app.open(Route.Node(node)) }.heightIn(min = 54.dp).padding(start = 20.dp),
                Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                Box(Modifier.size(26.dp), contentAlignment = Alignment.Center) { NodeIcon(node) }
                Text(node.title, Modifier.weight(1f), color = Palette.ink, maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(17))
                if (node.name !in app.siteNodes) Text(tr("Only on this device"), color = Palette.soft, style = font(13))
            }
            BarButton("star", tr("Remove %s from favorites", node.title), Modifier.padding(horizontal = 4.dp), Palette.accent, isFilled = true) { app.togglePin(node) }
        }
        Hairline(Modifier.padding(start = 58.dp, end = 20.dp))
    }
}

/** Says that what follows is from an earlier visit. */
@Composable
fun Earlier(error: V2EXError) = Text(tr("%s. Showing earlier content.", error.text), Modifier.padding(horizontal = 20.dp, vertical = 10.dp), color = Palette.soft, style = font(13))

fun LazyListScope.topics(topics: List<TopicSummary>, showsNode: Boolean, showsAuthor: Boolean = true, isList: Boolean = false, nearEnd: () -> Unit) {
    itemsIndexed(topics, { _, topic -> topic.id }, { _, _ -> "topic" }) { index, topic ->
        if (index == topics.size - 10) LaunchedEffect(topics.size) { nearEnd() }
        TopicRow(topic, showsNode, showsAuthor, isList)
    }
}

@Composable
private fun TopicRow(topic: TopicSummary, showsNode: Boolean, showsAuthor: Boolean, isList: Boolean) {
    // Marks the topic shown beside the list.
    val isOpen = isList && app.isWide && app.path.firstOrNull() == Route.Topic(topic.id)
    val shape = RoundedCornerShape(14.dp)
    Column(Modifier.readable()) {
        Row(Modifier.padding(horizontal = 8.dp).clip(shape).background(if (isOpen) Palette.selected else Palette.canvas)
            .clickable(role = Role.Button) { app.open(Route.Topic(topic.id), isList) }.padding(horizontal = 12.dp, vertical = 14.dp), Arrangement.spacedBy(12.dp)) {
            if (showsAuthor) MemberButton(topic.author, topic.avatar) { Avatar(topic.avatar, 36.dp) }
            Column(Modifier.weight(1f), Arrangement.spacedBy(6.dp)) {
                Text(topic.title, color = if (app.isRead(topic.id) && !isOpen) Palette.soft else Palette.ink, style = font(17, spacing = 1.38f))
                Text(listOfNotNull(topic.node?.title.takeIf { showsNode }, topic.author.takeIf { showsAuthor }, topic.lastActive?.ago).joinToString(" · "),
                    color = Palette.soft, maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(13))
            }
            if (topic.replies > 0) {
                val label = tr("%s replies", topic.replies)
                Text("${topic.replies}", Modifier.padding(top = 3.dp).semantics { contentDescription = label }, color = Palette.soft, style = font(13, FontWeight.Medium))
            }
        }
        Hairline(Modifier.padding(start = if (showsAuthor) 68.dp else 20.dp, end = 20.dp))
    }
}

/** Opens a member's page. Goes through links, so it also works inside sheets. */
@Composable
fun MemberButton(name: String, avatar: String?, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val open = LocalOpenLink.current
    val label = tr("%s's page", name)
    Box(modifier.clip(RoundedCornerShape(8.dp)).clickable(name.isNotEmpty(), role = Role.Button) {
        if (avatar != null) MemberAvatars.known[name] = avatar
        open("https://www.v2ex.com/member/$name")
    }.semantics { contentDescription = label }, contentAlignment = Alignment.Center) { content() }
}
