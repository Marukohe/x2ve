package com.marukohe.x2ve.core

import org.jsoup.nodes.Element
import org.jsoup.nodes.Node
import org.jsoup.nodes.TextNode

data class Span(
    val text: String, val bold: Boolean = false, val italic: Boolean = false, val code: Boolean = false,
    val strike: Boolean = false, val link: String? = null,
)

/** Content blocks; see spec/README.md. */
sealed interface Block {
    data class Paragraph(val spans: List<Span>) : Block
    data class Heading(val level: Int, val spans: List<Span>) : Block
    data class Quote(val blocks: List<Block>) : Block
    data class ListBlock(val ordered: Boolean, val items: List<List<Block>>) : Block
    data class Code(val text: String) : Block
    data class Image(val url: String, val link: String?) : Block
    data class Table(val rows: List<List<List<Span>>>) : Block
    data object Divider : Block
}

private fun List<Span>.joined() = joinToString("") { it.text }

/** For quote previews and finding @mentions; carries no formatting. */
fun List<Block>.plainText(image: String = "[image]"): String = joinToString("\n") { block ->
    when (block) {
        is Block.Paragraph -> block.spans.joined()
        is Block.Heading -> block.spans.joined()
        is Block.Quote -> block.blocks.plainText(image)
        is Block.ListBlock -> block.items.joinToString("\n") { it.plainText(image) }
        is Block.Code -> block.text
        is Block.Image -> image
        is Block.Table -> block.rows.joinToString("\n") { row -> row.joinToString(" ") { it.joined() } }
        Block.Divider -> ""
    }
}

internal class RichParser private constructor() {
    private data class Style(
        val bold: Boolean = false, val italic: Boolean = false, val code: Boolean = false, val strike: Boolean = false, val link: String? = null,
    )

    private val blocks = mutableListOf<Block>()
    private val spans = mutableListOf<Span>()

    private fun append(raw: String, style: Style) {
        var text = raw
        val previous = spans.lastOrNull()?.text?.lastOrNull()
        if (text != "\n") {
            text = text.replace(space, " ")
            if (previous == null || previous == '\n' || previous == ' ') text = text.removePrefix(" ")
        } else if (previous == ' ') {
            val last = spans.removeAt(spans.lastIndex)
            if (last.text.length > 1) spans += last.copy(text = last.text.dropLast(1))
        }
        if (text.isEmpty()) return
        val span = Span(text, style.bold, style.italic, style.code, style.strike, style.link)
        val last = spans.lastOrNull()
        if (last != null && last.copy(text = text) == span) spans[spans.lastIndex] = last.copy(text = last.text + text)
        else spans += span
    }

    private fun flush() {
        while (spans.isNotEmpty()) {
            val text = spans.first().text.trimStart()
            if (text.isEmpty()) spans.removeAt(0) else { spans[0] = spans[0].copy(text = text); break }
        }
        while (spans.isNotEmpty()) {
            val text = spans.last().text.trimEnd()
            if (text.isEmpty()) spans.removeAt(spans.lastIndex) else { spans[spans.lastIndex] = spans.last().copy(text = text); break }
        }
        if (spans.isNotEmpty()) blocks += Block.Paragraph(spans.toList())
        spans.clear()
    }

    private fun walk(node: Node, outer: Style) {
        if (node is TextNode) return append(node.wholeText, outer)
        if (node !is Element) return
        var style = outer
        val tag = node.normalName()
        when (tag) {
            "script", "style", "button", "svg" -> return
            "br" -> return append("\n", style)
            "hr" -> { flush(); blocks += Block.Divider; return }
            "h1", "h2", "h3", "h4", "h5", "h6" -> {
                flush()
                val line = inline(node)
                if (line.isNotEmpty()) blocks += Block.Heading(tag.last().digitToInt(), line)
                return
            }
            "blockquote" -> {
                flush()
                val inner = parse(node)
                if (inner.isNotEmpty()) blocks += Block.Quote(inner)
                return
            }
            "ul", "ol" -> {
                flush()
                val items = node.children().filter { it.normalName() == "li" }.map(::parse)
                if (items.isNotEmpty()) blocks += Block.ListBlock(tag == "ol", items)
                return
            }
            "pre" -> {
                flush()
                val text = rawText(node).trimEnd('\n', '\r')
                if (text.isNotEmpty()) blocks += Block.Code(text)
                return
            }
            "table" -> {
                flush()
                val rows = node.select("tr").map { row -> row.children().map(::inline) }
                if (rows.isNotEmpty()) blocks += Block.Table(rows)
                return
            }
            "img" -> {
                val url = absolute(node.attr("src").ifEmpty { return })
                flush()
                blocks += Block.Image(url, style.link.takeIf { it != url })
                return
            }
            "iframe" -> {
                val url = absolute(node.attr("src").ifEmpty { return })
                flush()
                blocks += Block.Paragraph(listOf(Span(url, link = url)))
                return
            }
            "strong", "b" -> style = style.copy(bold = true)
            "em", "i" -> style = style.copy(italic = true)
            "del", "s", "strike" -> style = style.copy(strike = true)
            "code" -> style = style.copy(code = true)
            "a" -> {
                val href = node.attr("href")
                if (href.isNotEmpty() && !href.startsWith("javascript:")) style = style.copy(link = absolute(href))
            }
        }
        val isBlock = tag in blockTags
        if (isBlock) flush()
        node.childNodes().forEach { walk(it, style) }
        if (isBlock) flush()
    }

    companion object {
        private val space = Regex("[ \\t\\r\\n]+")
        private val blockTags = setOf("p", "div", "section", "article", "li", "dl", "dt", "dd", "figure")

        fun parse(element: Element): List<Block> = RichParser().run {
            element.childNodes().forEach { walk(it, Style()) }
            flush()
            blocks
        }

        fun absolute(url: String) = when {
            url.startsWith("//") -> "https:$url"
            url.startsWith("/") -> "https://www.v2ex.com$url"
            else -> url
        }

        private fun rawText(node: Node): String = when {
            node is TextNode -> node.wholeText
            node.normalName() == "br" -> "\n"
            else -> node.childNodes().joinToString("", transform = ::rawText)
        }

        private fun inline(element: Element): List<Span> = parse(element).flatMap { block ->
            when (block) {
                is Block.Paragraph -> block.spans
                is Block.Heading -> block.spans
                else -> listOf(Span(listOf(block).plainText()))
            }
        }
    }
}
