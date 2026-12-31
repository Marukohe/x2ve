package com.marukohe.x2ve

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.marukohe.x2ve.core.Feed
import com.marukohe.x2ve.core.NodeInfo
import com.marukohe.x2ve.core.NodeRef
import com.marukohe.x2ve.core.V2EXError
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.NumberFormat

/** Kept between visits, so the list is there from the first frame. */
private var knownNodes: List<NodeInfo> = emptyList()

/** With [choose], a node is wanted for something other than showing its topics. */
@Composable
fun NodesSheet(close: () -> Unit, choose: ((NodeRef) -> Unit)? = null) {
    var nodes by remember { mutableStateOf(knownNodes) }
    var results by remember { mutableStateOf(knownNodes) }
    var error by remember { mutableStateOf<V2EXError?>(null) }
    val field = remember { TextFieldState() }
    val query = field.text.toString()
    var attempt by remember { mutableIntStateOf(0) }
    val view = LocalView.current
    LaunchedEffect(attempt) {
        error = null
        try { nodes = client.nodes(); knownNodes = nodes } catch (failure: V2EXError) { error = failure }
    }
    LaunchedEffect(query, nodes) {
        val word = query.trim()
        results = if (word.isEmpty()) nodes else withContext(Dispatchers.Default) {
            nodes.filter { node -> (listOf(node.title, node.name) + node.aliases.orEmpty()).any { it.contains(word, ignoreCase = true) } }
        }
    }
    Sheet(if (choose == null) tr("All nodes") else tr("Choose a node"), close, isTall = true) { sheet ->
        val label = if (choose == null) tr("Search nodes and topics") else tr("Search nodes")
        val words = if (choose == null) query.trim() else ""
        fun searchTopics() {
            if (choose != null) return
            val submitted = field.text.toString().trim()
            if (submitted.isNotEmpty()) sheet.close { app.show(Route.Search(submitted)) }
        }
        Row(Modifier.padding(start = 18.dp, end = 18.dp, bottom = 12.dp).clip(CircleShape).background(Palette.card).heightIn(min = 46.dp).padding(horizontal = 14.dp),
            Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            Symbol("search", 20, Palette.soft)
            BasicTextField(field, Modifier.weight(1f).semantics { contentDescription = label }, textStyle = font(16).copy(color = Palette.ink), lineLimits = TextFieldLineLimits.SingleLine,
                keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false,
                    imeAction = if (choose == null) ImeAction.Search else ImeAction.Done),
                onKeyboardAction = if (choose == null) ({ searchTopics() }) else null, cursorBrush = SolidColor(Palette.accent),
                decorator = { inner -> Box { if (query.isEmpty()) Text(label, color = Palette.soft, style = font(16)); inner() } })
        }
        if (words.isNotEmpty()) {
            Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 18.dp, bottom = 12.dp).clip(cardShape).background(Palette.card)
                .clickable(role = Role.Button) { searchTopics() }.heightIn(min = 50.dp).padding(horizontal = 16.dp),
                Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                Symbol("search", 20, Palette.soft)
                Text(tr("Search topics for “%s”", words), Modifier.weight(1f), color = Palette.ink, style = font(16), maxLines = 1, overflow = TextOverflow.Ellipsis)
                Symbol("chevron_right", 18, Palette.soft)
            }
        }
        val failure = error
        when {
            nodes.isEmpty() && failure != null -> Status(failure.text) { attempt++ }
            nodes.isEmpty() -> Loading(120.dp)
            results.isEmpty() -> if (words.isEmpty()) Status(tr("No matching node"))
            else -> LazyColumn(Modifier.weight(1f).padding(horizontal = 18.dp).clip(RoundedCornerShape(topStart = 18.dp, topEnd = 18.dp)), contentPadding = PaddingValues(bottom = 40.dp)) {
                itemsIndexed(results, { _, node -> node.name }) { index, node ->
                    val round = 18.dp
                    val shape = RoundedCornerShape(if (index == 0) round else 0.dp, if (index == 0) round else 0.dp,
                        if (index == results.lastIndex) round else 0.dp, if (index == results.lastIndex) round else 0.dp)
                    NodeRow(node, Modifier.background(Palette.card, shape), { sheet.close { if (choose != null) choose(node.ref) else app.select(Feed.Node(node.ref)) } },
                        if (choose == null) ({ view.tick(); app.togglePin(node.ref) }) else null)
                }
            }
        }
    }
}

