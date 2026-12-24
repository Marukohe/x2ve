import CryptoKit
import Foundation

public struct V2EXClient: Sendable {
    public static let shared = V2EXClient()
    private static let origin = "https://www.v2ex.com"

    private let session: URLSession
    private let folder: URL

    public init() {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["Accept-Language": "zh-CN,zh;q=0.9"]
        session = URLSession(configuration: config)
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "pages")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: Reading

    public func topics(_ feed: Feed, page: Int = 1) async throws -> TopicPage {
        let path = feed.path(page: page)
        let data = try await load(path)
        let result = try PageParser.topics(String(decoding: data, as: UTF8.self))
        store(data, for: path)
        return result
    }

    public func cachedTopics(_ feed: Feed) async -> TopicPage? {
        cached(feed.path(page: 1)).flatMap { try? PageParser.topics(String(decoding: $0, as: UTF8.self)) }
    }

    public func topic(_ id: Int, page: Int = 1) async throws -> TopicDetail {
        let path = "/t/\(id)?p=\(page)"
        let data = try await load(path)
        let result = try PageParser.topic(String(decoding: data, as: UTF8.self), id: id)
        store(data, for: path)
        return result
    }

    public func cachedTopic(_ id: Int) async -> TopicDetail? {
        cached("/t/\(id)?p=1").flatMap { try? PageParser.topic(String(decoding: $0, as: UTF8.self), id: id) }
    }

    /// Nodes rarely change, so refresh them once a week.
    public func nodes() async throws -> [NodeInfo] {
        let path = "/api/nodes/list.json?fields=name,title,topics,aliases&sort_by=topics&reverse=1"
        if let data = cached(path, maxAge: 7 * 86400), let nodes = try? JSONDecoder().decode([NodeInfo].self, from: data) {
            return nodes
        }
        let data = try await load(path)
        guard let nodes = try? JSONDecoder().decode([NodeInfo].self, from: data) else { throw V2EXError.unreadable }
        store(data, for: path)
        return nodes
    }

    private func load(_ path: String) async throws -> Data {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(from: URL(string: Self.origin + path)!)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is URLError {
            throw V2EXError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200: break
        case 404: throw V2EXError.notFound
        case 403, 429: throw V2EXError.rateLimited
        default: throw V2EXError.server(status)
        }
        let landed = response.url?.path() ?? ""
        if landed.hasPrefix("/signin") { throw V2EXError.loginRequired }
        if landed.isEmpty || landed == "/", !path.hasPrefix("/?") { throw V2EXError.notFound }
        return data
    }

    // MARK: Disk cache

    private func file(for path: String) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: digest)
    }

    private func store(_ data: Data, for path: String) {
        try? data.write(to: file(for: path), options: .atomic)
    }

    private func cached(_ path: String, maxAge: TimeInterval = .infinity) -> Data? {
        let url = file(for: path)
        guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              Date().timeIntervalSince(modified) < maxAge else { return nil }
        return try? Data(contentsOf: url)
    }

    public func clearCache() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
}
