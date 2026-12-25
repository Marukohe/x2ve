package com.marukohe.x2ve.core

/** One row in the reply list. */
data class ThreadRow(
    val reply: Reply, val parent: Reply?,
    /** The first comment of the thread; null if this row is the first comment. */
    val root: Reply?,
    /** Whether the next row is still in the same thread. */
    val continues: Boolean = false,
)

/** Reply relations; see spec/README.md for the rules. */
class Conversation(replies: List<Reply> = emptyList()) {
    private val ordered = replies.sortedBy { it.floor }
    private val parents = mutableMapOf<Int, Int>()  // reply id to parent id
    private val byID = mutableMapOf<Int, Reply>()

    init {
        val latestByAuthor = mutableMapOf<String, Reply>()
        val byFloor = mutableMapOf<Int, Reply>()
        for (reply in ordered) {
            val known = reply.parentID?.takeIf { it in byID }
            if (known != null) parents[reply.id] = known
            else firstMention(reply.content.plainText())?.let { (name, floor) ->
                val target = floor?.let(byFloor::get)?.takeIf { it.author.lowercase() == name } ?: latestByAuthor[name]
                if (target != null) parents[reply.id] = target.id
            }
            byID[reply.id] = reply
            byFloor[reply.floor] = reply
            latestByAuthor[reply.author.lowercase()] = reply
        }
    }

    fun parent(reply: Reply): Reply? = parents[reply.id]?.let(byID::get)

    /** The chain of parents back to the origin, plus direct replies. */
    fun thread(reply: Reply): List<Reply> =
        generateSequence(reply, ::parent).toList().reversed() + ordered.filter { parents[it.id] == reply.id }

    /**
     * Arranges a page of replies into threads: the first comment, followed by its replies in tree preorder.
     * Replies whose parent is on another page stay in place, so paging never inserts content where the user has already read.
     */
    fun rows(page: List<Reply>): List<ThreadRow> {
        val present = page.mapTo(mutableSetOf()) { it.id }
        val children = mutableMapOf<Int, MutableList<Reply>>()
        val roots = mutableListOf<Reply>()
        for (reply in page.sortedBy { it.floor }) {
            val above = parents[reply.id]
            if (above != null && above in present) children.getOrPut(above) { mutableListOf() } += reply else roots += reply
        }
        val rows = mutableListOf<ThreadRow>()
        for (root in roots) {
            val stack = mutableListOf(root)
            while (stack.isNotEmpty()) {
                val reply = stack.removeAt(stack.lastIndex)
                val isRoot = reply.id == root.id
                if (!isRoot) rows[rows.lastIndex] = rows.last().copy(continues = true)
                rows += ThreadRow(reply, parent(reply), if (isRoot) null else root)
                stack += children[reply.id].orEmpty().reversed()
            }
        }
        return rows
    }

    private companion object {
        val mention = Regex("@([A-Za-z0-9_\\-.]+)(?:\\s*#(\\d+))?")
        fun firstMention(text: String): Pair<String, Int?>? =
            mention.find(text)?.let { it.groupValues[1].lowercase() to it.groupValues[2].toIntOrNull() }
    }
}
