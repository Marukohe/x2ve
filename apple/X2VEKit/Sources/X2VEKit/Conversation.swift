import Foundation

/// One row in the reply list.
public struct ThreadRow: Identifiable, Equatable, Sendable {
    public let reply: Reply
    public let parent: Reply?
    /// The first comment of the thread; nil if this row is the first comment.
    public let root: Reply?
    /// Whether the next row is still in the same thread.
    public internal(set) var continues = false
    public var id: Int { reply.id }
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
            } else if let mention = Self.firstMention(in: reply.content.plainText) {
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

    /// Arranges a page of replies into threads: the first comment, followed by its replies in tree preorder.
    /// Replies whose parent is on another page stay in place, so paging never inserts content where the user has already read.
    public func rows(_ page: [Reply]) -> [ThreadRow] {
        let present = Set(page.map(\.id))
        var children: [Int: [Reply]] = [:]
        var roots: [Reply] = []
        for reply in page.sorted(by: { $0.floor < $1.floor }) {
            if let above = parents[reply.id], present.contains(above) { children[above, default: []].append(reply) }
            else { roots.append(reply) }
        }
        var rows: [ThreadRow] = []
        for root in roots {
            var stack = [root]
            while let reply = stack.popLast() {
                let isRoot = reply.id == root.id
                if !isRoot { rows[rows.count - 1].continues = true }
                rows.append(ThreadRow(reply: reply, parent: parent(of: reply), root: isRoot ? nil : root))
                stack += (children[reply.id] ?? []).reversed()
            }
        }
        return rows
    }

    static func firstMention(in text: String) -> (name: String, floor: Int?)? {
        guard text.utf8.contains(UInt8(ascii: "@")), let match = text.firstMatch(of: #/@([A-Za-z0-9_\-.]+)(?:\s*#(\d+))?/#) else { return nil }
        return (String(match.1), match.2.flatMap { Int($0) })
    }
}
