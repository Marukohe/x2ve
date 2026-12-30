package com.marukohe.x2ve

import android.content.ClipData
import android.content.Context
import android.content.Intent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.ClipEntry
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.marukohe.x2ve.core.Reply
import com.marukohe.x2ve.core.TopicDetail
import com.marukohe.x2ve.core.V2EXError
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun TopicScreen(id: Int, isRoot: Boolean) {
    val store = viewModel(key = "topic $id") { TopicStore(id) }
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val view = LocalView.current
    val context = LocalContext.current
    var onlyOP by remember { mutableStateOf(false) }
    var showsActions by remember { mutableStateOf(false) }
    var selected by remember { mutableStateOf<Reply?>(null) }
    var focused by remember { mutableStateOf<Reply?>(null) }
    /** A reply to thank, or the topic for null inside the pair. */
    var thanking by remember { mutableStateOf<Pair<Reply?, Unit>?>(null) }
    fun signedIn(action: () -> Unit) { if (account.current == null) app.showsSignIn = true else action() }

    LaunchedEffect(account.current, account.blocked) { store.accountChanged() }
    LaunchedEffect(settings.replyStyle) { store.styleChanged() }
    store.notice?.let { notice -> LaunchedEffect(notice) { view.tick(); delay(2500); store.notice = null } }

    Column(Modifier.fillMaxSize().background(Palette.canvas)) {
        TopBar("", { if (!isRoot) BackButton() }) {
            BarButton("share", tr("Share")) { shareLink(context, "https://www.v2ex.com/t/$id", store.heading?.title) }
            BarButton("more_horiz", tr("More")) { showsActions = true }
        }
        Box(Modifier.weight(1f).imePadding(), contentAlignment = Alignment.TopCenter) {
            val topic = store.topic
            val side = Modifier.readable().fillMaxWidth().padding(horizontal = 20.dp)
            val shown = if (onlyOP) store.replies.filter { it.isOP } else emptyList()
            Page(store::refresh, list, Modifier.hidesKeyboard(store.reply), bottom = 90) {
                store.error?.let { if (topic != null) item("error") { Box(Modifier.readable().fillMaxWidth()) { Earlier(it) } } }
                // The same item before and after loading, so the heading stays put while the rest appears below it.
                store.heading?.let { item("heading") { Heading(it, side.padding(top = 6.dp, bottom = 18.dp)) } }
                if (topic == null) item("status") {
                    val error = store.error
                    if (error != null) Status(error.text, error is V2EXError.LoginRequired, store::retry)
                    else if (store.heading != null) Placeholder(side) else Loading()
                    return@item
                }
                if (topic == null) return@Page
                item("body") { Body(topic, side.padding(bottom = 26.dp)) }
                item("count") {
                    Row(side.padding(bottom = 8.dp), Arrangement.SpaceBetween) {
                        Text(if (topic.replyCount > 0) tr("%s replies", topic.replyCount) else tr("No replies yet"), color = Palette.soft, style = font(13))
                        if (onlyOP) Text(tr("OP only ×"), Modifier.clickable(role = Role.Button) { onlyOP = false }, color = Palette.accent, style = font(13))
                    }
                }
                // Threads are incomplete when showing only the original poster, so list replies flat with quotes.
                if (onlyOP) items(shown, { it.id }) { reply ->
                    Column(side) {
                        Hairline()
                        ReplyRow(reply, Modifier.padding(vertical = 16.dp), quoted = store.conversation.parent(reply), openThread = { focused = reply }) { selected = reply }
                    }
                } else itemsIndexed(store.rows, { _, row -> row.reply.id }, { _, row -> row.depth > 0 }) { index, row ->
                    if (index == store.rows.size - 15) LaunchedEffect(store.rows.size) { store.loadMore() }
                    ThreadRowView(row, store.style, side.animateItem(), { focused = row.reply }, { selected = row.reply }) { store.toggleFold(row.reply) }
                }
                if (store.moreFailed) item("failed") { Status(tr("Could not load more replies"), retry = store::loadMore) }
                else if (store.hasMore) item("more") { Loading(24.dp); LaunchedEffect(store.replies.size) { store.loadMore() } }
            }
            if (topic != null) Column(Modifier.align(Alignment.BottomCenter).readable().navigationBarsPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
                Notice(store.notice)
                ReplyBar(store.reply, store.conversation, linksReplies = topic.access?.linksReplies ?: true) {
                    // Show the reply being answered right above the keyboard.
                    val target = store.reply.parent ?: return@ReplyBar
                    scope.launch {
                        val item = list.layoutInfo.visibleItemsInfo.firstOrNull { it.key == target.id }
                        if (item == null) list.animateScrollToItem(list.layoutInfo.totalItemsCount.let { 3 + store.rows.indexOfFirst { it.reply.id == target.id } }.coerceAtLeast(0))
                        else {
                            val end = list.layoutInfo.viewportEndOffset - with(view.resources.displayMetrics) { 160 * density }
                            list.animateScrollBy(item.offset + item.size - end)
                        }
                    }
                }
            }
        }
    }

    if (showsActions) TopicActions(store, onlyOP, { showsActions = false }, { onlyOP = !onlyOP }, { signedIn { thanking = null to Unit } }, { signedIn(store::toggleFavorite) }, { signedIn { store.report() } })
    selected?.let { target ->
        Sheet("#${target.floor} ${target.author}", { selected = null }) { sheet ->
            ActionList(listOfNotNull(
                ActionItem("reply", tr("Reply")) { sheet.close { signedIn { store.reply.open(target) } } },
                if (account.isMe(target.author)) null else ActionItem("favorite", if (target.thanked) tr("Already thanked") else tr("Send thanks"), isFilled = target.thanked) {
                    sheet.close { if (!target.thanked) signedIn { thanking = target to Unit } }
                },
                if (store.conversation.thread(target).size > 1) ActionItem("forum", tr("View conversation")) { sheet.close { focused = target } } else null,
                if (account.isMe(target.author)) null else ActionItem("block", tr("Block %s", target.author)) { sheet.close { store.block(target.author) } },
            ))
        }
    }
    focused?.let { reply -> ConversationSheet(store.conversation.thread(reply), reply.id) { focused = null } }
    thanking?.let { (target, _) ->
        AlertDialog({ thanking = null }, containerColor = Palette.card, title = { Text(tr("Send thanks?"), style = font(19, FontWeight.SemiBold)) },
            text = { Text(tr("V2EX takes some of your coins for this, and it cannot be undone."), color = Palette.soft, style = font(15, spacing = 1.45f)) },
            confirmButton = { TextButton({ thanking = null; store.thank(target) }) { Text(tr("Send thanks"), style = font(15, FontWeight.SemiBold)) } },
            dismissButton = { TextButton({ thanking = null }) { Text(tr("Cancel"), color = Palette.ink, style = font(15)) } })
    }
    store.problem?.let { Problem(it) { store.problem = null } }
}

