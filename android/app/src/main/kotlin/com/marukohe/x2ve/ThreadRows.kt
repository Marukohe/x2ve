package com.marukohe.x2ve

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import com.marukohe.x2ve.core.Rail
import com.marukohe.x2ve.core.Reply
import com.marukohe.x2ve.core.ReplyStyle
import com.marukohe.x2ve.core.ThreadRow
import com.marukohe.x2ve.core.plainText

/** Where things are in the reply list, in dp. The avatars of first comments are 32 wide, those of answers in a tree or box 24. */
private object Place {
    fun avatar(depth: Int) = if (depth == 0) 0 else 44 + (depth - 1) * 24
    fun line(level: Int) = if (level == 0) 16 else avatar(level) + 12
    /** The lanes partly use the page's margin. */
    fun gutter(lanes: Int) = if (lanes == 0) 0 else (lanes - 1) * 9 + 5
    fun rail(lane: Int, lanes: Int) = gutter(lanes) - 9 - lane * 9
}

@Composable
fun ThreadRowView(row: ThreadRow, style: ReplyStyle, modifier: Modifier, openThread: () -> Unit, more: () -> Unit, fold: () -> Unit) {
    val even = Modifier.padding(top = 16.dp, bottom = 18.dp)
    Column(modifier) {
        if (row.depth == 0) Hairline()
        when (style) {
            ReplyStyle.Flat -> ReplyRow(row.reply, even, openThread = openThread, more = more)
            ReplyStyle.Strip -> ReplyRow(row.reply, even, quoted = row.parent, openThread = openThread, more = more)
            ReplyStyle.Chips -> ReplyRow(row.reply, even, chip = row.parent, answers = row.answers, openThread = openThread, more = more)
            ReplyStyle.Quotes -> ReplyRow(row.reply, even, ancestors = row.ancestors, openThread = openThread, more = more)
            ReplyStyle.Tree -> Tree(row, openThread, more, fold)
            ReplyStyle.Nested -> {
                val top = if (row.opens) 14.dp else 0.dp
                val bottom = if (row.continues) 0.dp else 14.dp
                if (row.depth == 0) Threaded(row, Modifier.padding(top = 16.dp, bottom = if (row.continues) 12.dp else 18.dp), openThread, more, fold)
                else Column(Modifier.padding(start = 44.dp, bottom = if (row.continues) 0.dp else 18.dp)
                    .background(Palette.subtle, RoundedCornerShape(top, top, bottom, bottom)).padding(horizontal = 12.dp)) {
                    if (!row.opens) Box(Modifier.fillMaxWidth().size(0.6.dp).background(Palette.selected))
                    Threaded(row, Modifier.padding(vertical = 12.dp), openThread, more, fold)
                }
            }
            ReplyStyle.Lines -> {
                // Joined to an earlier reply on this page, the line says whom this answers unless another reply lies between.
                val isJoined = row.rails.any { it.isStation && (it.above || it.pausesAbove) }
                val colors = railColors()
                ReplyRow(row.reply, Modifier.drawBehind { rails(row, colors) }.padding(start = Place.gutter(row.lanes).dp).then(even),
                    quoted = row.parent.takeIf { !isJoined }, target = row.parent.takeIf { row.jumps }, openThread = openThread, more = more)
            }
        }
    }
}

/** The parent of a first comment is on another page. An answer's position says whom it answers, except below the deepest level. */
@Composable
private fun Threaded(row: ThreadRow, modifier: Modifier, openThread: () -> Unit, more: () -> Unit, fold: () -> Unit) =
    ReplyRow(row.reply, modifier, quoted = row.parent.takeIf { row.depth == 0 }, target = row.parent.takeIf { row.depth > 0 && !row.isUnderParent },
        hidden = if (row.isFolded) row.descendants else 0, unfold = fold, isSmall = row.depth > 0, openThread = openThread, more = more)

