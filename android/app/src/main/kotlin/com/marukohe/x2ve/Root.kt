package com.marukohe.x2ve

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.Text
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.navigation3.rememberViewModelStoreNavEntryDecorator
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.rememberSaveableStateHolderNavEntryDecorator
import androidx.navigation3.ui.NavDisplay
import com.marukohe.x2ve.core.Feed
import com.marukohe.x2ve.core.HomeTab
import kotlinx.coroutines.delay

@Composable
fun Root() {
    val configuration = LocalConfiguration.current
    // A phone on its side is wide but too low for columns.
    val isWide = configuration.screenWidthDp >= 720 && configuration.screenHeightDp >= 480
    if (app.isWide != isWide) app.layoutChanged(isWide)
    var image by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(account.current?.username) { app.syncNodes(force = true) }
    LaunchedEffect(app.drawerOpen) { if (app.drawerOpen) app.syncNodes() }
    CompositionLocalProvider(LocalOpenLink provides rememberLinks(fromList = false), LocalShowImage provides { image = it }) {
        Box(Modifier.fillMaxSize().background(Palette.canvas)) {
            if (isWide) Columns(hasRoom = configuration.screenWidthDp >= 1000) else Phone()
        }
        if (app.showsNodes) NodesSheet({ app.showsNodes = false })
        if (app.showsSettings) SettingsSheet { app.showsSettings = false }
        if (app.showsAccount) AccountSheet { app.showsAccount = false }
        if (app.composes) ComposeSheet { app.composes = false }
        if (app.showsSignIn) SignInSheet { app.showsSignIn = false }
        image?.let { ImageViewer(it) { image = null } }
        app.nodeProblem?.let { Problem(it) { app.nodeProblem = null } }
    }
}

@Composable
private fun rememberLinks(fromList: Boolean): (String) -> Unit {
    val context = LocalContext.current
    val toolbar = Palette.canvas
    return remember(context, toolbar, fromList) { { url -> route(url)?.let { app.open(it, fromList) } ?: openPage(context, url, toolbar) } }
}

/** Links inside a sheet close it before they open. */
@Composable
fun ClosingLinks(sheet: SheetControl, content: @Composable () -> Unit) {
    val open = LocalOpenLink.current
    CompositionLocalProvider(LocalOpenLink provides { url -> sheet.close { open(url) } }, content = content)
}

@Composable
private fun Phone() {
    val drawer = rememberDrawerState(if (app.drawerOpen) DrawerValue.Open else DrawerValue.Closed)
    val view = LocalView.current
    LaunchedEffect(app.drawerOpen) { if (app.drawerOpen) drawer.open() else drawer.close() }
    LaunchedEffect(drawer) { snapshotFlow { drawer.currentValue }.collect { app.drawerOpen = it == DrawerValue.Open } }
    LaunchedEffect(drawer) { snapshotFlow { drawer.targetValue }.collect { if (drawer.isAnimationRunning) view.tick() } }
    PreparesSignIn(app.drawerOpen)
    ModalNavigationDrawer({
        Sidebar(Modifier.width(300.dp).fillMaxHeight().clip(RoundedCornerShape(topEnd = 28.dp, bottomEnd = 28.dp)).background(Palette.grouped))
    }, drawerState = drawer, gesturesEnabled = app.path.isEmpty(), scrimColor = Color(0x59000000)) {
        val stack by remember { derivedStateOf { listOf(Route.Home) + app.path } }
        Pages(stack)
    }
    BackHandler(app.drawerOpen) { app.drawerOpen = false }
}

@Composable
private fun PreparesSignIn(isWanted: Boolean) {
    val context = LocalContext.current
    LaunchedEffect(isWanted, account.current) {
        // Starting a web view takes a while, so let the sidebar finish moving first.
        if (isWanted && account.current == null) { delay(600); SignInModel.prepare(context) }
    }
}

/** Sidebar, list and page side by side. Without room for all three, the sidebar slides over the list. */
@Composable
private fun Columns(hasRoom: Boolean) {
    PreparesSignIn(true)
    val list = app.list
    BackHandler(app.path.size == 1 || (app.path.isEmpty() && list != null)) { if (app.path.isNotEmpty()) app.path.clear() else app.list = null }
    Row(Modifier.fillMaxSize()) {
        if (hasRoom) Sidebar(Modifier.width(264.dp).fillMaxHeight().background(Palette.grouped))
        CompositionLocalProvider(LocalOpenLink provides rememberLinks(fromList = true)) {
            Box(Modifier.width(if (hasRoom) 380.dp else 340.dp).fillMaxHeight()) {
                val menu: @Composable () -> Unit = { if (!hasRoom) MenuButton() }
                key(list ?: app.feed) {
                    when (list) {
                        is Route.Node -> FeedScreen(Feed.Node(list.node), true, menu)
                        is Route.Search -> SearchScreen(list, true, menu)
                        Route.Favorites -> FeedScreen(Feed.Favorites, true, menu)
                        Route.Notifications -> NotificationsScreen(true, menu)
                        else -> FeedScreen(app.feed, true, menu)
                    }
                }
            }
        }
        Box(Modifier.width(0.7.dp).fillMaxHeight().background(Palette.line))
        Box(Modifier.weight(1f).fillMaxHeight(), contentAlignment = Alignment.Center) {
            if (app.path.isEmpty()) Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Symbol("forum", 40, Palette.soft)
                Text(tr("Choose a topic"), color = Palette.soft, style = font(16))
            } else Pages(app.path)
        }
    }
    if (hasRoom) return
    AnimatedVisibility(app.drawerOpen, enter = fadeIn(), exit = fadeOut()) {
        Box(Modifier.fillMaxSize().background(Color(0x40000000)).clickable(remember { MutableInteractionSource() }, null) { app.drawerOpen = false })
    }
    AnimatedVisibility(app.drawerOpen, enter = slideInHorizontally { -it }, exit = slideOutHorizontally { -it }) {
        Sidebar(Modifier.width(280.dp).fillMaxHeight().clip(RoundedCornerShape(topEnd = 24.dp, bottomEnd = 24.dp)).background(Palette.grouped))
    }
    BackHandler(app.drawerOpen) { app.drawerOpen = false }
}

