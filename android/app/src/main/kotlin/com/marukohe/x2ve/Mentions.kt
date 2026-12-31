package com.marukohe.x2ve

import android.content.res.Configuration
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.marukohe.x2ve.core.Mention

private fun TextFieldState.mention() = Mention.query(text, selection.start, selection.end, composition?.let { it.min until it.max })

/** Only the reply bar reads the cursor. Reuse the topic's authors as the user narrows the list. */
@Composable
internal fun rememberMentions(store: TopicStore): Mentions? {
    val state = store.reply
    if (!state.isFocused || state.isPreviewing || state.isSending || state.choosing) return null
    val query = state.field.mention() ?: return null
    var dismissed by remember(query.start) { mutableStateOf(false) }
    if (dismissed) return null

    val topic = store.topic ?: return null
    val me = account.current?.username.orEmpty()
    val everyone = remember(topic, store.replies, me, account.blocked, state.recipients) {
        Mention.people(Mention.Person(topic.author, topic.avatar), store.replies, me, account.blocked, state.recipients)
    }
    val matches = remember(everyone, query.name) { Mention.matches(query.name, everyone) }
    if (matches.isEmpty()) return null
    return remember(state, query.start, matches) { Mentions(state.field, matches) { dismissed = true } }
}

internal class Mentions(private val field: TextFieldState, val people: List<Mention.Person>, private val dismiss: () -> Unit) {
    var index by mutableIntStateOf(0)
        private set
    var moved by mutableStateOf(false)
        private set

    fun pick(person: Mention.Person) {
        val query = field.mention() ?: return
        // One undoable edit also ends the IME composition and notifies the keyboard of the new cursor.
        field.apply { text, _, _ -> query.insert(person, text) }
    }

    fun onKey(event: KeyEvent): Boolean {
        if (event.type != KeyEventType.KeyDown || field.composition != null ||
            event.isCtrlPressed || event.isMetaPressed || event.isAltPressed || event.isShiftPressed ||
            event.nativeKeyEvent.flags and android.view.KeyEvent.FLAG_SOFT_KEYBOARD != 0) return false
        when (event.key) {
            Key.DirectionUp, Key.DirectionDown -> {
                moved = true
                index = (index + if (event.key == Key.DirectionUp) -1 else 1).coerceIn(0, people.lastIndex)
            }
            Key.Enter, Key.NumPadEnter, Key.Tab -> pick(people[index])
            Key.Escape -> dismiss()
            else -> return false
        }
        return true
    }
}

@Composable
internal fun MentionList(menu: Mentions, modifier: Modifier) {
    val wide = app.isWide
    val list = rememberLazyListState()
    val config = LocalConfiguration.current
    val highlight = menu.moved || (config.keyboard == Configuration.KEYBOARD_QWERTY &&
        config.hardKeyboardHidden == Configuration.HARDKEYBOARDHIDDEN_NO)
    LaunchedEffect(menu, menu.index) {
        val layout = list.layoutInfo
        val item = layout.visibleItemsInfo.firstOrNull { it.index == menu.index }
        if (menu.index == 0 || item == null || item.offset < 0 || item.offset + item.size > layout.viewportEndOffset) {
            list.scrollToItem(menu.index)
        }
    }

    val count = tr("People to mention: %s", menu.people.size)
    val panel = modifier.floating(RoundedCornerShape(if (wide) 14.dp else 22.dp))
        .semantics { contentDescription = count; liveRegion = LiveRegionMode.Polite }
    @Composable fun person(index: Int, person: Mention.Person) {
        val marked = highlight && menu.index == index
        val label = tr("Mention %s", person.name)
        Row((if (wide) Modifier.fillMaxWidth() else Modifier).heightIn(min = 48.dp)
            .background(if (marked) Palette.selected else Palette.card, RoundedCornerShape(10.dp))
            .focusProperties { canFocus = false }
            .clickable(role = Role.Button) { menu.pick(person) }
            .semantics { contentDescription = label; selected = marked }
            .padding(horizontal = 10.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            Avatar(person.avatar, if (wide) 28.dp else 26.dp)
            Text(person.name, color = Palette.ink, style = font(15, FontWeight.Medium), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
    if (wide) {
        LazyColumn(panel.width(280.dp).heightIn(max = 322.dp), state = list, contentPadding = PaddingValues(5.dp)) {
            itemsIndexed(menu.people, key = { _, person -> person.id }) { index, item -> person(index, item) }
        }
    } else {
        LazyRow(panel, state = list, contentPadding = PaddingValues(horizontal = 5.dp)) {
            itemsIndexed(menu.people, key = { _, person -> person.id }) { index, item -> person(index, item) }
        }
    }
}
