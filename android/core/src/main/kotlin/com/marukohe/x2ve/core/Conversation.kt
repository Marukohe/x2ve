package com.marukohe.x2ve.core

/** How the reply list shows which reply answers which; the same choices as in the site's settings. */
enum class ReplyStyle {
    /** By floor, with nothing added. */
    Flat,
    /** By floor, with one line of the parent. */
    Strip,
    /** By floor, with small links to the parent and the answers that show them in place. */
    Chips,
    /** All answers in one box below the first comment. */
    Nested,
    /** Answers indented below their parent. */
    Tree,
    /** By floor, with each conversation as a colored line beside the avatars. */
    Lines,
    /** By floor, with the parents quoted inside each other. */
    Quotes;

    /** Whether answers move up to the first comment of their thread. */
    val isThreaded get() = this == Nested || this == Tree
}

/** One row in the reply list. */
data class ThreadRow(
    val reply: Reply, val parent: Reply?,
    /** The first comment of the thread; null if this row is the first comment, and in styles without threads. */
    val root: Reply?,
    /** Whether the next row is still in the same thread. */
    val continues: Boolean = false,
    /** The first answer in its thread. */
    val opens: Boolean = false,
    /** Levels of indentation, at most [DEEPEST]. */
    val depth: Int = 0,
    /** Whether the row above it in the tree is really its parent, which fails below the deepest level. */
    val isUnderParent: Boolean = false,
    /** Tree: the levels whose line goes on below this row. Its own level is among them if it has answers. */
    val levels: List<Int> = emptyList(),
    /** Tree: how many rows folding this one hides. */
    val descendants: Int = 0,
    val isFolded: Boolean = false,
    /** Chips: the replies on this page that answer this one. */
    val answers: List<Reply> = emptyList(),
    /** Quotes: the parent, its parent and so on, at most [QUOTED]. */
    val ancestors: List<Reply> = emptyList(),
    /** Lines: everything beside this row, and the number of lanes on its page. */
    val rails: List<Rail> = emptyList(),
    val lanes: Int = 0,
    /** Lines: the station above on the same line is not the parent, so the row has to name it. */
    val jumps: Boolean = false,
) {
    companion object {
        const val DEEPEST = 5
        const val QUOTED = 3
    }
}

