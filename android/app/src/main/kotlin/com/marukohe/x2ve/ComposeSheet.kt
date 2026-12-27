@file:OptIn(ExperimentalLayoutApi::class)

package com.marukohe.x2ve

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.marukohe.x2ve.core.Block
import com.marukohe.x2ve.core.NodeRef
import com.marukohe.x2ve.core.V2EXClient
import com.marukohe.x2ve.core.V2EXError
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

private class ComposeState(private val scope: CoroutineScope) {
    val title = TextFieldState(app.topicDraft.title)
    val content = TextFieldState(app.topicDraft.content)
    var node: NodeRef? by mutableStateOf(app.topicDraft.node)
    var isSending by mutableStateOf(false)
        private set
    var isPreviewing by mutableStateOf(false)
        private set
    var preview: List<Block>? by mutableStateOf(null)
        private set
    var error: String? by mutableStateOf(null)
        private set
    private var isPosted = false
    val isEmpty by derivedStateOf { content.text.isBlank() }

    /** Why the site would refuse the text. */
    val limit by derivedStateOf {
        val length = title.text.trim().length
        when {
            length > V2EXClient.TITLE_LIMIT -> tr("The title is too long: %s of 120 characters", length)
            content.text.length > V2EXClient.CONTENT_LIMIT -> tr("The content is too long: %s of 20000 characters", content.text.length)
            else -> null
        }
    }
    val canPost by derivedStateOf { !isSending && title.text.isNotBlank() && node != null && limit == null }

    init {
        scope.launch {
            snapshotFlow { TopicDraft(title.text.toString(), content.text.toString(), node) }.collect { if (!isPosted) app.topicDraft = it }
        }
        scope.launch { snapshotFlow { content.text.toString() }.collect { isPreviewing = false } }  // Typing goes back to writing
    }

    fun togglePreview() {
        isPreviewing = !isPreviewing
        if (!isPreviewing) return
        preview = null
        error = null
        val text = content.text.toString()
        scope.launch {
            try { val blocks = client.previewTopic(text.trim()); if (isPreviewing && text == content.text.toString()) preview = blocks }
            catch (failure: V2EXError) { isPreviewing = false; error = failure.text }
        }
    }

    /** Anything but success keeps the draft. */
    fun post(done: (Int) -> Unit) {
        val node = node
        if (!canPost || node == null) return
        isSending = true
        error = null
        scope.launch {
            try {
                val id = client.createTopic(title.text.trim().toString(), content.text.trim().toString(), node)
                isPosted = true
                app.topicDraft = TopicDraft()
                isSending = false
                done(id)
            } catch (failure: V2EXError) {
                isPreviewing = false
                error = failure.text
            } finally { isSending = false }
        }
    }
}

/** Pasted line breaks in a title become spaces. */
private val oneLine = InputTransformation {
    val text = asCharSequence().toString()
    if ('\n' in text) replace(0, length, text.replace('\n', ' '))
}

