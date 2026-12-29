package com.marukohe.x2ve

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.marukohe.x2ve.core.AccountNotification
import com.marukohe.x2ve.core.Balance
import com.marukohe.x2ve.core.DailyReward
import com.marukohe.x2ve.core.V2EXError
import com.marukohe.x2ve.core.plainText
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

@Composable
fun AccountSheet(close: () -> Unit) {
    val user = account.current ?: return close()
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    var daily by remember { mutableStateOf<DailyReward?>(null) }
    /** Coins collected just now. */
    var gained by remember { mutableIntStateOf(0) }
    var isClaiming by remember { mutableStateOf(false) }
    var showsCheck by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { daily = try { client.daily() } catch (_: V2EXError) { null } }
    fun claim() {
        if (isClaiming || daily?.isClaimed == true) return
        isClaiming = true
        scope.launch {
            try {
                val before = daily?.balance?.total
                val after = client.claimDaily()
                val total = after.balance?.total
                if (before != null && total != null) gained = maxOf(0, total - before)
                daily = after
                view.tick()
            } catch (_: V2EXError.Challenged) { showsCheck = true
            } catch (error: V2EXError) { problem = error.text } finally { isClaiming = false }
        }
    }
    val state = daily
    val detail = when {
        isClaiming -> "…"
        gained > 0 -> tr("+%s bronze", gained)
        state == null -> null
        !state.isClaimed -> tr("Collect")
        else -> state.days?.let { tr("%s days in a row", it) } ?: tr("Collected")
    }
    problem?.let { Problem(it) { problem = null } }
    if (showsCheck) DailyCheckSheet({ showsCheck = false }) { result ->
        when (result) {
            is DailyCheckModel.Result.Collected -> { daily = result.reward; gained = result.gained; view.tick() }
            is DailyCheckModel.Result.Failed -> problem = result.error.text
        }
    }
    Sheet(tr("Account"), close) { sheet ->
        fun go(route: Route) = sheet.close { app.show(route) }
        Column(Modifier.align(Alignment.CenterHorizontally).padding(bottom = 10.dp).clip(cardShape).clickable(onClickLabel = tr("%s's page", user.username), role = Role.Button) {
            user.avatar?.let { MemberAvatars.known[user.username] = it }
            go(Route.Member(user.username))
        }.padding(horizontal = 30.dp, vertical = 14.dp), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
            Avatar(user.avatar, 64.dp)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(user.username, color = Palette.ink, style = font(18, FontWeight.SemiBold))
                Symbol("chevron_right", 20, Palette.soft)
            }
            // Holds its line while loading, so nothing below moves.
            Text(state?.balance?.text ?: " ", color = Palette.soft, style = font(13))
        }
        ActionList(listOf(
            ActionItem("redeem", tr("Daily reward"), detail) { claim() },
            ActionItem("notifications", tr("Notifications"), if (account.unread > 0) "${account.unread}" else null) { go(Route.Notifications) },
            ActionItem("bookmark", tr("Favorites")) { go(Route.Favorites) },
            ActionItem("logout", tr("Sign out")) { sheet.close { account.signOut() } },
        ))
    }
}

private val Balance.text: String
    get() = listOfNotNull(if (gold > 0) tr("%s gold", gold) else null, if (silver > 0) tr("%s silver", silver) else null, tr("%s bronze", bronze)).joinToString(" · ")

class NotificationStore : ViewModel() {
    var items: List<AccountNotification> by mutableStateOf(emptyList())
        private set
    var loaded by mutableStateOf(false)
        private set
    var error: V2EXError? by mutableStateOf(null)
        private set
    var hasMore by mutableStateOf(false)
        private set
    private var page = 1
    private var more: Job? = null

    private fun show(list: List<AccountNotification>) { list.forEach { item -> item.topicID?.let { TopicHeading.remember(it, item.topicTitle) } }; items = list }

    suspend fun refresh() {
        error = null
        try {
            val result = client.notifications()
            more?.cancel()
            show(result.items)
            page = 1
            hasMore = result.pageCount > 1
            loaded = true
            account.unread = 0  // Opening the page marks everything as read on the site
        } catch (failure: V2EXError) { error = failure }
    }

    fun retry() { viewModelScope.launch { refresh() } }

    fun loadMore() {
        if (!hasMore || more?.isActive == true) return
        more = viewModelScope.launch {
            val result = try { client.notifications(page + 1) } catch (_: V2EXError) { return@launch }
            val known = items.mapTo(mutableSetOf()) { it.id }
            show(items + result.items.filter { it.id !in known })
            page++
            hasMore = page < result.pageCount
        }
    }
}

@Composable
fun NotificationsScreen(isList: Boolean, start: @Composable () -> Unit) {
    val store = viewModel { NotificationStore() }
    LaunchedEffect(account.current?.username) { store.refresh() }
    val visible = store.items.filter { !account.isBlocked(it.author) }
    Column(Modifier.fillMaxSize().background(Palette.canvas)) {
        TopBar(tr("Notifications"), start)
        Page(store::refresh) {
            val error = store.error
            if (store.items.isEmpty()) item {
                if (error != null) Status(error.text, error is V2EXError.LoginRequired, store::retry)
                else if (store.loaded) Status(tr("No notifications yet")) else Loading()
            }
            items(visible, { it.id }) { NotificationRow(it, isList) }
            if (store.hasMore) item { Loading(24.dp); LaunchedEffect(store.items.size) { store.loadMore() } }
        }
    }
}

@Composable
private fun NotificationRow(item: AccountNotification, isList: Boolean) {
    val topic = item.topicID
    Column(Modifier.readable()) {
        Row(Modifier.padding(horizontal = 8.dp).clip(RoundedCornerShape(14.dp)).clickable(topic != null, role = Role.Button) { if (topic != null) app.open(Route.Topic(topic), isList) }
            .padding(horizontal = 12.dp, vertical = 14.dp), Arrangement.spacedBy(12.dp)) {
            MemberButton(item.author, item.avatar) { Avatar(item.avatar, 36.dp) }
            Column(Modifier.weight(1f), Arrangement.spacedBy(6.dp)) {
                Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(7.dp)) {
                    Text(item.author, Modifier.weight(1f, fill = false), color = Palette.ink, maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(14, FontWeight.Medium))
                    Text(when (item.kind) {
                        AccountNotification.Kind.Reply -> tr("replied to you")
                        AccountNotification.Kind.Mention -> tr("mentioned you")
                        AccountNotification.Kind.Thank -> tr("thanked you")
                        AccountNotification.Kind.Favorite -> tr("saved your topic")
                        AccountNotification.Kind.Other -> ""
                    } + " · " + (item.date?.ago ?: item.ago), color = Palette.soft, maxLines = 1, style = font(13))
                }
                if (item.content.isNotEmpty()) Text(item.content.plainText(tr("[image]")), color = Palette.ink, maxLines = 4, overflow = TextOverflow.Ellipsis, style = font(16, spacing = 1.45f))
                Text(item.topicTitle, color = Palette.soft, maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(13))
            }
        }
        Hairline(Modifier.padding(start = 68.dp, end = 20.dp))
    }
}
