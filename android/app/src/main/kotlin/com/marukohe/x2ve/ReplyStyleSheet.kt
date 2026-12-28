package com.marukohe.x2ve

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.marukohe.x2ve.core.ReplyStyle

val ReplyStyle.title: String get() = when (this) {
    ReplyStyle.Flat -> tr("Flat")
    ReplyStyle.Strip -> tr("Quoted line")
    ReplyStyle.Chips -> tr("Links with preview")
    ReplyStyle.Nested -> tr("Nested box")
    ReplyStyle.Tree -> tr("Tree")
    ReplyStyle.Lines -> tr("Conversation lines")
    ReplyStyle.Quotes -> tr("Quoted replies")
}

/** Every choice is a small drawing of what it does. */
@Composable
fun ReplyStyleSheet(close: () -> Unit) {
    val view = LocalView.current
    Sheet(tr("Reply layout"), close) {
        Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(start = 18.dp, end = 18.dp, top = 6.dp, bottom = 26.dp), Arrangement.spacedBy(18.dp)) {
            for (pair in ReplyStyle.entries.chunked(2)) Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                for (style in pair) {
                    val isSelected = settings.replyStyle == style
                    Column(Modifier.weight(1f).selectable(isSelected, null, null, role = Role.RadioButton) { view.tick(); settings.replyStyle = style },
                        Arrangement.spacedBy(9.dp), Alignment.CenterHorizontally) {
                        Drawing(style, Modifier.fillMaxWidth().height(112.dp).clip(cardShape).background(Palette.card)
                            .border(2.dp, if (isSelected) Palette.accent else Color.Transparent, cardShape))
                        Text(style.title, color = if (isSelected) Palette.ink else Palette.soft, maxLines = 1, style = font(14, if (isSelected) FontWeight.SemiBold else FontWeight.Normal))
                    }
                }
                if (pair.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun Drawing(style: ReplyStyle, modifier: Modifier) {
    val gray = Palette.soft.copy(alpha = 0.32f)
    val name = Palette.soft.copy(alpha = 0.6f)
    val accent = Palette.accent
    val faint = accent.copy(alpha = 0.14f)
    val box = Palette.subtle
    val edge = Palette.selected
    val card = Palette.card
    val rails = railColors()
    // Everything below is in dp.
    Canvas(modifier) {
        val right = size.width / density - 16
        scale(density, Offset.Zero) {
            fun bar(x: Float, y: Float, width: Float, color: Color, height: Float = 4f) = drawRoundRect(color, Offset(x, y), Size(minOf(width, right - x), height), CornerRadius(2f))
            fun reply(x: Float, y: Float, width: Float, size: Float = 13f) {
                drawCircle(name, size / 2, Offset(x + size / 2, y + size / 2))
                bar(x + size + 7, y + 1, 24f, name)
                if (width > 0) bar(x + size + 7, y + 9, width, gray)
            }
            fun line(color: Color, width: Float, x1: Float, y1: Float, x2: Float, y2: Float) = drawLine(color, Offset(x1, y1), Offset(x2, y2), width)
            fun divider(y: Float) = line(edge, 0.7f, 16f, y, right, y)
            fun panel(color: Color, x: Float, y: Float, width: Float, height: Float, radius: Float, border: Boolean = false) {
                drawRoundRect(color, Offset(x, y), Size(width, height), CornerRadius(radius))
                if (border) drawRoundRect(edge, Offset(x, y), Size(width, height), CornerRadius(radius), Stroke(0.8f))
            }
            when (style) {
                ReplyStyle.Flat -> {
                    reply(16f, 14f, 90f); reply(16f, 46f, 66f); reply(16f, 78f, 80f)
                    divider(37f); divider(69f)
                }
                ReplyStyle.Strip -> {
                    reply(16f, 14f, 86f); divider(36f); reply(16f, 45f, 0f); divider(82f)
                    bar(36f, 54f, 90f, faint, 9f); bar(36f, 54f, 2f, accent, 9f); bar(42f, 57f, 20f, accent, 3f); bar(36f, 69f, 76f, gray)
                    reply(16f, 90f, 60f)
                }
                ReplyStyle.Chips -> {
                    reply(16f, 14f, 86f); bar(36f, 31f, 18f, faint, 8f); bar(58f, 31f, 18f, faint, 8f); divider(46f)
                    reply(16f, 55f, 70f); bar(64f, 54f, 20f, faint, 8f); bar(68f, 57f, 12f, accent, 3f)
                    panel(box, 72f, 66f, maxOf(right - 72, 40f), 34f, 6f, border = true)
                    reply(79f, 74f, 40f, 10f)
                }
                ReplyStyle.Nested -> {
                    reply(16f, 12f, 86f)
                    panel(box, 36f, 32f, right - 36, 68f, 7f)
                    reply(43f, 38f, 60f, 11f); reply(43f, 59f, 44f, 11f); reply(43f, 80f, 54f, 11f)
                }
                ReplyStyle.Tree -> {
                    drawPath(Path().apply {
                        moveTo(22.5f, 28f); lineTo(22.5f, 90f); quadraticTo(22.5f, 95f, 28f, 95f)
                        moveTo(22.5f, 38f); quadraticTo(22.5f, 44f, 28f, 44f)
                        moveTo(38.5f, 53f); lineTo(38.5f, 64f); quadraticTo(38.5f, 70f, 44f, 70f)
                    }, edge, style = Stroke(1.3f))
                    reply(16f, 12f, 80f); reply(32f, 38f, 60f); reply(48f, 63f, 50f); reply(32f, 88f, 66f)
                }
                ReplyStyle.Lines -> {
                    line(rails[0], 1.8f, 25f, 18f, 25f, 98f)
                    line(rails[1], 1.8f, 16f, 38f, 16f, 78f)
                    listOf(76f, 54f, 70f, 48f, 62f).forEachIndexed { index, width ->
                        val x = if (index % 2 == 0) 25f else 16f
                        val y = 18f + index * 20
                        line(rails[index % 2], 1.8f, x, y, 34f, y)
                        drawCircle(rails[index % 2], 2.5f, Offset(x, y))
                        reply(36f, y - 6, width, 12f)
                    }
                }
                ReplyStyle.Quotes -> {
                    reply(16f, 14f, 0f)
                    panel(box, 36f, 26f, right - 36, 54f, 6f)
                    bar(43f, 32f, 24f, name)
                    panel(card, 43f, 40f, right - 50, 22f, 5f, border = true)
                    bar(49f, 45f, 18f, name); bar(49f, 53f, 50f, gray); bar(43f, 69f, 60f, gray)
                    bar(36f, 88f, 90f, gray); bar(36f, 96f, 60f, gray)
                }
            }
        }
    }
}
