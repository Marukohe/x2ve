import Foundation

public struct NodeRef: Codable, Hashable, Sendable, Identifiable {
    public let name: String
    public let title: String
    public var id: String { name }
    public init(name: String, title: String) { self.name = name; self.title = title }
}

public struct NodeInfo: Codable, Hashable, Sendable, Identifiable {
    public let name: String
    public let title: String
    public let topics: Int
    public let aliases: [String]?
    public var id: String { name }
    public var ref: NodeRef { NodeRef(name: name, title: title) }
}

public struct TopicSummary: Codable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let title: String
    public let author: String
    public let avatar: URL?
    /// Missing in the topic list on node pages.
    public let node: NodeRef?
    public let replies: Int
    public let lastActive: Date?
}

public struct TopicPage: Codable, Equatable, Sendable {
    public let topics: [TopicSummary]
    public let pageCount: Int
}

public struct Supplement: Encodable, Equatable, Sendable {
    public let date: Date?
    public let content: [Block]
}

public struct Reply: Encodable, Equatable, Sendable, Identifiable {
    public let id: Int
    public let floor: Int
    public let author: String
    public let avatar: URL?
    public let isOP: Bool
    public let date: Date?
    public let thanks: Int
    public let content: [Block]
}

public struct TopicDetail: Encodable, Equatable, Sendable {
    public let id: Int
    public let title: String
    public let node: NodeRef?
    public let author: String
    public let avatar: URL?
    public let date: Date?
    public let content: [Block]
    public let supplements: [Supplement]
    public let replyCount: Int
    public let replies: [Reply]
    public let pageCount: Int
}

public enum HomeTab: String, CaseIterable, Codable, Sendable, Identifiable {
    case hot, all, tech, creative, play, apple, jobs, deals, city, qna, r2
    public var id: String { rawValue }
}

public enum Feed: Hashable, Codable, Sendable {
    case tab(HomeTab)
    case node(NodeRef)

    func path(page: Int) -> String {
        switch self {
        case .tab(let tab): "/?tab=\(tab.rawValue)"
        case .node(let node): "/go/\(node.name)?p=\(page)"
        }
    }
}

public enum V2EXError: Error, Equatable {
    case offline, loginRequired, notFound, rateLimited, server(Int), unreadable
}