@Composable
private fun Tree(row: ThreadRow, openThread: () -> Unit, more: () -> Unit, fold: () -> Unit) {
    val color = Palette.selected
    val top = if (row.depth > 0) 10 else 16
    val size = if (row.depth > 0) 24 else 32
    Box {
        Threaded(row, Modifier.drawBehind {
            val stroke = Stroke(1.5.dp.toPx(), cap = StrokeCap.Round)
            if (row.depth > 0) {
                val x = Place.line(row.depth - 1).dp.toPx()
                val y = 22.dp.toPx()  // Center line of this avatar
                val radius = (if (row.depth == 1) 10 else 7).dp.toPx()
                drawPath(Path().apply {
                    moveTo(x, 0f); lineTo(x, y - radius); quadraticTo(x, y, x + radius, y)
                    lineTo(maxOf(x + radius, (Place.avatar(row.depth) - 6).dp.toPx()), y)
                }, color, style = stroke)
            }
            for (level in row.levels) {
                val x = Place.line(level).dp.toPx()
                drawLine(color, Offset(x, if (level < row.depth) 0f else (top + size + 5).dp.toPx()), Offset(x, this.size.height), stroke.width)
            }
        }.padding(start = Place.avatar(row.depth).dp, top = top.dp, bottom = if (row.continues) 10.dp else 18.dp), openThread, more, fold)
        if (row.depth in row.levels) {
            val label = tr("Fold the replies to floor %s", row.reply.floor)
            val canvas = Palette.canvas
            val soft = Palette.soft
            Box(Modifier.matchParentSize()) {
                Box(Modifier.offset((Place.avatar(row.depth) - 4).dp).padding(top = (top + size).dp).size((size + 8).dp, 1000.dp)
                    .clickable(null, null, role = Role.Button, onClick = fold).semantics { contentDescription = label }
                    .drawBehind {
                        // Further down, the line alone is enough and keeps the page quiet.
                        if (row.depth > 0) return@drawBehind
                        val center = Offset(this.size.width / 2, 13.dp.toPx())
                        drawCircle(canvas, 7.5.dp.toPx(), center)
                        drawCircle(color, 7.dp.toPx(), center, style = Stroke(1.dp.toPx()))
                        drawLine(soft, center - Offset(3.dp.toPx(), 0f), center + Offset(3.dp.toPx(), 0f), 1.4.dp.toPx(), StrokeCap.Round)
                    })
            }
        }
    }
}

private val lightRails = listOf(0xFF485CC7, 0xFF28845B, 0xFFAC6319, 0xFF8E5CC7, 0xFF217F93, 0xFFC64773).map(::Color)
private val darkRails = listOf(0xFF7B8FE8, 0xFF4FC08D, 0xFFF0A050, 0xFFB08BE8, 0xFF5CC4DD, 0xFFE07AA0).map(::Color)

fun railColors(): List<Color> = if (settings.isDark) darkRails else lightRails

/** The colored lines beside one row, joined to its avatar if it is on one of them. */
private fun DrawScope.rails(row: ThreadRow, colors: List<Color>) {
    val y = 32.dp.toPx()
    val width = 2.dp.toPx()
    val dots = PathEffect.dashPathEffect(floatArrayOf(0.1f, 4.5.dp.toPx()))
    val station = row.rails.firstOrNull { it.isStation }
    fun x(rail: Rail) = Place.rail(rail.lane, row.lanes).dp.toPx()
    for (rail in row.rails) {
        val x = x(rail)
        val color = colors[rail.color]
        // Lines between a station and its avatar are cut, so that it is clear which one it belongs to.
        val gap = if (station != null && rail.lane < station.lane) 4.dp.toPx() else 0f
        if (rail.above) drawLine(color, Offset(x, 0f), Offset(x, y - gap), width)
        if (rail.below) drawLine(color, Offset(x, y + gap), Offset(x, size.height), width)
        if (rail.pausesAbove) drawLine(color, Offset(x, y - 20.dp.toPx()), Offset(x, y - 6.dp.toPx()), width, StrokeCap.Round, dots)
        if (rail.pausesBelow) drawLine(color, Offset(x, y + 7.dp.toPx()), Offset(x, y + 20.dp.toPx()), width, StrokeCap.Round, dots)
    }
    if (station != null) {
        val x = x(station)
        drawLine(colors[station.color], Offset(x, y), Offset(Place.gutter(row.lanes).dp.toPx() - 1.dp.toPx(), y), width)
        drawCircle(colors[station.color], 3.5.dp.toPx(), Offset(x, y))
    }
}

