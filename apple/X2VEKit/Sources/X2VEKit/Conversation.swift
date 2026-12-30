import Foundation

/// How the reply list shows which reply answers which; the same choices as in the site's settings.
public enum ReplyStyle: String, CaseIterable, Sendable {
    /// By floor, with nothing added.
    case flat
    /// By floor, with one line of the parent.
    case strip
    /// By floor, with small links to the parent and the answers that show them in place.
    case chips
    /// All answers in one box below the first comment.
    case nested
    /// Answers indented below their parent.
    case tree
    /// By floor, with each conversation as a colored line beside the avatars.
    case lines
    /// By floor, with the parents quoted inside each other.
    case quotes

    /// Whether answers move up to the first comment of their thread.
    public var isThreaded: Bool { self == .nested || self == .tree }
}

/// One row in the reply list.
public struct ThreadRow: Identifiable, Equatable, Sendable {
    public let reply: Reply
    public let parent: Reply?
    /// The first comment of the thread; nil if this row is the first comment, and in styles without threads.
    public let root: Reply?
    /// Whether the next row is still in the same thread.
    public internal(set) var continues = false
    /// The first answer in its thread.
    public internal(set) var opens = false
    /// Levels of indentation, at most `ThreadRow.deepest`.
    public internal(set) var depth = 0
    /// Whether the row above it in the tree is really its parent, which fails below the deepest level.
    public internal(set) var isUnderParent = false
    /// Tree: the levels whose line goes on below this row. Its own level is among them if it has answers.
    public internal(set) var levels: [Int] = []
    /// Tree: how many rows folding this one hides.
    public internal(set) var descendants = 0
    public internal(set) var isFolded = false
    /// Chips: the replies on this page that answer this one.
    public internal(set) var answers: [Reply] = []
    /// Quotes: the parent, its parent and so on, at most `ThreadRow.quoted`.
    public internal(set) var ancestors: [Reply] = []
    /// Lines: everything beside this row, and the number of lanes on its page.
    public internal(set) var rails: [Rail] = []
    public internal(set) var lanes = 0
    /// Lines: the station above on the same line is not the parent, so the row has to name it.
    public internal(set) var jumps = false
    public var id: Int { reply.id }

    public static let deepest = 5
    public static let quoted = 3
}

/// A piece of a conversation's line as it passes one row. Lane 0 is next to the avatars.
public struct Rail: Equatable, Sendable {
    public let lane: Int
    public let color: Int
    /// The row's own conversation, joined to its avatar.
    public let isStation: Bool
    /// Whether the line is there above and below the avatar's middle.
    public let above: Bool, below: Bool
    /// The line gave up its lane to another one here, or got one again.
    public var pausesAbove = false, pausesBelow = false

    public static let lanes = 5, colors = 6
}

/// Reply relations; see spec/README.md for the rules.
public struct Conversation: Sendable {
    private var parents: [Int: Int] = [:]  // reply id → parent id
    private var byID: [Int: Reply] = [:]
    private var ordered: [Reply] = []

    public init(_ replies: [Reply] = []) {
        ordered = replies.sorted { $0.floor < $1.floor }
        var latestByAuthor: [String: Reply] = [:]
        var byFloor: [Int: Reply] = [:]
        for reply in ordered {
            if let id = reply.parentID, byID[id] != nil {
                parents[reply.id] = id
            } else if let mention = Self.answered(in: reply.content.plainText) {
                let name = mention.name.lowercased()
                if let floor = mention.floor, let target = byFloor[floor], target.author.lowercased() == name {
                    parents[reply.id] = target.id
                } else if let target = latestByAuthor[name] {
                    parents[reply.id] = target.id
                }
            }
            byID[reply.id] = reply
            byFloor[reply.floor] = reply
            latestByAuthor[reply.author.lowercased()] = reply
        }
    }

    public func parent(of reply: Reply) -> Reply? {
        parents[reply.id].flatMap { byID[$0] }
    }

    public func thread(of reply: Reply) -> [Reply] {
        var chain = [reply]
        while let above = parent(of: chain[0]) { chain.insert(above, at: 0) }
        return chain + ordered.filter { parents[$0.id] == reply.id }
    }

