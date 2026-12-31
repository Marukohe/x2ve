package com.marukohe.x2ve.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class MentionTest {
    private val ann = Mention.Person("Ann", null)
    private fun reply(floor: Int, author: String) = Reply(floor, floor, author, "$floor.png", false, null, 0, emptyList())

    @Test fun triggerAndCursor() {
        for (before in listOf("", "hi ", "hi\n", "好", "😀", "，", "(", "@ann ", "@", "é")) {
            assertEquals("", Mention.query("$before@", before.length + 1)?.name, before)
        }
        for (text in listOf("", "ann", "x@", "a.b@site", "1@", "_@", "@ann ", "@ann\n", "@安", "@a b")) {
            assertNull(Mention.query(text, text.length), text)
        }
        assertEquals("a_B-1.c", Mention.query("@a_B-1.c", 8)?.name)
        assertEquals(Mention.Query(2, 5, "an"), Mention.query("😀@ann", 5))
        assertNull(Mention.query("@ann", 1, 3))
        assertNull(Mention.query("@ann", 0))
    }

    @Test fun composingPinyin() {
        for (separator in listOf(" ", "'", "’", "\u2006")) {
            val text = "@ma${separator}ru!"
            val query = Mention.Query(0, 6, "maru")
            assertEquals(query, Mention.query(text, 3, 5, 1 until 6))
            assertEquals(query, Mention.query(text, 6, composing = 1 until 6))
            assertNull(Mention.query(text, 6))
            assertNull(Mention.query(text, 6, composing = 4 until 6))
            assertEquals(TextEdit(0, 6, "@Maruko ", 8, 8), query.insert(Mention.Person("Maruko", null), text))
        }
        assertNull(Mention.query("@马ru", 4, composing = 1 until 4))
    }

    @Test fun latestFloorAndPrefixFirst() {
        val replies = listOf(reply(2, "Dan"), reply(4, "Ann"), reply(1, "ann"), reply(5, "bob"), reply(3, "joanna"))
        val op = Mention.Person("Op", null)
        val people = Mention.people(op, replies, "me", emptyList(), emptyList())
        assertEquals(listOf("bob", "Ann", "joanna", "Dan", "Op"), people.map { it.name })
        assertEquals("4.png", people[1].avatar)
        assertEquals(people.dropLast(1), Mention.people(ann, replies, "me", emptyList(), emptyList()))
        assertEquals(people, Mention.matches("", people))
        assertEquals(listOf("Ann", "joanna", "Dan"), Mention.matches("AN", people).map { it.name })
        assertEquals(emptyList(), Mention.matches("ann.", people))
    }

    @Test fun excludeAuthorAndRepliesByName() {
        val replies = listOf("Me", "Sam", "Cat", "bob", "Dan").mapIndexed(::reply)
        val answering = listOf(reply(9, "BOB"), reply(10, "cat"))
        assertEquals(listOf("Dan"), Mention.people(ann, replies, "me", listOf("SAM", "ann"), answering).map { it.name })
        assertEquals(emptyList(), Mention.people(ann, emptyList(), "ANN", emptyList(), emptyList()))
        assertEquals(emptyList(), Mention.people(ann, emptyList(), "me", emptyList(), listOf(reply(1, "ann"))))
    }

    @Test fun replaceOnlyThroughTheCursor() {
        fun picked(marked: String): String {
            val cursor = marked.indexOf('|')
            val text = marked.replace("|", "")
            val edit = Mention.query(text, cursor)!!.insert(ann, text)
            assertEquals(edit.selectionStart, edit.selectionEnd)
            return StringBuilder(text).replace(edit.start, edit.end, edit.text).insert(edit.selectionStart, '|').toString()
        }
        assertEquals("@Ann |", picked("@|"))
        assertEquals("好😀@Ann |", picked("好😀@an|"))
        assertEquals("@bob @Ann |", picked("@bob @a|"))
        assertEquals("@Ann |thanks", picked("@|thanks"))
        assertEquals("a @Ann |b", picked("a @a| b"))
        assertEquals("@Ann |\nx", picked("@an|\nx"))
    }
}
