package com.marukohe.x2ve

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.marukohe.x2ve.core.SearchHit
import com.marukohe.x2ve.core.SearchOrder
import com.marukohe.x2ve.core.SearchPiece
import com.marukohe.x2ve.core.V2EXError
import kotlinx.coroutines.launch

@Composable
fun SearchScreen(route: Route.Search, isList: Boolean, start: @Composable () -> Unit) {
    val results = route.results
    val state by results.state.collectAsState()
    val scope = rememberCoroutineScope()
    LaunchedEffect(results) { results.open() }
    val shown = state.hits.filterNot { account.isBlocked(it.author) }
    Column(Modifier.fillMaxSize().background(Palette.canvas)) {
        TopBar(route.query, start)
        Page({ results.search() }) {
            item("order") {
                Column(Modifier.readable().padding(horizontal = 20.dp)) {
                    Pills(listOf(tr("Best match") to SearchOrder.Relevance, tr("Newest") to SearchOrder.Newest),
                        state.order, Modifier.padding(top = 6.dp, bottom = 8.dp)) { order ->
                        if (state.order != order) scope.launch { results.search(order) }
                    }
                    Text(tr("Results from sov2ex.com"), Modifier.padding(vertical = 4.dp), color = Palette.soft, style = font(13))
                }
            }
            val error = state.error
            if (error != null && shown.isNotEmpty()) item {
                SearchFailure(tr("%s. Showing earlier content.", error.searchText)) { scope.launch { results.search() } }
            }
            items(shown, { it.id }) { SearchRow(it, isList) }
            val moreError = state.moreError
            when {
                state.next != null && moreError != null -> item {
                    SearchFailure(moreError.searchText) { scope.launch { results.loadMore() } }
                }
                state.next != null -> item {
                    Loading(24.dp)
                    // Scrolling away should not cancel a page already being fetched.
                    LaunchedEffect(results, state.next, state.refreshing) {
                        if (!state.refreshing) scope.launch { results.loadMore() }
                    }
                }
                shown.isEmpty() -> item {
                    when {
                        error != null -> Status(error.searchText) { scope.launch { results.search() } }
                        state.loaded -> Status(tr("No matching topic"))
                        else -> Loading()
                    }
                }
            }
        }
    }
}

private val V2EXError.searchText: String get() = when (this) {
    is V2EXError.Offline -> tr("Cannot reach sov2ex.com. Check your network")
    is V2EXError.RateLimited -> text
    else -> tr("Search is not available right now. Try again later")
}

@Composable
private fun SearchFailure(message: String, retry: () -> Unit) {
    Column(Modifier.readable().padding(horizontal = 20.dp, vertical = 16.dp), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
        Text(message, color = Palette.soft, style = font(14))
        SmallButton(tr("Retry"), retry)
    }
}

@Composable
private fun SearchRow(hit: SearchHit, isList: Boolean) {
    val isOpen = isList && app.path.firstOrNull() == Route.Topic(hit.id)
    val title = marked(hit.title)
    Column(Modifier.readable()) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 8.dp).clip(RoundedCornerShape(14.dp))
            .background(if (isOpen) Palette.selected else Palette.canvas)
            .clickable(role = Role.Button) {
                TopicHeading.remember(hit.id, title.text)
                app.open(Route.Topic(hit.id), isList)
            }.padding(horizontal = 12.dp, vertical = 14.dp), Arrangement.spacedBy(6.dp)) {
            Text(title, color = if (app.isRead(hit.id) && !isOpen) Palette.soft else Palette.ink, style = font(17, spacing = 1.38f))
            if (hit.excerpt.isNotEmpty()) {
                Text(marked(hit.excerpt, if (hit.isReply) tr("Reply") + " · " else ""), color = Palette.soft,
                    maxLines = 3, overflow = TextOverflow.Ellipsis, style = font(14))
            }
            val replies = if (hit.replies > 0) tr("%s replies", hit.replies) else null
            Text(listOfNotNull(hit.author.ifEmpty { null }, hit.date?.ago, replies).joinToString(" · "),
                color = Palette.soft, maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(13))
        }
        Hairline(Modifier.padding(horizontal = 20.dp))
    }
}

@Composable
private fun marked(pieces: List<SearchPiece>, prefix: String = ""): AnnotatedString {
    val match = SpanStyle(color = Palette.accent)
    return buildAnnotatedString {
        append(prefix)
        for (part in pieces) {
            if (part.isMatch) withStyle(match) { append(part.text) } else append(part.text)
        }
    }
}