/** The first tap ends editing even with a hardware keyboard. Later taps can reach the floor actions. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Modifier.hidesKeyboard(state: ReplyState): Modifier {
    val isKeyboardVisible by rememberUpdatedState(WindowInsets.isImeVisible)
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    return pointerInput(state) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, PointerEventPass.Initial)
            if (!state.isActive || (!state.isFocused && !isKeyboardVisible && !state.isSending)) return@awaitEachGesture
            while (true) {
                val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
                if ((change.position - down.position).getDistance() > viewConfiguration.touchSlop) break
                if (!change.pressed) {
                    change.consume()
                    state.opening = 0
                    focusManager.clearFocus()
                    keyboard?.hide()
                    state.keyboardHidden()
                    break
                }
            }
        }
    }
}

@Composable
private fun Notice(text: String?) {
    var last by remember { mutableStateOf("") }
    if (text != null) last = text
    AnimatedVisibility(text != null, enter = fadeIn(), exit = fadeOut()) {
        Text(last, Modifier.floating(CircleShape).padding(horizontal = 16.dp, vertical = 10.dp), color = Palette.ink, style = font(14, FontWeight.Medium))
    }
}

@Composable
private fun Heading(topic: TopicHeading, modifier: Modifier) {
    Column(modifier, Arrangement.spacedBy(16.dp)) {
        Text(topic.title, Modifier.semantics { heading() }, color = Palette.ink, style = font(24, FontWeight.SemiBold, spacing = 1.36f))
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            if (topic.author.isEmpty()) Box(Modifier.size(32.dp).background(Palette.subtle, RoundedCornerShape(8.dp)))
            else MemberButton(topic.author, topic.avatar) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Avatar(topic.avatar, 32.dp)
                    Text(topic.author, color = Palette.ink, style = font(15, FontWeight.Medium))
                }
            }
            Text(topic.date?.ago.orEmpty(), color = Palette.soft, style = font(13))
            Spacer(Modifier.weight(1f))
            topic.node?.let { node ->
                Text(node.title, Modifier.clip(CircleShape).background(Palette.subtle).clickable(role = Role.Button) { app.open(Route.Node(node)) }
                    .padding(horizontal = 12.dp, vertical = 7.dp), color = Palette.soft, maxLines = 1, style = font(13))
            }
        }
    }
}

@Composable
private fun Body(topic: TopicDetail, modifier: Modifier) {
    Column(modifier, Arrangement.spacedBy(16.dp)) {
        if (topic.content.isNotEmpty()) RichContent(topic.content, 17)
        topic.supplements.forEachIndexed { index, item ->
            Column(Modifier.fillMaxWidth().background(Palette.subtle, cardShape).padding(16.dp), Arrangement.spacedBy(10.dp)) {
                Text(tr("Supplement %s", index + 1) + " · " + item.date?.ago.orEmpty(), color = Palette.soft, style = font(13))
                RichContent(item.content, 16)
            }
        }
    }
}

/** Stands in for text that is on its way. Shows up only when the wait gets noticeable. */
@Composable
private fun Placeholder(modifier: Modifier) {
    var isVisible by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { delay(200); isVisible = true }
    val pulse by rememberInfiniteTransition(label = "pulse").animateFloat(1f, 0.45f, infiniteRepeatable(tween(800), RepeatMode.Reverse), label = "pulse")
    val label = tr("Loading")
    Column(modifier.padding(top = 6.dp).alpha(if (isVisible) pulse else 0f).semantics { contentDescription = label }, Arrangement.spacedBy(15.dp)) {
        for (width in listOf(1f, 0.94f, 0.98f, 0.6f)) Box(Modifier.fillMaxWidth(width).height(11.dp).background(Palette.track, CircleShape))
    }
}