@Composable
fun ComposeSheet(close: () -> Unit) {
    val scope = rememberCoroutineScope()
    val state = remember { ComposeState(scope) }
    var choosesNode by remember { mutableStateOf(false) }
    val titleFocus = remember { FocusRequester() }
    val contentFocus = remember { FocusRequester() }
    val view = LocalView.current
    Sheet(tr("New topic"), close, isTall = true, canClose = { !state.isSending }, end = { sheet ->
        PostButton(state) { state.post { id -> view.tick(); sheet.close { app.show(Route.Topic(id)) } } }
    }) {
        LaunchedEffect(Unit) { if (state.title.text.isEmpty()) titleFocus.requestFocus() }
        (state.limit ?: state.error)?.let { Text(it, Modifier.padding(start = 24.dp, end = 24.dp, bottom = 10.dp), color = Palette.error, style = font(14)) }
        Column(Modifier.weight(1f).navigationBarsPadding().imePadding().padding(start = 18.dp, end = 18.dp, bottom = 12.dp).clip(cardShape).background(Palette.card)) {
            Row(Modifier.fillMaxWidth().clickable(!state.isSending, role = Role.Button) { choosesNode = true }.heightIn(min = 52.dp).padding(start = 18.dp, end = 12.dp),
                Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                val node = state.node
                if (node != null) NodeIcon(node)
                Text(node?.title ?: tr("Choose a node"), Modifier.weight(1f), color = if (node == null) Palette.accent else Palette.ink,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(16))
                Symbol("chevron_right", 20, Palette.soft)
            }
            Hairline(Modifier.padding(start = 18.dp))
            Field(state.title, tr("Title"), Modifier.focusRequester(titleFocus).padding(vertical = 13.dp), state.isSending, 18, FontWeight.SemiBold,
                TextFieldLineLimits.MultiLine(1, 3), oneLine, KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Next)) { contentFocus.requestFocus() }
            Hairline(Modifier.padding(start = 18.dp))
            Box(Modifier.weight(1f)) {
                Field(state.content, tr("Content (optional)"), Modifier.focusRequester(contentFocus).alpha(if (state.isPreviewing) 0f else 1f).fillMaxSize().padding(vertical = 12.dp),
                    state.isSending, 17, FontWeight.Normal, TextFieldLineLimits.MultiLine(), continueLists, KeyboardOptions(KeyboardCapitalization.Sentences))
                if (state.isPreviewing) Box(Modifier.fillMaxSize().background(Palette.card)) {
                    val blocks = state.preview
                    if (blocks == null) CircularProgressIndicator(Modifier.align(Alignment.Center).size(24.dp), Palette.soft, 2.dp)
                    else Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 18.dp, vertical = 14.dp)) { RichContent(blocks, 17) }
                }
            }
            Hairline(Modifier.padding(start = 18.dp))
            Row(Modifier.padding(start = 6.dp, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                MarkdownTools(Modifier.weight(1f).alpha(if (state.isPreviewing) 0.35f else 1f), !state.isPreviewing && !state.isSending) { contentFocus.requestFocus(); state.content.apply(it) }
                val keyboard = LocalSoftwareKeyboardController.current
                if (WindowInsets.isImeVisible) BarButton("keyboard_hide", tr("Hide keyboard"), Modifier.width(40.dp)) { keyboard?.hide() }
                BarButton(if (state.isPreviewing) "edit" else "visibility", if (state.isPreviewing) tr("Keep writing") else tr("Preview"),
                    Modifier.width(40.dp).alpha(if (state.isEmpty) 0.35f else 1f), if (state.isPreviewing) Palette.accent else Palette.ink,
                    isEnabled = !state.isEmpty && !state.isSending) { state.togglePreview() }
            }
        }
        if (choosesNode) NodesSheet({ choosesNode = false }) { state.node = it }
    }
}

@Composable
private fun PostButton(state: ComposeState, post: () -> Unit) {
    Box(Modifier.clip(CircleShape).background(if (state.canPost) filledAccent else Palette.selected).clickable(state.canPost, role = Role.Button, onClick = post)
        .padding(horizontal = 18.dp, vertical = 9.dp), contentAlignment = Alignment.Center) {
        Text(tr("Post"), Modifier.alpha(if (state.isSending) 0f else 1f), color = if (state.canPost) Color.White else Palette.soft, style = font(15, FontWeight.SemiBold))
        if (state.isSending) CircularProgressIndicator(Modifier.size(18.dp), Palette.soft, 2.dp)
    }
}

@Composable
private fun Field(field: TextFieldState, label: String, modifier: Modifier, isLocked: Boolean, size: Int, weight: FontWeight, lines: TextFieldLineLimits,
                  transformation: InputTransformation, options: KeyboardOptions, next: (() -> Unit)? = null) {
    val style = font(size, weight, spacing = 1.4f)
    BasicTextField(field, modifier.fillMaxWidth().padding(horizontal = 18.dp).semantics { contentDescription = label }, readOnly = isLocked, inputTransformation = transformation,
        textStyle = style.copy(color = Palette.ink), keyboardOptions = options, onKeyboardAction = next?.let { go -> { _ -> go() } }, lineLimits = lines, cursorBrush = SolidColor(Palette.accent),
        decorator = { inner -> Box { if (field.text.isEmpty()) Text(label, color = Palette.soft, style = style); inner() } })
}
