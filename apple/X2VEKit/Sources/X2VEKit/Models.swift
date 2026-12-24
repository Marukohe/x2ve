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
    public var title: String {
        switch self {
        case .hot: "最热"
        case .all: "全部"
        case .tech: "技术"
        case .creative: "创意"
        case .play: "好玩"
        case .apple: "Apple"
        case .jobs: "酷工作"
        case .deals: "交易"
        case .city: "城市"
        case .qna: "问与答"
        case .r2: "R2"
        }
    }
}

public enum Feed: Hashable, Codable, Sendable {
    case tab(HomeTab)
    case node(NodeRef)

    public var title: String {
        switch self {
        case .tab(let tab): tab.title
        case .node(let node): node.title
        }
    }
    func path(page: Int) -> String {
        switch self {
        case .tab(let tab): "/?tab=\(tab.rawValue)"
        case .node(let node): "/go/\(node.name)?p=\(page)"
        }
    }
}

public enum V2EXError: LocalizedError, Equatable {
    case offline, loginRequired, notFound, rateLimited, server(Int), unreadable

    public var errorDescription: String? {
        switch self {
        case .offline: "连不上 V2EX，请检查网络"
        case .loginRequired: "这里需要登录后才能查看"
        case .notFound: "内容不存在，或者没有权限查看"
        case .rateLimited: "请求太频繁，过一会儿再试"
        case .server(let code): "V2EX 暂时出错了（\(code)）"
        case .unreadable: "页面结构变了，暂时无法读取"
        }
    }
}
