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
    public var thanks: Int
    public let content: [Block]
    /// The reply this one answers, when the site says so.
    public var parentID: Int?
    /// true once the signed-in user has thanked it, otherwise nil.
    public var thanked: Bool?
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
    public var access: TopicAccess?
}

public enum HomeTab: String, CaseIterable, Codable, Sendable, Identifiable {
    case hot, all, tech, creative, play, apple, jobs, deals, city, qna, r2
    public var id: String { rawValue }
}

public enum Feed: Hashable, Codable, Sendable {
    case tab(HomeTab)
    case node(NodeRef)
    /// The signed-in user's favorite topics.
    case favorites
    /// Topics started by this user.
    case member(String)

    func path(page: Int) -> String {
        switch self {
        case .tab(let tab): "/?tab=\(tab.rawValue)"
        case .node(let node): "/go/\(node.name)?p=\(page)"
        case .favorites: "/my/topics?p=\(page)"
        case .member(let name): "/member/\(name)/topics?p=\(page)"
        }
    }
}

public enum V2EXError: Error, Equatable {
    /// Cloudflare wants a person to confirm in a browser before this request.
    case challenged
    case offline, loginRequired, notFound, rateLimited, server(Int), unreadable
    /// The user does not show their topics to others.
    case hidden
    /// The site refused, with its own message.
    case rejected(String)
    /// The connection broke after sending, so the action may or may not have gone through.
    case uncertain
}