@Composable
private fun MenuButton() {
    Box {
        BarButton("menu", tr("Open sidebar")) { app.drawerOpen = true }
        if (account.unread > 0) Box(Modifier.align(Alignment.TopEnd).padding(10.dp).size(8.dp).background(Palette.accent, CircleShape))
    }
}

@Composable
private fun Pages(stack: List<Route>) {
    val slide = tween<androidx.compose.ui.unit.IntOffset>(320)
    val fade = tween<Float>(200)
    NavDisplay(stack, Modifier.fillMaxSize().background(Palette.canvas), onBack = { app.back() },
        entryDecorators = listOf(rememberSaveableStateHolderNavEntryDecorator(), rememberViewModelStoreNavEntryDecorator()),
        transitionSpec = { slideInHorizontally(slide) { it } togetherWith slideOutHorizontally(slide) { -it / 4 } + fadeOut(fade) },
        popTransitionSpec = { slideInHorizontally(slide) { -it / 4 } + fadeIn(fade) togetherWith slideOutHorizontally(slide) { it } },
        predictivePopTransitionSpec = { slideInHorizontally(slide) { -it / 4 } + fadeIn(fade) togetherWith slideOutHorizontally(slide) { it } }) { route ->
        NavEntry(route) {
            val isRoot = app.isWide && app.path.size <= 1
            val back: @Composable () -> Unit = { if (!isRoot) BackButton() }
            when (route) {
                Route.Home -> key(app.feed) { FeedScreen(app.feed, false) { MenuButton() } }
                is Route.Topic -> TopicScreen(route.id, isRoot)
                is Route.Node -> FeedScreen(Feed.Node(route.node), false, back)
                is Route.Search -> SearchScreen(route, false, back)
                Route.Favorites -> FeedScreen(Feed.Favorites, false, back)
                Route.Notifications -> NotificationsScreen(false, back)
                is Route.Member -> MemberScreen(route.name, isRoot)
            }
        }
    }
}

@Composable
private fun Sidebar(modifier: Modifier) {
    val view = LocalView.current
    fun choose(feed: Feed) { view.tick(); app.select(feed) }
    Column(modifier.statusBarsPadding().navigationBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(start = 22.dp, end = 18.dp, top = 12.dp, bottom = 12.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            Text("x2ve", color = Palette.ink, style = font(24, FontWeight.SemiBold))
            RoundButton("search", tr("Search")) { app.showsNodes = true }
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 10.dp), Arrangement.spacedBy(2.dp)) {
            for (tab in HomeTab.entries) SidebarRow(tab.title, app.list == null && app.feed == Feed.Tab(tab), { choose(Feed.Tab(tab)) }) { Symbol(tab.icon, 22) }
            Hairline(Modifier.padding(horizontal = 12.dp, vertical = 10.dp))
            for (node in app.pinned) SidebarRow(node.title, app.list == null && app.feed == Feed.Node(node), { choose(Feed.Node(node)) }) { NodeIcon(node) }
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).clickable(role = Role.Button) { app.showsNodes = true }.padding(12.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
                Text(tr("All nodes"), color = Palette.soft, style = font(15))
                Symbol("chevron_right", 18, Palette.soft)
            }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            RoundButton("settings", tr("Settings")) { app.showsSettings = true }
            AccountButton()
        }
    }
}

@Composable
private fun SidebarRow(title: String, isSelected: Boolean, choose: () -> Unit, icon: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(if (isSelected) Palette.selected else Color.Transparent)
        .selectable(isSelected, role = Role.Tab, onClick = choose).heightIn(min = 46.dp).padding(horizontal = 12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Box(Modifier.size(26.dp), contentAlignment = Alignment.Center) { icon() }
        Text(title, color = Palette.ink, maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(17))
    }
}

@Composable
private fun AccountButton() {
    val user = account.current ?: return RoundButton("person", tr("Sign in")) { app.showsSignIn = true }
    val label = tr("Account") + if (account.unread > 0) ", " + tr("%s unread", account.unread) else ""
    Box(Modifier.clickable(remember { MutableInteractionSource() }, null, role = Role.Button) { app.showsAccount = true }.semantics { contentDescription = label }) {
        Avatar(user.avatar, 44.dp)
        if (account.unread > 0) Box(Modifier.align(Alignment.TopEnd).offset(6.dp, (-6).dp).background(filledAccent, CircleShape).widthIn(min = 18.dp).padding(horizontal = 5.dp, vertical = 2.dp),
            contentAlignment = Alignment.Center) {
            Text(if (account.unread > 99) "99+" else "${account.unread}", color = Color.White, style = font(11, FontWeight.SemiBold))
        }
    }
}

private val HomeTab.icon: String get() = when (this) {
    HomeTab.Hot -> "local_fire_department"
    HomeTab.All -> "layers"
    HomeTab.Tech -> "code"
    HomeTab.Creative -> "lightbulb"
    HomeTab.Play -> "sports_esports"
    HomeTab.Apple -> "nutrition"
    HomeTab.Jobs -> "work"
    HomeTab.Deals -> "sell"
    HomeTab.City -> "apartment"
    HomeTab.Qna -> "contact_support"
    HomeTab.R2 -> "grid_view"
}