/**
 * @param quoted quotes one line of the parent when it is not nearby.
 * @param target shows only the floor number, for a parent in the same thread that is not right above.
 * @param chip names the parent in a small link that shows it in place; [answers] does the same for the replies to this one.
 * @param ancestors the parent, its parent and so on, quoted inside each other.
 * @param hidden how many answers are folded away.
 */
@Composable
fun ReplyRow(reply: Reply, modifier: Modifier = Modifier, quoted: Reply? = null, target: Reply? = null, chip: Reply? = null, answers: List<Reply> = emptyList(),
             ancestors: List<Reply> = emptyList(), hidden: Int = 0, unfold: () -> Unit = {}, isSmall: Boolean = false, openThread: () -> Unit = {}, more: (() -> Unit)? = null) {
    Row(modifier, Arrangement.spacedBy(if (isSmall) 10.dp else 12.dp)) {
        MemberButton(reply.author, reply.avatar) { Avatar(reply.avatar, if (isSmall) 24.dp else 32.dp) }
        Column(Modifier.weight(1f)) {
            Row(Modifier.fillMaxWidth().height(24.dp), Arrangement.spacedBy(7.dp), Alignment.CenterVertically) {
                val open = LocalOpenLink.current
                Row(Modifier.weight(1f), Arrangement.spacedBy(7.dp), Alignment.CenterVertically) {
                    Text(reply.author, Modifier.weight(1f, fill = false).clickable { open("https://www.v2ex.com/member/${reply.author}") }, color = Palette.ink, maxLines = 1,
                        overflow = TextOverflow.Ellipsis, style = font(14, FontWeight.Medium))
                    if (reply.isOP) Text(tr("OP"), color = Palette.accent, maxLines = 1, softWrap = false, style = font(12, FontWeight.Medium))
                    if (target != null) {
                        val label = tr("Reply to floor %s, %s", target.floor, target.author)
                        Text("→ #${target.floor}", Modifier.clip(CircleShape).clickable(role = Role.Button, onClick = openThread).semantics { contentDescription = label }.padding(vertical = 4.dp),
                            color = Palette.accent, maxLines = 1, softWrap = false, style = font(12))
                    }
                    if (chip != null) ReplyChip(chip, isParent = true)
                    Text(reply.date?.ago.orEmpty(), color = Palette.soft, maxLines = 1, softWrap = false, style = font(12))
                }
                if (reply.thanks > 0) {
                    val label = tr("Thanked %s times", reply.thanks)
                    val color = if (reply.thanked) Palette.accent else Palette.soft
                    Row(Modifier.semantics(mergeDescendants = true) { contentDescription = label }, Arrangement.spacedBy(3.dp), Alignment.CenterVertically) {
                        Symbol("favorite", 14, color, reply.thanked)
                        Text("${reply.thanks}", color = color, maxLines = 1, softWrap = false, style = font(12))
                    }
                }
                val floor = tr("Floor %s", reply.floor)
                Text("#${reply.floor}", Modifier.semantics { contentDescription = floor }, color = Palette.soft, maxLines = 1, softWrap = false, style = font(12))
                if (more != null) {
                    val label = tr("Actions for floor %s", reply.floor)
                    Box(Modifier.size(34.dp, 24.dp).clip(CircleShape).clickable(role = Role.Button, onClick = more).semantics { contentDescription = label }, contentAlignment = Alignment.CenterEnd) {
                        Symbol("more_horiz", 19, Palette.soft)
                    }
                }
            }
            if (quoted != null) Text(quote(quoted), Modifier.padding(top = 8.dp).fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Palette.subtle)
                .clickable(role = Role.Button, onClick = openThread).padding(horizontal = 11.dp, vertical = 9.dp), color = Palette.soft, maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(13))
            if (ancestors.isNotEmpty()) ReplyQuote(ancestors, Modifier.padding(top = 8.dp).clip(RoundedCornerShape(10.dp)).clickable(role = Role.Button, onClick = openThread))
            RichContent(reply.content, 16, Modifier.padding(top = 6.dp))
            if (answers.isNotEmpty()) ReplyAnswers(answers, Modifier.padding(top = 9.dp))
            if (hidden > 0) Row(Modifier.padding(top = 2.dp).clip(CircleShape).clickable(role = Role.Button, onClick = unfold).padding(vertical = 8.dp), Arrangement.spacedBy(3.dp), Alignment.CenterVertically) {
                Text(tr("%s replies", hidden), color = Palette.accent, style = font(13))
                Symbol("chevron_right", 16, Palette.accent, modifier = Modifier.rotate(90f))
            }
        }
    }
}

