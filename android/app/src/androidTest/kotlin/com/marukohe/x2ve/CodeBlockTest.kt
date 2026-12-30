package com.marukohe.x2ve

import android.graphics.Bitmap
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import com.marukohe.x2ve.core.Block
import com.marukohe.x2ve.core.Conversation
import com.marukohe.x2ve.core.Reply
import com.marukohe.x2ve.core.ReplyStyle
import com.marukohe.x2ve.core.Span
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** The actual topic renderer and nested reply row, with local content only. */
class CodeBlockTest {
    @get:Rule val rule = createComposeRule()
    private val horizontalScroll = SemanticsMatcher.keyIsDefined(SemanticsProperties.HorizontalScrollAxisRange)

    private fun layoutOf(source: String): TextLayoutResult {
        val results = mutableListOf<TextLayoutResult>()
        rule.onNodeWithText(source).performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(results)) }
        return results.single()
    }

    private fun wrapped(source: String): TextLayoutResult {
        val layout = layoutOf(source)
        assertEquals(source, layout.layoutInput.text.text)
        assertTrue(layout.lineCount > source.lines().size)
        assertFalse(layout.hasVisualOverflow)
        assertEquals(source.length, layout.getLineEnd(layout.lineCount - 1))
        return layout
    }

    @Test fun blockAndInlineCodeUseFixedWidthGlyphs() {
        val sample = "iiiiWWWW"
        rule.setContent {
            X2VETheme {
                RichContent(listOf(Block.Code(sample), Block.Paragraph(listOf(Span("val "), Span(sample, code = true)))), 17)
            }
        }
        // The system's monospace family can resolve to a proportional font. Compare actual advances.
        for (text in listOf(sample, "val $sample")) {
            val layout = layoutOf(text)
            val start = text.indexOf(sample)
            fun width(from: Int) = (from until from + 4).sumOf { layout.getBoundingBox(it).width.toDouble() }
            assertEquals(text, width(start), width(start + 4), 1.0)
        }
    }

    @Test fun codeFitsTheTopicAndNarrowReplies() {
        val code = """
            fun labels(items: List<String>) {
                val names = items.filter { it.isNotBlank() }.map { it.trim() }.sorted().joinToString(", ")
                println(names)
            }
        """.trimIndent()
        val token = "0123456789abcdef".repeat(6)
        val replies = listOf(
            Reply(1, 1, "reader", null, false, null, 0, listOf(Block.Paragraph(listOf(Span("没有空格的长串也能换行吗？"))))),
            Reply(2, 2, "sample", null, true, null, 0, listOf(Block.Code(token)), parentID = 1),
        )
        val rows = Conversation(replies).rows(replies, ReplyStyle.Nested)
        val previous = settings.appearance
        try {
            rule.setContent {
                X2VETheme {
                    Box(Modifier.fillMaxSize().background(Palette.canvas).safeDrawingPadding()) {
                        Column(Modifier.widthIn(max = 400.dp).fillMaxWidth().testTag("sample").background(Palette.canvas)
                            .verticalScroll(rememberScrollState()).padding(20.dp)) {
                            RichContent(listOf(Block.Heading(1, listOf(Span("按名称排序"))), Block.Code(code)), 17, Modifier.padding(bottom = 20.dp))
                            rows.forEach { ThreadRowView(it, ReplyStyle.Nested, Modifier, {}, {}, {}) }
                        }
                    }
                }
            }
            val shots = InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir("shots")!!
            for (appearance in listOf(Appearance.Light, Appearance.Dark)) {
                rule.runOnIdle { settings.appearance = appearance }
                rule.onNode(horizontalScroll).assertDoesNotExist()
                val topic = wrapped(code)
                val indent = code.indexOf("    val")
                assertEquals(indent, topic.getLineStart(topic.getLineForOffset(indent)))
                assertTrue(wrapped(token).size.width < topic.size.width)
                val image = rule.onNodeWithTag("sample").captureToImage().asAndroidBitmap()
                shots.resolve("code-${appearance.name.lowercase()}.png").outputStream().use {
                    assertTrue(image.compress(Bitmap.CompressFormat.PNG, 100, it))
                }
            }
        } finally {
            rule.runOnIdle { settings.appearance = previous }
        }
    }

    @Test fun wideTableStillScrolls() {
        val cells = List(6) { listOf(Span("Column ${it + 1}")) }
        rule.setContent {
            X2VETheme { RichContent(listOf(Block.Table(listOf(cells))), 17, Modifier.widthIn(max = 240.dp)) }
        }
        val range = rule.onNode(horizontalScroll).fetchSemanticsNode().config[SemanticsProperties.HorizontalScrollAxisRange]
        assertTrue(range.maxValue() > 0f)
        rule.onNode(horizontalScroll).performTouchInput { swipeLeft() }
        rule.waitUntil(5_000) { range.value() > 0f }
    }
}