    /// Everyone who can be answered together, each with one reply: the latest that answers or names `me`, otherwise their latest.
    /// Those who turned to `me` come first, then all others, both by floor.
    public func people(besides me: String?) -> [Reply] {
        let me = me?.lowercased()
        var toMe: [String: Reply] = [:], latest: [String: Reply] = [:]
        for reply in ordered {
            let name = reply.author.lowercased()
            if name == me { continue }
            latest[name] = reply
            if let me, parent(of: reply)?.author.lowercased() == me || Self.mentions(me, in: reply.content.plainText) { toMe[name] = reply }
        }
        func byFloor(_ replies: some Sequence<Reply>) -> [Reply] { replies.sorted { $0.floor < $1.floor } }
        return byFloor(toMe.values) + byFloor(latest.filter { toMe[$0.key] == nil }.values)
    }

    /// Whether a text names this member anywhere. `name` is in lowercase.
    static func mentions(_ name: String, in text: String) -> Bool {
        guard text.utf8.contains(UInt8(ascii: "@")) else { return false }
        // A full stop after a name ends the sentence.
        return text.matches(of: #/@([A-Za-z0-9_\-.]+)/#).contains { $0.1.lowercased().trimmingCharacters(in: ["."]) == name }
    }

    /// Arranges a page of replies. In threads, the first comment is followed by its replies in tree preorder.
    /// Replies whose parent is on another page stay in place, so paging never inserts content where the user has already read.
    public func rows(_ page: [Reply], style: ReplyStyle = .tree) -> [ThreadRow] {
        let page = page.sorted { $0.floor < $1.floor }
        if style.isThreaded { return threads(page, isTree: style == .tree) }
        var rows = page.map { ThreadRow(reply: $0, parent: parent(of: $0), root: nil) }
        switch style {
        case .chips:
            let answers = Dictionary(grouping: page.filter { parents[$0.id] != nil }) { parents[$0.id]! }
            for index in rows.indices { rows[index].answers = answers[rows[index].id] ?? [] }
        case .quotes:
            for index in rows.indices {
                var chain: [Reply] = []
                while chain.count < ThreadRow.quoted, let next = parent(of: chain.last ?? rows[index].reply) { chain.append(next) }
                rows[index].ancestors = chain
            }
        case .lines: drawLines(&rows)
        default: break
        }
        return rows
    }

    private func threads(_ page: [Reply], isTree: Bool) -> [ThreadRow] {
        let present = Set(page.map(\.id))
        var children: [Int: [Reply]] = [:]
        var roots: [Reply] = []
        for reply in page {
            if let above = parents[reply.id], present.contains(above) { children[above, default: []].append(reply) }
            else { roots.append(reply) }
        }
        var rows: [ThreadRow] = []
        for root in roots {
            let start = rows.count
            var stack = [(root, 0)]
            while let (reply, depth) = stack.popLast() {
                let isRoot = depth == 0, limit = isTree ? ThreadRow.deepest : 1
                if !isRoot { rows[rows.count - 1].continues = true }
                var row = ThreadRow(reply: reply, parent: parent(of: reply), root: isRoot ? nil : root)
                row.depth = min(depth, limit)
                row.opens = !isRoot && rows[rows.count - 1].depth == 0
                row.isUnderParent = !isRoot && depth <= limit
                rows.append(row)
                stack += (children[reply.id] ?? []).reversed().map { ($0, depth + 1) }
            }
            // From the bottom up: a level's line reaches down to its last answer.
            var open: Set<Int> = [], below = [Int](repeating: 0, count: ThreadRow.deepest + 2)
            for index in rows[start...].indices.reversed() {
                let depth = rows[index].depth
                rows[index].levels = open.filter { $0 <= depth }.sorted()
                rows[index].descendants = below[depth + 1]
                below[depth] += below[depth + 1] + 1
                for deeper in (depth + 1)..<below.count { below[deeper] = 0 }
                open = open.filter { $0 < depth }
                if depth > 0 { open.insert(depth - 1) }
            }
        }
        return rows
    }

    /// The rows of a tree that are left when the ones below `folded` are put away.
    public static func visible(_ rows: [ThreadRow], folded: Set<Int>) -> [ThreadRow] {
        guard !folded.isEmpty else { return rows }
        var shown: [ThreadRow] = [], limit = Int.max
        for var row in rows where row.depth <= limit {
            limit = .max
            if folded.contains(row.id), row.descendants > 0 {
                limit = row.depth
                row.levels.removeAll { $0 == row.depth }
                row.isFolded = true
            }
            row.continues = false
            if row.depth > 0 { shown[shown.count - 1].continues = true }
            shown.append(row)
        }
        return shown
    }

    /// Like a metro map: a conversation takes the free lane nearest the avatars at its first reply and keeps it to its last.
    /// When all lanes are taken, the line whose next reply is farthest away pauses until that reply.
    private func drawLines(_ rows: inout [ThreadRow]) {
        final class Line {
            let stations: [Int]
            var next = 0, color = -1, segment: Int?
            init(_ stations: [Int]) { self.stations = stations }
        }
        struct Segment { let line: Line, lane: Int, resumes: Bool; var rows: [Int] = [], pauses = false }

        let place = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.id, $0) })
        let above = rows.map { row in row.parent.flatMap { place[$0.id] } }
        var root: [Int] = [], stations: [Int: [Int]] = [:]
        for (index, parent) in above.enumerated() {
            root.append(parent.map { root[$0] } ?? index)
            stations[root[index], default: []].append(index)
        }
        // A reply alone gets no line.
        let lines = stations.filter { $1.count > 1 }.mapValues(Line.init)
        var holders = [Line?](repeating: nil, count: Rail.lanes), segments: [Segment] = []
        var live: [Line] = [], lastUsed = [Int](repeating: 0, count: Rail.colors), clock = 0
        for index in rows.indices {
            guard let line = lines[root[index]] else { continue }
            if line.color < 0 {
                // The color unused for longest; one that is drawn right now only if there is no other.
                let drawn = Set(holders.compactMap { $0?.color }), taken = Set(live.map(\.color))
                line.color = (0..<Rail.colors).min { a, b in
                    (drawn.contains(a) ? 1 : 0, taken.contains(a) ? 1 : 0, lastUsed[a], a) < (drawn.contains(b) ? 1 : 0, taken.contains(b) ? 1 : 0, lastUsed[b], b)
                }!
                clock += 1
                lastUsed[line.color] = clock
                live.append(line)
            }
            if line.segment == nil {
                let lane: Int
                if let free = holders.firstIndex(where: { $0 == nil }) { lane = free } else {
                    lane = holders.indices.max { holders[$0]!.stations[holders[$0]!.next] < holders[$1]!.stations[holders[$1]!.next] }!
                    segments[holders[lane]!.segment!].pauses = true
                    holders[lane]!.segment = nil
                }
                holders[lane] = line
                line.segment = segments.count
                segments.append(Segment(line: line, lane: lane, resumes: line.next > 0))
            }
            segments[line.segment!].rows.append(index)
            rows[index].jumps = above[index] != nil && line.stations[line.next - 1] != above[index]
            line.next += 1
            if line.next == line.stations.count {
                holders[segments[line.segment!].lane] = nil
                line.segment = nil
                live.removeAll { $0 === line }
            }
        }
        let lanes = (segments.map(\.lane).max() ?? -1) + 1
        for index in rows.indices { rows[index].lanes = lanes }
        for segment in segments {
            let first = segment.rows.first!, last = segment.rows.last!, stops = Set(segment.rows)
            for index in first...last {
                rows[index].rails.append(Rail(lane: segment.lane, color: segment.line.color, isStation: stops.contains(index), above: index > first, below: index < last,
                                              pausesAbove: index == first && segment.resumes, pausesBelow: index == last && segment.pauses))
            }
        }
    }

    /// Whom a text answers. One that starts by naming several members answers none of them in particular, as on the site.
    static func answered(in text: String) -> (name: String, floor: Int?)? {
        guard let first = firstMention(in: text) else { return nil }
        var names: Set<String> = [], rest = text[...]
        while let match = rest.prefixMatch(of: #/[\s,，、]*@([A-Za-z0-9_\-.]+)(?:\s*#\d+)?/#) {
            names.insert(match.1.lowercased())
            rest = rest[match.range.upperBound...]
        }
        return names.count > 1 ? nil : first
    }

    static func firstMention(in text: String) -> (name: String, floor: Int?)? {
        guard text.utf8.contains(UInt8(ascii: "@")), let match = text.firstMatch(of: #/@([A-Za-z0-9_\-.]+)(?:\s*#(\d+))?/#) else { return nil }
        return (String(match.1), match.2.flatMap { Int($0) })
    }
}
