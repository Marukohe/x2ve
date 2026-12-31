@file:OptIn(ExperimentalLayoutApi::class)

package com.marukohe.x2ve

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.marukohe.x2ve.core.Block
import com.marukohe.x2ve.core.MarkdownEditing
import com.marukohe.x2ve.core.Reply
import com.marukohe.x2ve.core.TextEdit
import com.marukohe.x2ve.core.V2EXError
import com.marukohe.x2ve.core.plainText
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The reply being written. It is apart from the topic, so that typing never redraws the topic. */
class ReplyState(private val topic: Int, private val scope: CoroutineScope) {
    val field = TextFieldState(app.drafts[key(topic, null)].orEmpty())
    // Keep the original draft slot even if the first recipient is removed. Another floor may have its own draft.
    private var draftReply: Reply? = null
    var recipients: List<Reply> by mutableStateOf(emptyList())
        private set
    val parent get() = recipients.singleOrNull()
    var choosing by mutableStateOf(false)
        private set
    var isActive by mutableStateOf(false)
        private set
    var isFocused by mutableStateOf(false)
    /** Counts requests for the keyboard. Zero once it is there to stay. */
    var opening by mutableIntStateOf(0)
    var isSending by mutableStateOf(false)
        private set
    var isPreviewing by mutableStateOf(false)
        private set
    var preview: List<Block>? by mutableStateOf(null)
        private set
    var error: String? by mutableStateOf(null)
        private set
    var sent: () -> Unit = {}
    val text get() = field.text.toString().trim()
    val isEmpty by derivedStateOf { field.text.isBlank() }

    init {
        scope.launch {
            snapshotFlow { field.text.toString() }.collect { text ->
                app.drafts[key(topic, draftReply)] = text
                isPreviewing = false  // Typing goes back to writing
            }
        }
    }

    private fun key(topic: Int, parent: Reply?) = "$topic-${parent?.id ?: 0}"

    fun open(reply: Reply? = null) {
        if (reply?.id != draftReply?.id) {
            app.drafts[key(topic, draftReply)] = field.text.toString()
            draftReply = reply
            field.setTextAndPlaceCursorAtEnd(app.drafts[key(topic, reply)].orEmpty())
        }
        recipients = listOfNotNull(reply)
        error = null
        isPreviewing = false
        isActive = true
        opening++
    }

    fun choose() {
        opening = 0
        choosing = true
    }

    fun toggleRecipient(reply: Reply) {
        if (account.isMe(reply.author) || account.isBlocked(reply.author)) return
        val selected = recipients.filterNot { account.isMe(it.author) || account.isBlocked(it.author) }
        val remaining = selected.filterNot { it.author.equals(reply.author, ignoreCase = true) }
        if (remaining.size == selected.size) {
            // The picker may show a different floor from the one this draft answers.
            val original = draftReply?.takeIf { it.author.equals(reply.author, ignoreCase = true) }
            recipients = selected + (original ?: reply)
        } else if (remaining.isNotEmpty()) recipients = remaining
        isPreviewing = false
    }

    fun removeBlockedRecipients() {
        if (recipients.size < 2) return
        val remaining = recipients.filterNot { account.isBlocked(it.author) }
        if (remaining.size == recipients.size) return
        // Keep a single target even if everyone was blocked while the topic was off screen.
        recipients = remaining.ifEmpty { recipients.take(1) }
        isPreviewing = false
    }

    fun finishChoosing() {
        choosing = false
        opening++
    }

    fun close() {
        opening = 0
        isActive = false
        isFocused = false
        isPreviewing = false
        error = null
        choosing = false
        recipients = emptyList()
        if (draftReply != null) {
            app.drafts[key(topic, draftReply)] = field.text.toString()
            draftReply = null
            field.setTextAndPlaceCursorAtEnd(app.drafts[key(topic, null)].orEmpty())
        }
    }

    /** Opening the picker always keeps the target. Manually hiding the keyboard keeps a group like a draft. */
    fun keyboardHidden() {
        if (!choosing && isEmpty && recipients.size < 2 && !isSending && error == null) close()
    }

    fun togglePreview(linked: Boolean) {
        isPreviewing = !isPreviewing
        if (!isPreviewing) return
        preview = null
        error = null
        val content = text
        val selected = recipients
        fun current() = isPreviewing && content == text && selected == recipients
        scope.launch {
            try {
                val blocks = client.previewReply(content, selected, linked)
                if (current()) preview = blocks
            } catch (failure: V2EXError) {
                if (current()) { isPreviewing = false; error = failure.text }
            }
        }
    }

    fun send() {
        if (isSending || isEmpty) return
        removeBlockedRecipients()  // The account change may not have reached the topic yet.
        isSending = true
        error = null
        scope.launch {
            try {
                client.reply(text, topic, recipients)
                field.clearText()
                app.drafts.remove(key(topic, draftReply))
                close()
                sent()
            } catch (failure: V2EXError) {
                isPreviewing = false
                error = failure.text
            } finally { isSending = false }
        }
    }
}

