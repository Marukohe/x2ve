import XCTest
@testable import X2VEKit

final class X2VEKitTests: XCTestCase {
    /// Samples shared by all three platforms, in spec/fixtures at the repository root.
    private let fixtures = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "spec/fixtures")

    private func html(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appending(path: "\(name).html"), encoding: .utf8)
    }

    /// Rewrites the expected files when UPDATE_FIXTURES=1; review them by hand afterwards.
    private func check(_ value: some Encodable, _ name: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        let url = fixtures.appending(path: "\(name).expected.json")
        if ProcessInfo.processInfo.environment["UPDATE_FIXTURES"] == "1" { try data.write(to: url) }
        let actual = try JSONSerialization.jsonObject(with: data) as! NSDictionary
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! NSDictionary
        XCTAssertEqual(actual, expected, name)
    }

    func testFixtures() throws {
        try check(PageParser.topics(html("home-tab")), "home-tab")
        try check(PageParser.topics(html("node")), "node")
        try check(PageParser.topic(html("topic-supplement"), id: 5000013), "topic-supplement")
        try check(PageParser.topic(html("topic-code"), id: 5009001), "topic-code")
        try check(PageParser.topic(html("topic-paged"), id: 5009002), "topic-paged")
    }

    func testPages() throws {
        let node = try PageParser.topics(html("node"))
        XCTAssertEqual(node.pageCount, 3756)
        XCTAssertEqual(node.topics.first?.id, 5000049)
        let paged = try PageParser.topic(html("topic-paged"), id: 5009002)
        XCTAssertEqual(paged.replyCount, 195)
        XCTAssertEqual(paged.replies.count, 100)
        XCTAssertEqual(paged.pageCount, 2)
        XCTAssertThrowsError(try PageParser.topics("<html><body>oops</body></html>"))
    }

    private func reply(_ floor: Int, _ author: String, _ text: String) -> Reply {
        Reply(id: floor * 10, floor: floor, author: author, avatar: nil, isOP: false, date: nil, thanks: 0,
              content: [.paragraph([Span(text: text)])])
    }

    func testConversation() {
        let replies = [
            reply(1, "ann", "First"), reply(2, "bob", "@ann hello"), reply(3, "ann", "@bob hello to you"),
            reply(4, "cat", "@ann #1 explicit floor"), reply(5, "dan", "@ann #2 wrong floor"),
            reply(6, "eve", "@nobody not found"), reply(7, "Ann", "@ann myself")
        ]
        let talk = Conversation(replies)
        XCTAssertEqual(replies.map { talk.parent(of: $0)?.floor }, [nil, 1, 2, 1, 3, nil, 3])
        XCTAssertEqual(talk.thread(of: replies[1]).map(\.floor), [1, 2, 3])
    }

    func testThreadRows() {
        let first = [
            reply(1, "ann", "First"), reply(2, "bob", "Second"), reply(3, "cat", "@ann to floor 1"),
            reply(4, "dan", "@bob to floor 2"), reply(5, "ann", "@cat to floor 3"), reply(6, "eve", "@ann #1 also to floor 1")
        ]
        let second = [reply(7, "bob", "@ann parent on the previous page"), reply(8, "eve", "@bob to floor 7")]
        let talk = Conversation(first + second)
        let rows = talk.rows(first)
        XCTAssertEqual(rows.map(\.reply.floor), [1, 3, 5, 6, 2, 4])
        XCTAssertEqual(rows.map { $0.root?.floor }, [nil, 1, 1, 1, nil, 2])
        XCTAssertEqual(rows.map { $0.parent?.floor }, [nil, 1, 3, 1, nil, 2])
        XCTAssertEqual(rows.map(\.continues), [true, true, true, false, true, false])
        let next = talk.rows(second)
        XCTAssertEqual(next.map(\.reply.floor), [7, 8])
        XCTAssertEqual(next.map { $0.root?.floor }, [nil, 7])
        XCTAssertEqual(next.first?.parent?.floor, 5)
    }
}