/** A reply inside another, with the one it answers inside it in turn. */
@Composable
fun ReplyQuote(chain: List<Reply>, modifier: Modifier = Modifier, isBright: Boolean = false) {
    val reply = chain.firstOrNull() ?: return
    val shape = RoundedCornerShape(10.dp)
    // Every other one is bright.
    Column(modifier.fillMaxWidth().background(if (isBright) Palette.canvas else Palette.subtle, shape).border(0.6.dp, Palette.line, shape)
        .padding(horizontal = 12.dp, vertical = 10.dp), Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(reply.author, Modifier.weight(1f, fill = false), color = Palette.ink, maxLines = 1, overflow = TextOverflow.Ellipsis, style = font(13, FontWeight.Medium))
            Text("#${reply.floor}", color = Palette.soft, maxLines = 1, softWrap = false, style = font(12))
        }
        if (chain.size > 1) ReplyQuote(chain.drop(1), isBright = !isBright)
        Text(reply.content.plainText(tr("[image]")), color = Palette.soft, maxLines = 6, overflow = TextOverflow.Ellipsis, style = font(14, spacing = 1.45f))
    }
}

/** Names a reply and shows it in place when tapped. */
@Composable
fun ReplyChip(reply: Reply, isParent: Boolean = false) {
    var isShown by remember { mutableStateOf(false) }
    val label = if (isParent) tr("Reply to floor %s, %s", reply.floor, reply.author) else "${reply.author} #${reply.floor}"
    Box {
        Row(Modifier.clip(CircleShape).background(Palette.accent.copy(alpha = 0.1f)).clickable(role = Role.Button) { isShown = true }
            .semantics(mergeDescendants = true) { contentDescription = label }.padding(horizontal = 7.dp, vertical = 4.dp),
            Arrangement.spacedBy(3.dp), Alignment.CenterVertically) {
            if (isParent) Symbol("reply", 13, Palette.accent)
            Text(if (isParent) "#${reply.floor}" else "${reply.author} #${reply.floor}", color = Palette.accent, maxLines = 1, softWrap = false, style = font(12))
        }
        if (isShown) {
            val margin = with(LocalDensity.current) { 12.dp.roundToPx() }
            Popup(remember(margin) { Beside(margin) }, { isShown = false }, PopupProperties(focusable = true)) {
                val open = LocalOpenLink.current
                CompositionLocalProvider(LocalOpenLink provides { url -> isShown = false; open(url) }) {
                    ReplyRow(reply, Modifier.padding(4.dp).widthIn(max = 340.dp).floating(cardShape).heightIn(max = 340.dp).verticalScroll(rememberScrollState()).padding(16.dp))
                }
            }
        }
    }
}

/** Above what was tapped, or below it if there is no room. */
private class Beside(private val margin: Int) : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize): IntOffset {
        val x = (anchorBounds.center.x - popupContentSize.width / 2).coerceIn(margin, maxOf(margin, windowSize.width - popupContentSize.width - margin))
        val above = anchorBounds.top - popupContentSize.height
        // The status bar and the buttons at the top stay free.
        return IntOffset(x, if (above > margin * 8) above else anchorBounds.bottom)
    }
}

@Composable
fun ReplyAnswers(replies: List<Reply>, modifier: Modifier = Modifier) {
    Row(modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
        Text(tr("Answers"), color = Palette.soft, maxLines = 1, softWrap = false, style = font(12))
        for (reply in replies) ReplyChip(reply)
    }
}