/** Starts the next item when Enter is pressed in a quote or list. */
val continueLists = InputTransformation {
    if (changes.changeCount != 1) return@InputTransformation
    val new = changes.getRange(0)
    val old = changes.getOriginalRange(0)
    if (old.length != 0 || new.length != 1 || asCharSequence()[new.min] != '\n') return@InputTransformation
    val edit = MarkdownEditing.newline(originalText.toString(), old.min) ?: return@InputTransformation
    revertAllChanges()
    replace(edit.start, edit.end, edit.text)
    selection = TextRange(edit.selectionStart, edit.selectionEnd)
}

fun TextFieldState.apply(change: (String, Int, Int) -> TextEdit) = edit {
    val edit = change(asCharSequence().toString(), selection.min, selection.max)
    replace(edit.start, edit.end, edit.text)
    selection = TextRange(edit.selectionStart, edit.selectionEnd)
}

/** Buttons for the common Markdown marks. */
@Composable
fun MarkdownTools(modifier: Modifier, isEnabled: Boolean, apply: ((String, Int, Int) -> TextEdit) -> Unit) {
    Row(modifier.horizontalScroll(rememberScrollState())) {
        @Composable fun tool(icon: String, name: String, change: (String, Int, Int) -> TextEdit) =
            BarButton(icon, name, Modifier.width(36.dp), isEnabled = isEnabled) { apply(change) }
        tool("format_bold", tr("Bold")) { text, start, end -> MarkdownEditing.wrap(text, start, end, "**") }
        tool("format_italic", tr("Italic")) { text, start, end -> MarkdownEditing.wrap(text, start, end, "*") }
        tool("link", tr("Link"), MarkdownEditing::link)
        tool("code", tr("Code"), MarkdownEditing::code)
        tool("format_quote", tr("Quote")) { text, start, end -> MarkdownEditing.toggle(MarkdownEditing.LineStyle.Quote, text, start, end) }
        tool("format_list_bulleted", tr("Bulleted list")) { text, start, end -> MarkdownEditing.toggle(MarkdownEditing.LineStyle.Bullets, text, start, end) }
        tool("format_list_numbered", tr("Numbered list")) { text, start, end -> MarkdownEditing.toggle(MarkdownEditing.LineStyle.Numbers, text, start, end) }
    }
}