/** A piece of a conversation's line as it passes one row. Lane 0 is next to the avatars. */
data class Rail(
    val lane: Int, val color: Int,
    /** The row's own conversation, joined to its avatar. */
    val isStation: Boolean,
    /** Whether the line is there above and below the avatar's middle. */
    val above: Boolean, val below: Boolean,
    /** The line gave up its lane to another one here, or got one again. */
    val pausesAbove: Boolean = false, val pausesBelow: Boolean = false,
) {
    companion object {
        const val LANES = 5
        const val COLORS = 6
    }
}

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
            else answered(reply.content.plainText())?.let { (name, floor) ->
                val target = floor?.let(byFloor::get)?.takeIf { it.author.lowercase() == name } ?: latestByAuthor[name]
                if (target != null) parents[reply.id] = target.id
            }
            byID[reply.id] = reply
            byFloor[reply.floor] = reply
            latestByAuthor[reply.author.lowercase()] = reply
        }
    }

    fun parent(reply: Reply): Reply? = parents[reply.id]?.let(byID::get)

    /** One row per visible author. Prefer their latest answer to me, including a mention in a group reply. */
    fun recipients(me: String): List<Reply> {
        val answers = mutableMapOf<String, Reply>()
        val others = mutableMapOf<String, Reply>()
        for (reply in ordered) {
            val author = reply.author.lowercase()
            if (author.isBlank() || author.equals(me, ignoreCase = true)) continue
            val toMe = parent(reply)?.author.equals(me, ignoreCase = true) ||
                mention.findAll(reply.content.plainText()).any { it.groupValues[1].trimEnd('.').equals(me, ignoreCase = true) }
            if (toMe) answers[author] = reply else others[author] = reply
        }
        return answers.values.sortedBy { it.floor } + (others - answers.keys).values.sortedBy { it.floor }
    }

    /** The chain of parents back to the origin, plus direct replies. */
    fun thread(reply: Reply): List<Reply> =
        generateSequence(reply, ::parent).toList().reversed() + ordered.filter { parents[it.id] == reply.id }

    /**
     * Arranges a page of replies. In threads, the first comment is followed by its replies in tree preorder.
     * Replies whose parent is on another page stay in place, so paging never inserts content where the user has already read.
     */
    fun rows(page: List<Reply>, style: ReplyStyle = ReplyStyle.Tree): List<ThreadRow> {
        val sorted = page.sortedBy { it.floor }
        if (style.isThreaded) return threads(sorted, style == ReplyStyle.Tree)
        val rows = sorted.map { ThreadRow(it, parent(it), null) }
        return when (style) {
            ReplyStyle.Chips -> {
                val answers = sorted.groupBy { parents[it.id] }
                rows.map { it.copy(answers = answers[it.reply.id].orEmpty()) }
            }
            ReplyStyle.Quotes -> rows.map { it.copy(ancestors = generateSequence(it.parent, ::parent).take(ThreadRow.QUOTED).toList()) }
            ReplyStyle.Lines -> drawLines(rows)
            else -> rows
        }
    }

    private fun threads(page: List<Reply>, isTree: Boolean): List<ThreadRow> {
        val present = page.mapTo(mutableSetOf()) { it.id }
        val children = mutableMapOf<Int, MutableList<Reply>>()
        val roots = mutableListOf<Reply>()
        for (reply in page) {
            val above = parents[reply.id]
            if (above != null && above in present) children.getOrPut(above) { mutableListOf() } += reply else roots += reply
        }
        val limit = if (isTree) ThreadRow.DEEPEST else 1
        val rows = mutableListOf<ThreadRow>()
        for (root in roots) {
            val start = rows.size
            val stack = mutableListOf(root to 0)
            while (stack.isNotEmpty()) {
                val (reply, depth) = stack.removeAt(stack.lastIndex)
                val isRoot = depth == 0
                if (!isRoot) rows[rows.lastIndex] = rows.last().copy(continues = true)
                rows += ThreadRow(reply, parent(reply), if (isRoot) null else root, depth = minOf(depth, limit),
                    opens = !isRoot && rows.last().depth == 0, isUnderParent = !isRoot && depth <= limit)
                stack += children[reply.id].orEmpty().reversed().map { it to depth + 1 }
            }
            // From the bottom up: a level's line reaches down to its last answer.
            var open = emptySet<Int>()
            val below = IntArray(ThreadRow.DEEPEST + 2)
            for (index in rows.lastIndex downTo start) {
                val depth = rows[index].depth
                rows[index] = rows[index].copy(levels = open.filter { it <= depth }.sorted(), descendants = below[depth + 1])
                below[depth] += below[depth + 1] + 1
                below.fill(0, depth + 1)
                open = open.filterTo(mutableSetOf()) { it < depth }.apply { if (depth > 0) add(depth - 1) }
            }
        }
        return rows
    }

    /**
     * Like a metro map: a conversation takes the free lane nearest the avatars at its first reply and keeps it to its last.
     * When all lanes are taken, the line whose next reply is farthest away pauses until that reply.
     */
    private fun drawLines(rows: List<ThreadRow>): List<ThreadRow> {
        class Segment(val color: Int, val lane: Int, val resumes: Boolean) { val rows = mutableListOf<Int>(); var pauses = false }
        class Line(val stations: List<Int>) { var next = 0; var color = -1; var segment: Segment? = null; val nextStation get() = stations[next] }

        val place = rows.withIndex().associate { (index, row) -> row.reply.id to index }
        val above = rows.map { row -> row.parent?.let { place[it.id] } }
        val root = IntArray(rows.size)
        for (index in rows.indices) root[index] = above[index]?.let { root[it] } ?: index
        // A reply alone gets no line.
        val lines = rows.indices.groupBy { root[it] }.filterValues { it.size > 1 }.mapValues { Line(it.value) }
        val holders = arrayOfNulls<Line>(Rail.LANES)
        val segments = mutableListOf<Segment>()
        val live = mutableListOf<Line>()
        val lastUsed = IntArray(Rail.COLORS)
        var clock = 0
        val jumps = BooleanArray(rows.size)
        for (index in rows.indices) {
            val line = lines[root[index]] ?: continue
            if (line.color < 0) {
                // The color unused for longest; one that is drawn right now only if there is no other.
                val drawn = holders.mapNotNull { it?.color }
                val taken = live.map { it.color }
                line.color = (0 until Rail.COLORS).minWith(compareBy({ it in drawn }, { it in taken }, { lastUsed[it] }, { it }))
                lastUsed[line.color] = ++clock
                live += line
            }
            val segment = line.segment ?: run {
                var lane = holders.indexOf(null)
                if (lane < 0) {
                    lane = holders.indices.maxBy { holders[it]!!.nextStation }
                    holders[lane]!!.segment!!.pauses = true
                    holders[lane]!!.segment = null
                }
                holders[lane] = line
                Segment(line.color, lane, line.next > 0).also { line.segment = it; segments += it }
            }
            segment.rows += index
            jumps[index] = above[index] != null && line.stations[line.next - 1] != above[index]
            line.next++
            if (line.next == line.stations.size) {
                holders[segment.lane] = null
                line.segment = null
                live -= line
            }
        }
        val rails = List(rows.size) { mutableListOf<Rail>() }
        for (segment in segments) {
            val first = segment.rows.first()
            val last = segment.rows.last()
            for (index in first..last) rails[index] += Rail(segment.lane, segment.color, index in segment.rows, above = index > first, below = index < last,
                pausesAbove = index == first && segment.resumes, pausesBelow = index == last && segment.pauses)
        }
        val lanes = (segments.maxOfOrNull { it.lane } ?: -1) + 1
        return rows.mapIndexed { index, row -> row.copy(rails = rails[index], lanes = lanes, jumps = jumps[index]) }
    }

    companion object {
        /** The rows of a tree that are left when the ones below [folded] are put away. */
        fun visible(rows: List<ThreadRow>, folded: Set<Int>): List<ThreadRow> {
            if (folded.isEmpty()) return rows
            val shown = mutableListOf<ThreadRow>()
            var limit = Int.MAX_VALUE
            for (row in rows) {
                if (row.depth > limit) continue
                val isFolded = row.reply.id in folded && row.descendants > 0
                limit = if (isFolded) row.depth else Int.MAX_VALUE
                if (row.depth > 0) shown[shown.lastIndex] = shown.last().copy(continues = true)
                shown += row.copy(continues = false, isFolded = isFolded, levels = if (isFolded) row.levels - row.depth else row.levels)
            }
            return shown
        }

        private const val NAME = "@([A-Za-z0-9_\\-.]+)"
        private val mention = Regex("$NAME(?:\\s*#(\\d+))?")
        private val opening = Regex("^(?:[\\s,，、]*$NAME(?:\\s*#\\d+)?)+")

        /** Whom a text answers. One that starts by naming several members answers none of them in particular, as on the site. */
        private fun answered(text: String): Pair<String, Int?>? {
            val first = mention.find(text) ?: return null
            val names = opening.find(text)?.let { start -> mention.findAll(start.value).mapTo(mutableSetOf()) { it.groupValues[1].lowercase() } }
            return if (names != null && names.size > 1) null else first.groupValues[1].lowercase() to first.groupValues[2].toIntOrNull()
        }
    }
}
