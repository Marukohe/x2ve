package com.marukohe.x2ve.core

/** A change to the text being written, and where the selection goes afterwards. Ends are exclusive. */
data class TextEdit(val start: Int, val end: Int, val text: String, val selectionStart: Int, val selectionEnd: Int)

/** What the formatting buttons do. V2EX renders every reply as Markdown. */
object MarkdownEditing {
    enum class LineStyle { Quote, Bullets, Numbers }

    private class Marker(val style: LineStyle, val text: String, val indent: String, val number: Int?)

    /** Puts a marker such as ** around the selection, or takes it away if it is already there. */
    fun wrap(text: String, start: Int, end: Int, marker: String): TextEdit {
        val selected = text.substring(start, end)
        val from = start - marker.length
        val to = end + marker.length
        if (from >= 0 && to <= text.length && text.substring(from, to) == marker + selected + marker &&
            // One * next to another belongs to bold, not to italic.
            !(marker == "*" && text.getOrNull(from - 1) == '*')
        ) return TextEdit(from, to, selected, from, from + selected.length)
        return TextEdit(start, end, marker + selected + marker, start + marker.length, end + marker.length)
    }

    /** Inline code, or a fenced block if the selection spans lines. */
    fun code(text: String, start: Int, end: Int): TextEdit {
        if ('\n' !in text.substring(start, end)) return wrap(text, start, end, "`")
        val from = lineStart(text, start)
        val to = text.indexOf('\n', maxOf(from, end - if (text[end - 1] == '\n') 1 else 0)).let { if (it < 0) text.length else it + 1 }
        val body = text.substring(from, to).removeSuffix("\n") + "\n"
        return TextEdit(from, to, "```\n$body```\n", from + 4, from + 4 + body.length - 1)
    }

    /** Leaves the cursor in the part that is still missing. */
    fun link(text: String, start: Int, end: Int): TextEdit {
        val selected = text.substring(start, end)
        val isAddress = selected.startsWith("http://") || selected.startsWith("https://")
        val result = if (isAddress) "[]($selected)" else "[$selected]()"
        val cursor = start + if (isAddress || selected.isEmpty()) 1 else result.length - 1
        return TextEdit(start, end, result, cursor, cursor)
    }

    /** Turns the selected lines into a quote or list, or back if they all are one already. */
    fun toggle(style: LineStyle, text: String, start: Int, end: Int): TextEdit {
        val from = lineStart(text, start)
        val last = if (end > start && text[end - 1] == '\n') end - 1 else end
        val to = lineEnd(text, maxOf(from, last))
        val lines = text.substring(from, to).split("\n")
        val isOn = lines.all { marker(it)?.style == style }
        var result = lines.mapIndexed { index, line ->
            val plain = line.drop(marker(line)?.text?.length ?: 0)
            when {
                isOn -> plain
                style == LineStyle.Quote -> "> $plain"
                style == LineStyle.Bullets -> "- $plain"
                else -> "${index + 1}. $plain"
            }
        }.joinToString("\n")
        // Right after a paragraph, the first line would be read as part of it.
        if (!isOn && from > 0) {
            val before = text.substring(lineStart(text, from - 1), from - 1)
            if (before.isNotBlank() && marker(before)?.style != style) result = "\n$result"
        }
        return TextEdit(from, to, result, from + result.length, from + result.length)
    }

    /** What Enter does in a quote or list: starts the next item, or ends the list on an empty one. null for a plain line break. */
    fun newline(text: String, cursor: Int): TextEdit? {
        val from = lineStart(text, cursor)
        val to = lineEnd(text, cursor)
        val line = text.substring(from, to)
        val marker = marker(line) ?: return null
        if (cursor - from < marker.text.length) return null
        if (line == marker.text) return TextEdit(from, to, "", from, from)
        val next = "\n" + (marker.number?.let { "${marker.indent}${it + 1}. " } ?: marker.text)
        return TextEdit(cursor, cursor, next, cursor + next.length, cursor + next.length)
    }

    /** Whether the text starts with something that only works at the start of a line. */
    internal fun startsWithBlock(text: String) =
        marker(text.substringBefore('\n')) != null || text.startsWith("```") || Regex("^(?:#{1,6} |\\|)").containsMatchIn(text)

    private fun lineStart(text: String, at: Int) = if (at == 0) 0 else text.lastIndexOf('\n', at - 1) + 1
    private fun lineEnd(text: String, at: Int) = text.indexOf('\n', at).let { if (it < 0) text.length else it }

    private val pattern = Regex("^(\\s*)(?:(>|[-*+])|(\\d{1,9})\\.) ")
    private fun marker(line: String): Marker? {
        val match = pattern.find(line) ?: return null
        val (indent, sign, number) = match.destructured
        val style = if (number.isNotEmpty()) LineStyle.Numbers else if (sign == ">") LineStyle.Quote else LineStyle.Bullets
        return Marker(style, match.value, indent, number.toIntOrNull())
    }
}