/** While reading it is only a round button at the right. Writing, it sits on the keyboard and grows with the text. */
@Composable
fun ColumnScope.ReplyBar(store: TopicStore, linksReplies: Boolean, modifier: Modifier = Modifier, opened: () -> Unit) {
    val state = store.reply
    if (!state.isActive) {
        Box(modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp), contentAlignment = Alignment.CenterEnd) {
            // The accent color says that an unsent reply is waiting.
            RoundButton("edit_square", tr("Write a reply"), Modifier.size(50.dp), if (state.isEmpty) Palette.ink else Palette.accent) {
                if (account.current == null) app.showsSignIn = true else state.open()
            }
        }
        return
    }
    val focus = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val isKeyboardVisible by rememberUpdatedState(WindowInsets.isImeVisible)
    val latestOpened by rememberUpdatedState(opened)
    val scroll = rememberScrollState()

    LaunchedEffect(state.opening) {
        if (state.opening == 0) return@LaunchedEffect
        // The sheet this came from is still closing and may take the focus back, so insist until the keyboard stays.
        // With a hardware keyboard it never comes, so give up after a while.
        var steady = 0
        for (step in 0 until 25) {
            if (isKeyboardVisible && state.isFocused) { if (++steady == 4) break }
            else { steady = 0; if (step % 5 == 0) { focus.requestFocus(); keyboard?.show() } }
            delay(80)
        }
        latestOpened()
        state.opening = 0
    }
    LaunchedEffect(Unit) {
        var was = false
        snapshotFlow { isKeyboardVisible }.collect { visible ->
            if (was && !visible && state.opening == 0) { focusManager.clearFocus(); state.keyboardHidden() }
            was = visible
        }
    }

    if (state.choosing) {
        val conversation = store.conversation
        val me = account.current?.username.orEmpty()
        val candidates = remember(conversation, me, account.blocked) {
            conversation.recipients(me).filterNot { account.isBlocked(it.author) }
        }
        RecipientSheet(candidates, state.recipients, state::toggleRecipient, state::finishChoosing)
    }

    val mentions = rememberMentions(store)
    if (mentions != null) {
        // Give the editor its full height first. Only the suggestions scroll in the remaining space.
        MentionList(mentions, Modifier.weight(1f, fill = false).align(Alignment.Start).padding(horizontal = 12.dp))
    }

    val shape = RoundedCornerShape(22.dp)
    Column(modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp).shadow(6.dp, shape, ambientColor = Color(0x50000000), spotColor = Color(0x50000000))
        .background(Palette.card, shape).border(0.7.dp, Palette.line, shape).clip(shape).animateContentSize()) {
        val showsTarget = state.recipients.isNotEmpty() || !state.isFocused
        if (showsTarget) Row(Modifier.padding(start = 18.dp), verticalAlignment = Alignment.CenterVertically) {
            val target = when (state.recipients.size) {
                0 -> tr("Reply")
                1 -> quote(state.recipients.single())
                else -> tr("Reply to %s people: %s", state.recipients.size, state.recipients.joinToString(tr(", ")) { it.author })
            }
            Text(target, Modifier.weight(1f), color = Palette.soft, maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(13))
            if (state.recipients.isNotEmpty()) BarButton("person_add", tr("Add people"), Modifier.height(40.dp), Palette.accent, isEnabled = !state.isSending) {
                state.choose()
                focusManager.clearFocus()
                keyboard?.hide()
            }
            Box(Modifier.size(48.dp, 40.dp).clickable(!state.isSending, role = Role.Button) { focusManager.clearFocus(); state.close() }
                .semantics { contentDescription = tr("Close") }, contentAlignment = Alignment.Center) { Symbol("close", 18, Palette.soft) }
        }
        state.error?.let { Text(it, Modifier.padding(start = 18.dp, end = 18.dp, top = 10.dp), color = Palette.error, style = font(13)) }
        val top = if (showsTarget) 4.dp else 14.dp
        if (state.isPreviewing) {
            val blocks = state.preview
            if (blocks == null) Box(Modifier.fillMaxWidth().height(80.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(22.dp), Palette.soft, 2.dp) }
            else Box(Modifier.heightIn(max = 260.dp).verticalScroll(rememberScrollState()).padding(start = 18.dp, end = 18.dp, top = if (showsTarget) 11.dp else 20.dp, bottom = 11.dp)) {
                RichContent(blocks, 16)
            }
        }
        val label = tr("Write a reply")
        BasicTextField(state.field,
            // Stays in place under the preview, so the keyboard stays too.
            (if (state.isPreviewing) Modifier.height(0.dp) else Modifier).fillMaxWidth().padding(start = 18.dp, end = 18.dp, top = top, bottom = 8.dp)
                .focusRequester(focus).onFocusChanged { state.isFocused = it.isFocused }.semantics { contentDescription = label }
                .onPreviewKeyEvent { event ->
                    if (event.key == Key.Enter && (event.isCtrlPressed || event.isMetaPressed)) {
                        if (event.type == KeyEventType.KeyDown) state.send()
                        true
                    } else mentions?.onKey(event) == true
                },
            readOnly = state.isSending, inputTransformation = continueLists, textStyle = font(17, spacing = 1.4f).copy(color = Palette.ink),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences), lineLimits = TextFieldLineLimits.MultiLine(1, 6),
            cursorBrush = SolidColor(Palette.accent), scrollState = scroll,
            decorator = { inner -> Box { if (state.field.text.isEmpty()) Text(label, color = Palette.soft, style = font(17, spacing = 1.4f)); inner() } })
        Row(Modifier.padding(start = 6.dp, end = 4.dp, bottom = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            MarkdownTools(Modifier.weight(1f).alpha(if (state.isPreviewing) 0.35f else 1f), !state.isPreviewing && !state.isSending, state.field::apply)
            if (isKeyboardVisible) BarButton("keyboard_hide", tr("Hide keyboard"), Modifier.width(40.dp)) {
                state.opening = 0
                // End editing now so a tap on a floor after IME dismissal reaches its menu.
                focusManager.clearFocus()
                keyboard?.hide()
            }
            BarButton(if (state.isPreviewing) "edit" else "visibility", if (state.isPreviewing) tr("Keep writing") else tr("Preview"),
                Modifier.width(40.dp).alpha(if (state.isEmpty) 0.35f else 1f), if (state.isPreviewing) Palette.accent else Palette.ink,
                isEnabled = !state.isEmpty && !state.isSending) { state.togglePreview(linksReplies) }
            val isOff = state.isEmpty || state.isSending
            Box(Modifier.size(48.dp).clickable(!isOff, role = Role.Button) { state.send() }.semantics { contentDescription = tr("Send") }, contentAlignment = Alignment.Center) {
                Box(Modifier.size(34.dp).background(if (isOff) Palette.selected else filledAccent, CircleShape), contentAlignment = Alignment.Center) {
                    if (state.isSending) CircularProgressIndicator(Modifier.size(18.dp), Palette.soft, 2.dp)
                    else Symbol("arrow_upward", 20, if (isOff) Palette.soft else Color.White)
                }
            }
        }
    }
}

/** One line of a reply, for showing which one is meant. */
@Composable
fun quote(reply: Reply) = tr("#%s %s: %s", reply.floor, reply.author, reply.content.plainText(tr("[image]")).replace('\n', ' '))
