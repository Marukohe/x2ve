package com.marukohe.x2ve

import android.content.Context
import android.content.Intent
import androidx.browser.customtabs.CustomTabColorSchemeParams
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import com.marukohe.x2ve.core.Block
import com.marukohe.x2ve.core.NodeRef
import com.marukohe.x2ve.core.Span

/** What tapping a link does here. Sheets close first. */
val LocalOpenLink = staticCompositionLocalOf<(String) -> Unit> { {} }
val LocalShowImage = staticCompositionLocalOf<(String) -> Unit> { {} }

// Some devices map the system monospace family to the user's proportional font.
private val codeFont = FontFamily(Font(R.font.jetbrains_mono_nl))

/** Topics, nodes and members on the site open directly in the app. */
fun route(url: String): Route? {
    val uri = url.toUri()
    val host = uri.host ?: return null
    if (host != "v2ex.com" && !host.endsWith(".v2ex.com")) return null
    val parts = uri.pathSegments
    if (parts.size != 2) return null
    return when (parts[0]) {
        "t" -> parts[1].toIntOrNull()?.let { Route.Topic(it) }
        "go" -> Route.Node(NodeRef(parts[1], parts[1]))
        "member" -> Route.Member(parts[1])
        else -> null
    }
}

/** Shows a web page on top of the app. */
fun openPage(context: Context, url: String, toolbar: Color) {
    if (!url.startsWith("http://") && !url.startsWith("https://")) return openOutside(context, url)
    val colors = CustomTabColorSchemeParams.Builder().setToolbarColor(toolbar.toArgb()).build()
    val scheme = if (settings.isDark) CustomTabsIntent.COLOR_SCHEME_DARK else CustomTabsIntent.COLOR_SCHEME_LIGHT
    try { CustomTabsIntent.Builder().setShowTitle(true).setDefaultColorSchemeParams(colors).setColorScheme(scheme).build().launchUrl(context, url.toUri()) }
    catch (_: android.content.ActivityNotFoundException) {}
}

fun openOutside(context: Context, url: String) {
    try { context.startActivity(Intent(Intent.ACTION_VIEW, url.toUri()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    catch (_: android.content.ActivityNotFoundException) {}
}

/** Renders the content blocks of the spec. A selection can span everything inside. */
@Composable
fun RichContent(blocks: List<Block>, size: Int, modifier: Modifier = Modifier) {
    SelectionContainer(modifier) { Blocks(blocks, size, Palette.ink) }
}

@Composable
private fun Blocks(blocks: List<Block>, size: Int, color: Color, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth(), Arrangement.spacedBy((size * 0.8f).dp)) { for (block in blocks) BlockView(block, size, color) }
}

@Composable
private fun BlockView(block: Block, size: Int, color: Color) {
    when (block) {
        is Block.Paragraph -> SpanText(block.spans, size, color)
        is Block.Heading -> SpanText(block.spans, size + maxOf(0, 5 - block.level), color, FontWeight.SemiBold)
        is Block.Quote -> Row(Modifier.height(IntrinsicSize.Min)) {
            Box(Modifier.width(3.dp).fillMaxHeight().background(Palette.selected, CircleShape))
            Blocks(block.blocks, size - 1, Palette.soft, Modifier.padding(start = 12.dp))
        }
        is Block.ListBlock -> Column(verticalArrangement = Arrangement.spacedBy((size * 0.45f).dp)) {
            block.items.forEachIndexed { index, item ->
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(if (block.ordered) "${index + 1}." else "•", Modifier.widthIn(min = 18.dp), color = Palette.soft, textAlign = TextAlign.End, style = font(size, spacing = 1.55f))
                    Blocks(item, size, color)
                }
            }
        }
        is Block.Code -> Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Palette.subtle)) {
            Text(block.text, Modifier.padding(14.dp), color = Palette.ink, style = font(14, spacing = 1.45f, family = codeFont))
        }
        is Block.Image -> ContentImage(block.url, block.link)
        is Block.Table -> Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Palette.subtle).horizontalScroll(rememberScrollState())) {
            Table(block.rows, size - 2, color)
        }
        Block.Divider -> Hairline(Modifier.padding(vertical = 4.dp))
    }
}

@Composable
private fun SpanText(spans: List<Span>, size: Int, color: Color, weight: FontWeight = FontWeight.Normal) {
    Text(styled(spans), color = color, style = font(size, weight, spacing = 1.55f))
}

@Composable
private fun styled(spans: List<Span>): AnnotatedString {
    val open = LocalOpenLink.current
    val accent = Palette.accent
    val codeBackground = Palette.subtle
    return remember(spans, accent, open) {
        buildAnnotatedString {
            for (span in spans) {
                val style = SpanStyle(
                    fontWeight = if (span.bold) FontWeight.SemiBold else null, fontStyle = if (span.italic) FontStyle.Italic else null,
                    fontFamily = if (span.code) codeFont else null, background = if (span.code) codeBackground else Color.Unspecified,
                    textDecoration = if (span.strike) TextDecoration.LineThrough else null, color = if (span.link != null) accent else Color.Unspecified,
                )
                val link = span.link
                if (link == null) withStyle(style) { append(span.text) }
                else withLink(LinkAnnotation.Clickable(link, TextLinkStyles(style)) { open(link) }) { append(span.text) }
            }
        }
    }
}

/** Columns as wide as their longest cell, up to a limit. */
@Composable
private fun Table(rows: List<List<List<Span>>>, size: Int, color: Color) {
    val columns = rows.maxOf { it.size }
    Layout({
        rows.forEachIndexed { index, row ->
            repeat(columns) { column -> SpanText(row.getOrElse(column) { emptyList() }, size, color, if (index == 0) FontWeight.SemiBold else FontWeight.Normal) }
        }
        repeat(rows.size - 1) { Hairline() }
    }, Modifier.padding(14.dp)) { measurables, _ ->
        val gap = 18.dp.roundToPx()
        val space = 9.dp.roundToPx()
        val cells = measurables.take(rows.size * columns).map { it.measure(Constraints(maxWidth = 220.dp.roundToPx())) }
        val widths = List(columns) { column -> rows.indices.maxOf { cells[it * columns + column].width } }
        val heights = rows.indices.map { row -> (0 until columns).maxOf { cells[row * columns + it].height } }
        val width = widths.sum() + gap * (columns - 1)
        val lines = measurables.drop(cells.size).map { it.measure(Constraints(minWidth = width, maxWidth = width)) }
        layout(width, heights.sum() + space * 2 * (rows.size - 1)) {
            var y = 0
            for (row in rows.indices) {
                if (row > 0) { y += space; lines[row - 1].place(0, y); y += space }
                var x = 0
                for (column in 0 until columns) { cells[row * columns + column].place(x, y); x += widths[column] + gap }
                y += heights[row]
            }
        }
    }
}