@Composable
private fun ConversationSheet(replies: List<Reply>, focused: Int, close: () -> Unit) {
    Sheet(tr("Conversation"), close, isTall = true) { sheet ->
        ClosingLinks(sheet) {
            LazyColumn(Modifier.weight(1f), contentPadding = androidx.compose.foundation.layout.PaddingValues(start = 18.dp, end = 18.dp, bottom = 40.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                items(replies, { it.id }) { reply ->
                    ReplyRow(reply, Modifier.fillMaxWidth().background(Palette.card, cardShape)
                        .then(if (reply.id == focused) Modifier.border(1.dp, Palette.accent.copy(alpha = 0.45f), cardShape) else Modifier).padding(16.dp))
                }
            }
        }
    }
}

@Composable
private fun TopicActions(store: TopicStore, onlyOP: Boolean, close: () -> Unit, toggleOP: () -> Unit, thank: () -> Unit, favorite: () -> Unit, report: () -> Unit) {
    val context = LocalContext.current
    val clipboard = LocalClipboard.current
    val scope = rememberCoroutineScope()
    val url = "https://www.v2ex.com/t/${store.id}"
    val author = store.topic?.author.orEmpty()
    // Thanking, reporting and blocking are for other people's topics.
    val isOther = author.isNotEmpty() && !account.isMe(author)
    val isThanked = store.topic?.access?.thanked == true
    val isFavorite = store.topic?.access?.favorited == true
    Sheet(tr("More"), close) { sheet ->
        ActionList(listOfNotNull(
            if (!isOther) null else ActionItem("favorite", if (isThanked) tr("Already thanked") else tr("Thank the author"), isFilled = isThanked) { sheet.close { if (!isThanked) thank() } },
            ActionItem("bookmark", if (isFavorite) tr("Remove from favorites") else tr("Add to favorites"), isFilled = isFavorite) { sheet.close(favorite) },
            ActionItem("person", if (onlyOP) tr("Show all replies") else tr("OP only")) { sheet.close(toggleOP) },
            ActionItem("link", tr("Copy link")) { scope.launch { clipboard.setClipEntry(ClipEntry(ClipData.newPlainText(url, url))); sheet.close {} } },
            ActionItem("open_in_browser", tr("Open in browser")) { sheet.close { openOutside(context, url) } },
            if (!isOther) null else ActionItem("flag", tr("Report topic")) { sheet.close(report) },
            if (!isOther) null else ActionItem("block", tr("Block %s", author)) { sheet.close { account.block(author); app.back() } },
        ))
    }
}

/** Sends the title along, since an address alone says little. */
fun shareLink(context: Context, url: String, title: String?) {
    val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, listOfNotNull(title, url).joinToString("\n"))
    if (title != null) intent.putExtra(Intent.EXTRA_SUBJECT, title).putExtra(Intent.EXTRA_TITLE, title)
    context.startActivity(Intent.createChooser(intent, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}
