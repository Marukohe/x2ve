package com.marukohe.x2ve.core

/** A mention typed in the body is plain text, independent of the reply's recipients. */
object Mention {
    data class Person(val name: String, val avatar: String?) {
        val id = name.lowercase()
    }

    /** UTF-16 offsets, including the @ and excluding the character after the cursor. */
    data class Query(val start: Int, val end: Int, val name: String) {
        fun insert(person: Person, text: CharSequence): TextEdit {
            val replacement = "@${person.name} "
            val cursor = start + replacement.length
            val until = if (text.getOrNull(end) == ' ') end + 1 else end
            return TextEdit(start, until, replacement, cursor, cursor)
        }
    }

    private fun Char.isWord() = this in 'a'..'z' || this in 'A'..'Z' || this in '0'..'9' || this == '_'

    fun query(text: CharSequence, start: Int, end: Int = start, composing: IntRange? = null): Query? {
        // The IME may select part of a syllable. Use the entire composition, including text beyond its cursor.
        if (start != end && composing == null) return null
        val cursor = composing?.let { it.last + 1 } ?: start
        if (cursor !in 1..text.length) return null
        val name = StringBuilder()
        for (i in cursor - 1 downTo 0) {
            val c = text[i]
            when {
                c == '@' -> {
                    if (i > 0 && text[i - 1].isWord()) return null
                    return Query(i, cursor, name.reverse().toString())
                }
                c.isWord() || c == '-' || c == '.' -> name.append(c)
                composing != null && i in composing && c in " '’\u2006" -> continue
                else -> return null
            }
        }
        return null
    }

    /** The latest floor supplies the spelling and avatar. An author without replies comes last. */
    fun people(author: Person, replies: List<Reply>, me: String, blocked: List<String>, answering: List<Reply>): List<Person> {
        val seen = blocked.mapTo(mutableSetOf()) { it.lowercase() }
        seen += me.lowercase()
        answering.mapTo(seen) { it.author.lowercase() }
        return buildList {
            for (reply in replies.sortedByDescending { it.floor }) {
                if (reply.author.isNotBlank() && seen.add(reply.author.lowercase())) add(Person(reply.author, reply.avatar))
            }
            if (author.name.isNotBlank() && author.id !in seen) add(author)
        }
    }

    fun matches(name: String, people: List<Person>): List<Person> {
        if (name.isEmpty()) return people
        val part = name.lowercase()
        val (prefix, rest) = people.filter { part in it.id }.partition { it.id.startsWith(part) }
        return prefix + rest
    }
}