@Composable
private fun NodeRow(node: NodeInfo, modifier: Modifier, choose: () -> Unit, pin: (() -> Unit)?) {
    val isPinned = app.isPinned(node.ref)
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).clickable(role = Role.Button, onClick = choose).heightIn(min = 50.dp).padding(start = 16.dp, end = if (pin == null) 16.dp else 0.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            NodeIcon(node.ref)
            Text(node.title, Modifier.weight(1f), color = Palette.ink, maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(16))
            Text(NumberFormat.getIntegerInstance().format(node.topics), color = Palette.soft, style = font(13))
        }
        if (pin != null) BarButton("star", if (isPinned) tr("Remove %s from sidebar", node.title) else tr("Pin %s to sidebar", node.title), color = if (isPinned) Palette.accent else Palette.soft,
            isFilled = isPinned, onClick = pin)
    }
}

@Composable
fun SettingsSheet(close: () -> Unit) {
    val scope = rememberCoroutineScope()
    val view = LocalView.current
    var cleared by remember { mutableStateOf(false) }
    var showsStyles by remember { mutableStateOf(false) }
    Sheet(tr("Settings"), close) {
        Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(start = 18.dp, end = 18.dp, bottom = 24.dp), Arrangement.spacedBy(16.dp)) {
            Choice(tr("Appearance")) { Pills(Appearance.entries.map { it.title to it }, settings.appearance) { settings.appearance = it } }
            Choice(tr("Language")) { Pills(Language.entries.map { it.title to it }, settings.language) { settings.language = it } }
            Choice(tr("Text size")) { Pills(TextSize.entries.map { it.title to it }, settings.textSize) { settings.textSize = it } }
            Column(Modifier.clip(cardShape).background(Palette.card)) {
                Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { showsStyles = true }.heightIn(min = 54.dp).padding(start = 16.dp, end = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Reply layout"), Modifier.weight(1f), color = Palette.ink, style = font(16))
                    Text(settings.replyStyle.title, color = Palette.soft, style = font(15))
                    Symbol("chevron_right", 20, Palette.soft)
                }
                Hairline(Modifier.padding(start = 16.dp))
                Row(Modifier.fillMaxWidth().toggleable(settings.haptics, role = Role.Switch) { settings.haptics = it }.heightIn(min = 54.dp).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Haptics"), Modifier.weight(1f), color = Palette.ink, style = font(16))
                    Switch(settings.haptics, null, colors = SwitchDefaults.colors(checkedTrackColor = Palette.accent, checkedThumbColor = Color.White,
                        uncheckedTrackColor = Palette.track, uncheckedThumbColor = Color.White, uncheckedBorderColor = Color.Transparent, checkedBorderColor = Color.Transparent))
                }
                Hairline(Modifier.padding(start = 16.dp))
                Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { scope.launch { client.clearCache(); view.tick(); cleared = true } }.heightIn(min = 54.dp).padding(horizontal = 16.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Clear offline content"), Modifier.weight(1f), color = Palette.ink, style = font(16))
                    if (cleared) Text(tr("Cleared"), color = Palette.soft, style = font(15))
                }
            }
            if (account.blocked.isNotEmpty()) Choice(tr("Blocked users")) {
                for (name in account.blocked) Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(name, Modifier.weight(1f), color = Palette.ink, style = font(16))
                    SmallButton(tr("Unblock")) { account.unblock(name) }
                }
            }
        }
    }
    if (showsStyles) ReplyStyleSheet { showsStyles = false }
}

@Composable
private fun Choice(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().background(Palette.card, cardShape).padding(16.dp), Arrangement.spacedBy(14.dp)) {
        Text(title, color = Palette.ink, style = font(16))
        content()
    }
}
