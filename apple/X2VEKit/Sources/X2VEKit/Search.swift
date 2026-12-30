import Foundation
import Observation

/// A topic found by its text. sov2ex.com, an independent index of V2EX, finds them; V2EX has no search of its own.
public struct SearchHit: Equatable, Sendable, Identifiable {
    public struct Piece: Equatable, Sendable {
        public let text: String
        public let isMatch: Bool
    }
    public let id: Int
    public let title: [Piece]
    /// Where the words were found: in the topic, or else in a reply.
    public let excerpt: [Piece]
    public let isReply: Bool
    public let author: String
    public let replies: Int
    /// When the topic was posted.
    public let date: Date?
}

public struct SearchPage: Equatable, Sendable {
    public let hits: [SearchHit]
    /// Where the next page starts; nil at the end.
    public let next: Int?
}

public enum SearchOrder: String, CaseIterable, Sendable { case relevance = "sumup", newest = "created" }

public enum TopicSearch {
    static let pageSize = 20
    /// The service refuses to go further.
    static let limit = 1000

    private struct Answer: Decodable {
        struct Hit: Decodable {
            struct Source: Decodable { let id: Int, title: String, content: String?, member: String?, replies: Int?, created: String? }
            let _source: Source
            let highlight: [String: [String]]?
        }
        let total: Int, hits: [Hit]
    }

    /// Without cookies: the service has no business with the V2EX session.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    static func address(_ query: String, order: SearchOrder, from: Int) -> URL {
        var host = "https://www.sov2ex.com"
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["X2VE_HOST"] { host = test }
        #endif
        var parts = URLComponents(string: host + "/api/search")!
        parts.queryItems = [("q", query), ("sort", order.rawValue), ("order", "0"), ("operator", "and"), ("from", "\(from)"), ("size", "\(pageSize)")]
            .map { URLQueryItem(name: $0.0, value: $0.1) }
        // A plus sign would arrive as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }

    public static func find(_ query: String, order: SearchOrder, from: Int = 0) async throws -> SearchPage {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(from: address(query, order: order, from: from)) }
        catch let error as URLError { if error.code == .cancelled { throw CancellationError() }; throw V2EXError.offline }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return try parse(data, from: from)
        case 403, 429: throw V2EXError.rateLimited
        case let status: throw V2EXError.server(status)
        }
    }

    static func parse(_ data: Data, from: Int) throws -> SearchPage {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw V2EXError.unreadable }
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.timeZone = .gmt
        dates.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let hits = answer.hits.map { hit in
            let source = hit._source, found = hit.highlight ?? [:]
            let body = found["content"]?.first ?? found["postscript_list.content"]?.first
            let reply = body == nil ? found["reply_list.content"]?.first : nil
            return SearchHit(id: source.id, title: title(source.title, found["title"]?.first),
                             excerpt: pieces(body ?? reply ?? String((source.content ?? "").prefix(200))), isReply: reply != nil,
                             author: source.member ?? "", replies: source.replies ?? 0, date: source.created.flatMap { dates.date(from: String($0.prefix(19))) })
        }
        let next = from + pageSize
        return SearchPage(hits: hits, next: hits.isEmpty || next >= min(answer.total, limit) ? nil : next)
    }

    /// The whole title with its matches, also if only a part of it came back marked.
    private static func title(_ whole: String, _ marked: String?) -> [SearchHit.Piece] {
        let whole = whole.split(whereSeparator: \.isWhitespace).joined(separator: " "), plain = [SearchHit.Piece(text: whole, isMatch: false)]
        guard let marked else { return plain }
        let part = pieces(marked)
        guard let place = whole.range(of: part.map(\.text).joined()) else { return plain }
        let before = SearchHit.Piece(text: String(whole[..<place.lowerBound]), isMatch: false), after = SearchHit.Piece(text: String(whole[place.upperBound...]), isMatch: false)
        return ([before] + part + [after]).filter { !$0.text.isEmpty }
    }

    /// The matches are marked with <em>; everything else is the text as written.
    static func pieces(_ marked: String) -> [SearchHit.Piece] {
        let text = marked.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.components(separatedBy: "<em>").enumerated().flatMap { index, part -> [SearchHit.Piece] in
            guard index > 0, let end = part.range(of: "</em>") else { return [SearchHit.Piece(text: part, isMatch: false)] }
            return [SearchHit.Piece(text: String(part[..<end.lowerBound]), isMatch: true), SearchHit.Piece(text: String(part[end.upperBound...]), isMatch: false)]
        }
        .filter { !$0.text.isEmpty }
    }
}

/// What one search has found so far. Answers may arrive in any order; only the ones to the latest question count.
@MainActor @Observable
public final class SearchResults {
    /// Stands for the page after the ones on screen. New with every answer, even if it starts at the same place.
    public struct More: Hashable, Sendable { let from: Int, answer: Int }
    public typealias Find = @Sendable (_ query: String, _ order: SearchOrder, _ from: Int) async throws -> SearchPage

    public private(set) var hits: [SearchHit] = []
    public private(set) var loaded = false
    /// Why the search failed. Earlier results in the same order stay.
    public private(set) var error: V2EXError?
    public private(set) var more: More?
    /// Why the next page did not load.
    public private(set) var moreError: V2EXError?

    private let query: String
    private let find: Find
    private var order: SearchOrder?
    private var questions = 0
    private var answers = 0
    private var loading: More?

    public init(_ query: String, find: @escaping Find = { try await TopicSearch.find($0, order: $1, from: $2) }) {
        self.query = query
        self.find = find
    }

    /// Searches unless the results are there already, as when coming back from a topic.
    public func open(_ order: SearchOrder) async { if !loaded || self.order != order { await search(order) } }

    public func search(_ order: SearchOrder) async {
        questions += 1
        let question = questions
        error = nil
        if self.order != order {
            self.order = order
            hits = []
            more = nil
            moreError = nil
            loaded = false
        }
        do {
            let page = try await find(query, order, 0)
            guard question == questions else { return }
            hits = page.hits
            loaded = true
            turn(to: page)
        } catch is CancellationError {
        } catch { if question == questions { self.error = error as? V2EXError ?? .offline } }
    }

    public func loadMore() async {
        guard let more, let order, loading != more else { return }
        loading = more
        moreError = nil
        do {
            let page = try await find(query, order, more.from)
            guard self.more == more else { return }
            // New topics push others on to the next page meanwhile.
            let known = Set(hits.map(\.id))
            hits += page.hits.filter { !known.contains($0.id) }
            turn(to: page)
        } catch {
            guard self.more == more else { return }
            loading = nil
            if !(error is CancellationError) { moreError = error as? V2EXError ?? .offline }
        }
    }

    private func turn(to page: SearchPage) {
        answers += 1
        moreError = nil
        more = page.next.map { More(from: $0, answer: answers) }
    }
}
