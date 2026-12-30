package com.marukohe.x2ve

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.marukohe.x2ve.core.Reply
import com.marukohe.x2ve.core.plainText

/** Selection follows the author, even when the row represents a different floor from the one being answered. */
@Composable
fun RecipientSheet(candidates: List<Reply>, selected: List<Reply>, toggle: (Reply) -> Unit, close: () -> Unit) {
    val view = LocalView.current
    Sheet(tr("Add people"), close, end = { sheet ->
        TextButton({ sheet.close {} }) { Text(tr("Done"), style = font(16, FontWeight.Medium)) }
    }) {
        LazyColumn(Modifier.padding(start = 18.dp, end = 18.dp, bottom = 22.dp).clip(cardShape).background(Palette.card)) {
            itemsIndexed(candidates, { _, reply -> reply.author.lowercase() }) { index, reply ->
                if (index > 0) Hairline(Modifier.padding(start = 64.dp))
                val checked = selected.any { it.author.equals(reply.author, ignoreCase = true) }
                Row(Modifier.fillMaxWidth().toggleable(checked, enabled = !checked || selected.size > 1, role = Role.Checkbox) {
                    view.tick()
                    toggle(reply)
                }.padding(horizontal = 16.dp, vertical = 13.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                    Avatar(reply.avatar, 36.dp)
                    Column(Modifier.weight(1f), Arrangement.spacedBy(4.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(reply.author, Modifier.weight(1f, fill = false), color = Palette.ink, style = font(15, FontWeight.Medium),
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(tr("Floor %s", reply.floor), color = Palette.soft, style = font(13))
                        }
                        Text(reply.content.plainText(tr("[image]")).replace('\n', ' '), color = Palette.soft, style = font(14),
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Checkbox(checked, onCheckedChange = null)
                }
            }
        }
    }
}
