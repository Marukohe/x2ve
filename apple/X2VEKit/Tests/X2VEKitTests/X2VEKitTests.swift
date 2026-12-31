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
        try check(PageParser.member(html("member")), "member")
        try check(PageParser.memberReplies(html("member-replies")), "member-replies")
    }

    func testMember() throws {
        XCTAssertThrowsError(try PageParser.topics(html("member-hidden"))) { XCTAssertEqual($0 as? V2EXError, .hidden) }
        XCTAssertEqual(PageParser.age("1 小时 4 分钟前"), 3840)
        XCTAssertEqual(PageParser.age("2 days ago"), 172800)
        XCTAssertNil(PageParser.age("2025-10-01"))
        // A page in English with everything filled in.
        let page = """
        <div id="Main"><div class="box"><div class="cell"><table><tr><td><img class="avatar" src="//cdn.v2ex.com/a_xlarge.png"></td>
        <td><div class="fr"></div><h1>me</h1><span class="bigger">Hello</span><span>🏢&nbsp; <strong>V2EX</strong> / Builder</span>
        <span class="gray">V2EX member #1, joined on 2010-04-25 21:45:46 +08:00<div class="badge pro">PRO</div></span></td></tr></table></div>
        <div class="widgets"><a class="social_label" href="javascript:x()">bad</a></div>
        <div class="cell tight"><table></table></div><div class="cell">About <b>me</b></div></div></div>
        """
        let member = try PageParser.member(page)
        XCTAssertEqual(member.number, 1)
        XCTAssertEqual(member.joined, Date(timeIntervalSince1970: 1272203146))
        XCTAssertEqual(member.tagline, "Hello")
        XCTAssertEqual(member.work, "V2EX / Builder")
        XCTAssertTrue(member.isPro)
        XCTAssertEqual(member.links, [])
        XCTAssertEqual(member.bio.plainText, "About me")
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

    func testSeveralMentions() {
        let replies = [
            reply(1, "ann", "First"), reply(2, "bob", "Second"), reply(3, "op", "@ann\n@bob both of you"), reply(4, "op", "@ann #1 @bob #2 again"),
            reply(5, "op", "@ann @Ann twice the same"), reply(6, "op", "@ann yes\n@bob no"), reply(7, "op", "I agree with @bob and @ann")
        ]
        let talk = Conversation(replies)
        XCTAssertEqual(replies.map { talk.parent(of: $0)?.floor }, [nil, nil, nil, nil, 1, 1, 2])
    }

    func testTree() {
        let page = [
            reply(1, "a", "x"), reply(2, "b", "@a #1"), reply(3, "c", "@b #2"), reply(4, "d", "@a #1"), reply(5, "e", "@c #3"),
            reply(6, "f", "@e #5"), reply(7, "g", "@f #6"), reply(8, "h", "@g #7"), reply(9, "i", "x")
        ]
        let rows = Conversation(page).rows(page, style: .tree)
        XCTAssertEqual(rows.map(\.reply.floor), [1, 2, 3, 5, 6, 7, 8, 4, 9])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 2, 3, 4, 5, 5, 1, 0])
        XCTAssertEqual(rows.map(\.isUnderParent), [false, true, true, true, true, true, false, true, false])
        XCTAssertEqual(rows.map(\.levels), [[0], [0, 1], [0, 2], [0, 3], [0, 4], [0, 4], [0], [], []])
        XCTAssertEqual(rows.map(\.descendants), [7, 5, 4, 3, 2, 0, 0, 0, 0])
        let folded = Conversation.visible(rows, folded: [30])
        XCTAssertEqual(folded.map(\.reply.floor), [1, 2, 3, 4, 9])
        XCTAssertEqual(folded.map(\.levels), [[0], [0, 1], [0], [], []])
        XCTAssertEqual(folded.map(\.continues), [true, true, true, false, false])
        XCTAssertEqual(folded.map(\.isFolded), [false, false, true, false, false])
        XCTAssertEqual(Conversation.visible(rows, folded: [10, 30]).map(\.reply.floor), [1, 9])
        let nested = Conversation(page).rows(page, style: .nested)
        XCTAssertEqual(nested.filter(\.opens).map(\.reply.floor), [2])
        XCTAssertEqual(nested.map(\.depth), [0, 1, 1, 1, 1, 1, 1, 1, 0])
        XCTAssertEqual(nested.map(\.isUnderParent), [false, true, false, false, false, false, false, true, false])
    }

    func testFlatStyles() {
        let page = [reply(1, "a", "x"), reply(2, "b", "x"), reply(3, "c", "@a"), reply(4, "d", "@b"), reply(5, "e", "@c"), reply(6, "f", "@a"), reply(7, "g", "x")]
        let talk = Conversation(page)
        for style in ReplyStyle.allCases where !style.isThreaded {
            XCTAssertEqual(talk.rows(page, style: style).map(\.reply.floor), Array(1...7))
        }
        XCTAssertEqual(talk.rows(page, style: .chips).map { $0.answers.map(\.floor) }, [[3, 6], [4], [5], [], [], [], []])
        XCTAssertEqual(talk.rows(page, style: .quotes)[4].ancestors.map(\.floor), [3, 1])
        let rows = talk.rows(page, style: .lines)
        XCTAssertEqual(rows.map(\.lanes), Array(repeating: 2, count: 7))
        XCTAssertEqual(rows.map { $0.rails.map(\.lane) }, [[0], [0, 1], [0, 1], [0, 1], [0], [0], []])
        XCTAssertEqual(rows.map { $0.rails.first { $0.isStation }?.color }, [0, 1, 0, 1, 0, 0, nil])
        XCTAssertEqual(rows.map(\.jumps), [false, false, false, false, false, true, false])
        XCTAssertEqual(rows[0].rails, [Rail(lane: 0, color: 0, isStation: true, above: false, below: true)])
        XCTAssertEqual(rows[5].rails, [Rail(lane: 0, color: 0, isStation: true, above: true, below: false)])
    }

    /// Six conversations at once are one more than there are lanes.
    func testLinesRunOutOfLanes() {
        let page = (1...6).map { reply($0, "u\($0)", "x") } + (1...6).map { reply(6 + $0, "v\($0)", "@u\($0)") }
        let rows = Conversation(page).rows(page, style: .lines)
        XCTAssertEqual(rows[0].lanes, 5)
        // The fifth line is needed last, so it makes room for the sixth.
        XCTAssertTrue(rows[4].rails.contains { $0.isStation && $0.pausesBelow && !$0.below })
        XCTAssertTrue(rows[10].rails.contains { $0.isStation && $0.pausesAbove && !$0.above && $0.color == 4 })
        XCTAssertEqual(rows[5].rails.first { $0.isStation }?.lane, 4)
        XCTAssertTrue(rows.allSatisfy { row in Set(row.rails.map(\.lane)).count == row.rails.count })
    }

    /// Signed-in pages are hand-written after the site's scripts and other clients; there is no captured sample yet.
    func testSignedInTopic() throws {
        let page = """
        <div id="Top"><div class="tools"><a href="/member/me">me</a><a href="#" onclick="location.href='/signout?once=5'">Sign Out</a></div></div>
        <div id="Rightbar"><img class="avatar" src="//cdn.v2ex.com/me.png"><a href="/notifications" class="fade"><strong>3</strong> unread</a></div>
        <div id="Main"><div class="box"><div class="header"><h1>Title</h1></div></div>
        <div class="topic_buttons"><a href="/unfavorite/topic/7?once=5" class="tb">x</a>
        <a onclick="if (confirm('?')) { location.href = '/report/topic/7?once=5'; }">Report</a><span class="topic_thanked">ok</span></div>
        <div class="problem"><ul><li>Slow down</li></ul></div>
        <div id="r_11" class="cell"><strong><a href="/member/ann">ann</a></strong><span class="no">1</span><div class="reply_content">first</div>
          <div class="reply-group"><div id="r_12" class="cell" data-parent-id="11"><strong><a href="/member/bob">bob</a></strong><span class="no">2</span>
          <div class="thank_area thanked"></div><div class="reply_content">no mention</div></div></div></div>
        <div id="r_13" class="cell"><div class="reply-strip"><a href="#r_12">bob #2</a></div><strong><a href="/member/cat">cat</a></strong>
          <span class="no">3</span><div class="reply_content">quoting</div></div>
        <form method="post" action="/t/7"><textarea name="content"></textarea><input type="hidden" name="once" value="5">
          <input type="hidden" name="reply_parent_id" value=""><input type="submit" name="go" value="Send"></form></div>
        """
        let topic = try PageParser.topic(page, id: 7)
        XCTAssertEqual(topic.access, TopicAccess(favorited: true, thanked: true, canReport: true, linksReplies: true))
        XCTAssertEqual(try PageParser.topic(page.replacingOccurrences(of: "reply_parent_id", with: "other"), id: 7).access?.linksReplies, false)
        XCTAssertEqual(topic.replies.map(\.floor), [1, 2, 3])
        XCTAssertEqual(topic.replies.map(\.parentID), [nil, 11, 12])
        XCTAssertEqual(topic.replies.map(\.thanked), [nil, true, nil])
        XCTAssertEqual(topic.replies[0].content, [.paragraph([Span(text: "first")])])
        let talk = Conversation(topic.replies)
        XCTAssertEqual(topic.replies.map { talk.parent(of: $0)?.floor }, [nil, 1, 2])

        XCTAssertEqual(try PageParser.account(page), Account(username: "me", avatar: URL(string: "https://cdn.v2ex.com/me.png")))
        XCTAssertEqual(PageStatus(html: page, requested: .now)?.unread, 3)
        XCTAssertEqual(PageParser.action("unfavorite", topic: 7, in: page), "/unfavorite/topic/7?once=5")
        XCTAssertNil(PageParser.action("favorite", topic: 7, in: page))
        XCTAssertEqual(try PageParser.replyForm(page, topic: 7), ["once": "5", "reply_parent_id": ""])
        XCTAssertEqual(PageParser.problem(page), "Slow down")
    }

    func testNewTopicForm() throws {
        let page = """
        <form action="/search"><input name="q"></form>
        <form method="post" action="/write"><textarea name="title"></textarea><textarea name="content"></textarea>
        <input type="radio" name="syntax" value="default"><input type="radio" name="syntax" value="markdown" checked>
        <input type="hidden" name="once" value="5"></form>
        """
        XCTAssertEqual(try PageParser.topicForm(page), ["once": "5", "syntax": "markdown"])
        XCTAssertNil(try PageParser.topicForm("<form><input name=\"q\"></form>"))
        XCTAssertEqual(PageParser.topicID("/t/123"), 123)
        XCTAssertNil(PageParser.topicID("/write"))
    }

    func testDailyReward() throws {
        func page(_ button: String) -> String {
            """
            <div id="Rightbar"><div class="balance_area bigger">2 <img src="/static/img/gold@2x.png" alt="G"> 31 <img src="/static/img/bronze@2x.png" alt="B"></div></div>
            <div id="Main"><div class="cell"><input type="button" onclick="location.href = '\(button)';"></div><div class="cell">已连续登录 7 天</div></div>
            """
        }
        XCTAssertEqual(try PageParser.daily(page("/mission/daily/redeem?once=5")),
                       DailyReward(claim: "/mission/daily/redeem?once=5", days: 7, balance: Balance(gold: 2, silver: 0, bronze: 31)))
        XCTAssertTrue(try PageParser.daily(page("/balance")).isClaimed)
        XCTAssertThrowsError(try PageParser.daily("<div id=\"Main\">Something else</div>"))
    }

    func testFavoriteNodes() throws {
        let page = """
        <div id="my-nodes"><a class="grid_item" href="/go/a-b" id="n_1"><img src="/a.png"><span class="fav-node-name">Alpha <span>12</span></span></a>
        <a href="/go/c"><div>Gamma</div></a></div>
        """
        let a = NodeRef(name: "a-b", title: "Alpha"), c = NodeRef(name: "c", title: "Gamma"), local = NodeRef(name: "x", title: "X")
        XCTAssertEqual(try PageParser.favoriteNodes(page), [a, c])
        XCTAssertEqual(PageParser.nodeAction("favorite", in: "<a href=\"/favorite/node/3?once=9\">"), "/favorite/node/3?once=9")
        XCTAssertNil(PageParser.nodeAction("favorite", in: "<a href=\"/unfavorite/node/3?once=9\">"))
        // The first visit adds to what is pinned here; later ones also take away.
        XCTAssertEqual(NodeRef.merge([local, a], known: [], site: [a, c]), [local, a, c])
        XCTAssertEqual(NodeRef.merge([local, a, c], known: ["a-b", "c"], site: [c]), [local, c])
    }

    func testSignedOutPage() throws {
        let page = try html("topic-code")
        XCTAssertNil(try PageParser.account(page))
        XCTAssertNil(try PageParser.topic(page, id: 5009001).access)
        XCTAssertEqual(PageStatus(html: page, requested: .now)?.signedIn, false)
    }

    func testNotifications() throws {
        func cell(_ id: Int, _ words: String, _ after: String = "") -> String {
            """
            <div class="cell" id="n_\(id)"><table><tr><td><a href="/member/ann"><img class="avatar" src="/a.png" alt="ann"></a></td>
            <td><span class="fade"><a href="/member/ann"><strong>ann</strong></a> \(words) <a href="/t/9#reply4">Thank you topic</a> \(after)</span>
            <span class="snow">3 days ago</span><div class="payload">@me <b>hi</b></div></td></tr></table></div>
            """
        }
        let page = try PageParser.notifications("<div id=\"notifications\">" + cell(1, "在", "里回复了你") + cell(2, "在回复", "时提到了你")
            + cell(3, "感谢了你在主题", "里的回复") + cell(4, "收藏了你发布的主题") + cell(5, "did something in") + "</div>")
        XCTAssertEqual(page.items.map(\.kind), [.reply, .mention, .thank, .favorite, .other])
        XCTAssertEqual(page.items[0].topicID, 9)
        XCTAssertEqual(page.items[0].author, "ann")
        XCTAssertEqual(page.items[0].ago, "3 days ago")
        XCTAssertEqual(page.items[0].content.plainText, "@me hi")
    }

    /// Applies an edit; | marks the cursor or both ends of the selection.
    private func edited(_ marked: String, _ change: (String, NSRange) -> TextEdit?) -> String? {
        let parts = marked.components(separatedBy: "|"), text = parts.joined() as NSString
        let selection = NSRange(location: (parts[0] as NSString).length, length: parts.count > 2 ? (parts[1] as NSString).length : 0)
        guard let edit = change(text as String, selection) else { return nil }
        let result = NSMutableString(string: text.replacingCharacters(in: edit.range, with: edit.text))
        if edit.selection.length > 0 { result.insert("|", at: NSMaxRange(edit.selection)) }
        result.insert("|", at: edit.selection.location)
        return result as String
    }

    func testMarkdownEditing() {
        let bold: (String, NSRange) -> TextEdit? = { MarkdownEditing.wrap($0, $1, with: "**") }
        let italic: (String, NSRange) -> TextEdit? = { MarkdownEditing.wrap($0, $1, with: "*") }
        XCTAssertEqual(edited("a |好😀| b", bold), "a **|好😀|** b")
        XCTAssertEqual(edited("a **|好😀|** b", bold), "a |好😀| b")
        XCTAssertEqual(edited("a |", bold), "a **|**")
        XCTAssertEqual(edited("**|a|**", italic), "***|a|***")
        XCTAssertEqual(edited("*|a|*", italic), "|a|")

        XCTAssertEqual(edited("|x|", MarkdownEditing.code), "`|x|`")
        XCTAssertEqual(edited("|x\ny|", MarkdownEditing.code), "```\n|x\ny|\n```\n")
        XCTAssertEqual(edited("|", MarkdownEditing.link), "[|]()")
        XCTAssertEqual(edited("|name|", MarkdownEditing.link), "[name](|)")
        XCTAssertEqual(edited("|https://a.b|", MarkdownEditing.link), "[|](https://a.b)")

        let bullets: (String, NSRange) -> TextEdit? = { MarkdownEditing.toggle(.bullets, $0, $1) }
        XCTAssertEqual(edited("|", bullets), "- |")
        XCTAssertEqual(edited("text\n|a\nb|", bullets), "text\n\n- a\n- b|")
        XCTAssertEqual(edited("|- a\n- b|", bullets), "a\nb|")
        XCTAssertEqual(edited("|- a\n- b|", { MarkdownEditing.toggle(.numbers, $0, $1) }), "1. a\n2. b|")
        XCTAssertEqual(edited("a|", { MarkdownEditing.toggle(.quote, $0, $1) }), "> a|")

        XCTAssertEqual(edited("- a|", MarkdownEditing.newline), "- a\n- |")
        XCTAssertEqual(edited("9. a|b", MarkdownEditing.newline), "9. a\n10. |b")
        XCTAssertEqual(edited("- a\n- |", MarkdownEditing.newline), "- a\n|")
        XCTAssertNil(edited("plain|", MarkdownEditing.newline))
        XCTAssertNil(edited("|- a", MarkdownEditing.newline))
    }

    func testReplyContentAndPreview() throws {
        let bob = Reply(id: 1, floor: 2, author: "bob", avatar: nil, isOP: false, date: nil, thanks: 0, content: [])
        XCTAssertEqual(V2EXClient.content("hi", to: [bob], linked: true), "@bob hi")
        XCTAssertEqual(V2EXClient.content("hi", to: [bob], linked: false), "@bob #2 hi")
        XCTAssertEqual(V2EXClient.content("- a\n- b", to: [bob], linked: false), "@bob #2\n\n- a\n- b")
        XCTAssertEqual(V2EXClient.content("- a", to: [], linked: true), "- a")
        // Several people in the order they were chosen, never with floors.
        let ann = Reply(id: 2, floor: 1, author: "ann", avatar: nil, isOP: false, date: nil, thanks: 0, content: [])
        for linked in [true, false] {
            XCTAssertEqual(V2EXClient.content("hi", to: [bob, ann], linked: linked), "@bob @ann hi")
            for block in ["- a\n- b", "1. a", "> a", "# a", "```\na\n```"] {
                XCTAssertEqual(V2EXClient.content(block, to: [bob, ann], linked: linked), "@bob @ann\n\n" + block)
            }
        }
        XCTAssertEqual(try PageParser.preview("<p>a</p>\n<ul><li>b</li></ul>").count, 2)
        XCTAssertThrowsError(try PageParser.preview("<span class=\"gray\">Too long</span>")) { XCTAssertEqual($0 as? V2EXError, .rejected("Too long")) }
    }

    func testPeopleToAnswer() {
        func reply(_ floor: Int, _ author: String, _ text: String, parent: Int? = nil) -> Reply {
            Reply(id: floor + 100, floor: floor, author: author, avatar: nil, isOP: false, date: nil, thanks: 0,
                  content: [.paragraph([Span(text: text)])], parentID: parent.map { $0 + 100 })
        }
        let talk = Conversation([
            reply(1, "ann", "First"), reply(2, "Me", "A question"), reply(3, "bob", "@me Yes"), reply(4, "cat", "Linked by the site", parent: 2),
            reply(5, "bob", "Something else"), reply(6, "dan", "@ann I agree with @Me."), reply(7, "eve", "@meow is somebody else"),
            reply(8, "cat", "@me #2 Once more"), reply(9, "Ann", "Last")
        ])
        XCTAssertEqual(talk.people(besides: "me").map(\.floor), [3, 6, 8, 7, 9])
        XCTAssertEqual(talk.people(besides: nil).map(\.floor), [2, 5, 6, 7, 8, 9])
        XCTAssertEqual(Conversation().people(besides: "me"), [])
    }

    func testMentionQuery() {
        /// The part of a name before the cursor, written as |.
        func name(_ marked: String) -> String? {
            let parts = marked.components(separatedBy: "|")
            return Mention.query(in: parts.joined(), NSRange(location: (parts[0] as NSString).length, length: 0))?.name
        }
        for start in ["", "hi ", "hi\n", "好", "😀", "，", "(", "- ", "@ann ", "@", "é"] { XCTAssertEqual(name(start + "@|"), "", start) }
        for start in ["me", "1", "_", "a.b"] { XCTAssertNil(name(start + "@|"), start); XCTAssertNil(name(start + "@site|"), start) }
        XCTAssertEqual(name("好 @a_B-1.c|"), "a_B-1.c")
        XCTAssertEqual(name("@an|n"), "an")
        XCTAssertEqual(name("@|ann"), "")
        for text in ["|", "ann|", "|@ann", "@ann |", "@ann\n|", "@ann，|", "@安|", "@a b|"] { XCTAssertNil(name(text), text) }
        XCTAssertNil(Mention.query(in: "@ann", NSRange(location: 1, length: 2)))
        XCTAssertEqual(Mention.query(in: "😀@an", NSRange(location: 5, length: 0))?.range, NSRange(location: 2, length: 3))

        // Pinyin splits its letters into syllables until they are accepted.
        for text in ["@ma ru", "@ma'ru", "@ma\u{2006}ru"] {
            let marked = NSRange(location: 1, length: 5)
            for cursor in [3, 6] {
                let query = Mention.query(in: text, NSRange(location: cursor, length: 0), marked: marked)
                XCTAssertEqual(query?.name, "maru")
                XCTAssertEqual(query?.range, NSRange(location: 0, length: 6))
            }
            XCTAssertNil(Mention.query(in: text, NSRange(location: 6, length: 0)))
        }
        XCTAssertNil(Mention.query(in: "@x ma", NSRange(location: 5, length: 0), marked: NSRange(location: 3, length: 2)))
        XCTAssertNil(Mention.query(in: "@马ru", NSRange(location: 4, length: 0), marked: NSRange(location: 1, length: 3)))
    }

    func testMentionPeople() {
        func reply(_ floor: Int, _ author: String) -> Reply {
            Reply(id: floor + 100, floor: floor, author: author, avatar: nil, isOP: false, date: nil, thanks: 0, content: [])
        }
        let op = Mention.Person(name: "Op", avatar: nil), replies = [reply(1, "ann"), reply(2, "Dan"), reply(3, "joanna"), reply(4, "Ann"), reply(5, "bob")]
        let people = Mention.people(author: op, replies: replies)
        XCTAssertEqual(people.map(\.name), ["bob", "Ann", "joanna", "Dan", "Op"])
        // An author who replied has the place of that reply.
        XCTAssertEqual(Mention.people(author: op, replies: replies + [reply(6, "op")]).map(\.name), ["op", "bob", "Ann", "joanna", "Dan"])
        XCTAssertEqual(Mention.people(author: nil, replies: []), [])
        XCTAssertEqual(Mention.matches("", in: people), people)
        XCTAssertEqual(Mention.matches("AN", in: people).map(\.name), ["Ann", "joanna", "Dan"])
        XCTAssertEqual(Mention.matches("d", in: people).map(\.name), ["Dan"])
        XCTAssertEqual(Mention.matches("ann.", in: people), [])
    }

    func testMentionOffered() {
        let people = ["Dan", "Cat", "spammer", "Ann", "me", "bob"].map { Mention.Person(name: $0, avatar: nil) }
        func offered(_ answering: [String] = [], hidden: [String] = []) -> [String] {
            Mention.offered(people, answering: answering) { hidden.contains($0.lowercased()) }.map(\.name)
        }
        XCTAssertEqual(offered(), ["Dan", "Cat", "spammer", "Ann", "me", "bob"])
        XCTAssertEqual(offered(hidden: ["me", "spammer"]), ["Dan", "Cat", "Ann", "bob"])
        // Everybody chosen to be answered, however their name is written.
        XCTAssertEqual(offered(["ann", "BOB"], hidden: ["me", "spammer"]), ["Dan", "Cat"])
        XCTAssertEqual(offered(["dan", "cat", "ann", "bob"], hidden: ["me", "spammer"]), [])
    }

    func testMentionInsert() {
        let pick: (String, NSRange) -> TextEdit? = { text, selection in
            Mention.query(in: text, selection).map { Mention.insert(Mention.Person(name: "Ann", avatar: nil), replacing: $0.range, in: text) }
        }
        XCTAssertEqual(edited("@|", pick), "@Ann |")
        XCTAssertEqual(edited("好😀@an|", pick), "好😀@Ann |")
        XCTAssertEqual(edited("@bob @a|", pick), "@bob @Ann |")
        // Nothing after the cursor is lost, and a space there is not doubled.
        XCTAssertEqual(edited("@|thanks", pick), "@Ann |thanks")
        XCTAssertEqual(edited("a @a| b", pick), "a @Ann |b")
        XCTAssertEqual(edited("@a|\nb", pick), "@Ann |\nb")
    }

    func testReleaseNotes() throws {
        let page = "<ul><li>Menu</li></ul><div class=\"markdown-body my-3\"><ul>\n<li>First <code>change</code></li>\n<li>Second</li></ul><table><tr><td>x</td></tr></table></div>"
        XCTAssertEqual(try PageParser.releaseNotes(page), ["First change", "Second"])
        XCTAssertEqual(try PageParser.releaseNotes("<p>Other page</p>"), [])
    }

    func testSearch() throws {
        let answer = #"{"total":21,"hits":[{"_source":{"id":5,"title":"A & b","content":"x","member":"ann","replies":3,"created":"2026-01-02T03:04:05"},"highlight":{"title":["A & <em>b</em>"],"reply_list.content":["one\r\n<em>b</em> two"]}},{"_source":{"id":6,"title":"Plain  <i>","content":"Body"}},{"_source":{"id":7,"title":"A long title with lamp in it"},"highlight":{"title":["title with <em>lamp</em>"],"content":["<<em>lamp</em>> & <b>"],"reply_list.content":["x"]}}]}"#
        let page = try TopicSearch.parse(Data(answer.utf8), from: 0)
        XCTAssertEqual(page.next, 20)
        XCTAssertEqual(page.hits[0].title, [.init(text: "A & ", isMatch: false), .init(text: "b", isMatch: true)])
        XCTAssertEqual(page.hits[0].excerpt.map(\.text), ["one ", "b", " two"])
        XCTAssertTrue(page.hits[0].isReply)
        XCTAssertEqual(page.hits[0].date, Date(timeIntervalSince1970: 1_767_323_045))
        XCTAssertEqual(page.hits[1].title.map(\.text), ["Plain <i>"])
        XCTAssertEqual(page.hits[1].excerpt.map(\.text), ["Body"])
        XCTAssertFalse(page.hits[1].isReply)
        XCTAssertEqual(page.hits[2].title.map(\.text), ["A long ", "title with ", "lamp", " in it"])  // Only a part of it came back marked
        XCTAssertEqual(page.hits[2].excerpt.map(\.text), ["<", "lamp", "> & <b>"])
        XCTAssertFalse(page.hits[2].isReply)
        XCTAssertNil(try TopicSearch.parse(Data(answer.utf8), from: 20).next)
        XCTAssertThrowsError(try TopicSearch.parse(Data("<html>".utf8), from: 0))
        XCTAssertTrue(TopicSearch.address("c++ 动画&x", order: .newest, from: 20).absoluteString.contains("q=c%2B%2B%20%E5%8A%A8%E7%94%BB%26x&sort=created&"))
        // The service refuses to go past the first thousand.
        let many = Data(answer.replacingOccurrences(of: #""total":21"#, with: #""total":5000"#).utf8)
        XCTAssertEqual(try TopicSearch.parse(many, from: 960).next, 980)
        XCTAssertNil(try TopicSearch.parse(many, from: 980).next)
    }

    /// Answers questions when the test says so.
    @MainActor
    private final class Service {
        private(set) var asked: [(order: SearchOrder, from: Int)] = []
        private var waiting: [Int: CheckedContinuation<SearchPage, Error>] = [:]

        func find(_ order: SearchOrder, _ from: Int) async throws -> SearchPage {
            asked.append((order, from))
            let number = asked.count - 1
            return try await withCheckedThrowingContinuation { waiting[number] = $0 }
        }
        func wait(for count: Int) async { while waiting.count < count { await Task.yield() } }
        func answer(_ number: Int, _ ids: [Int], next: Int? = nil) {
            waiting[number]!.resume(returning: SearchPage(hits: ids.map {
                SearchHit(id: $0, title: [], excerpt: [], isReply: false, author: "", replies: 0, date: nil)
            }, next: next))
        }
        func fail(_ number: Int, _ error: Error) { waiting[number]!.resume(throwing: error) }
    }

    @MainActor
    func testSearchAnswersOutOfOrder() async {
        let service = Service(), results = SearchResults("x") { _, order, from in try await service.find(order, from) }
        // An answer to an earlier order comes last.
        let first = Task { await results.open(.relevance) }
        await service.wait(for: 1)
        let second = Task { await results.open(.newest) }
        await service.wait(for: 2)
        service.answer(1, [5, 6], next: 20)
        await second.value
        service.answer(0, [1, 2])
        await first.value
        XCTAssertEqual(results.hits.map(\.id), [5, 6])
        await results.open(.newest)
        XCTAssertEqual(service.asked.count, 2)

        // A page that was asked for before a refresh does not follow the new results, and theirs loads.
        let old = Task { await results.loadMore() }
        await service.wait(for: 3)
        let refresh = Task { await results.search(.newest) }
        await service.wait(for: 4)
        service.answer(3, [7, 8], next: 20)
        await refresh.value
        let new = Task { await results.loadMore() }
        await service.wait(for: 5)
        service.answer(2, [9])
        await old.value
        XCTAssertEqual(results.hits.map(\.id), [7, 8])
        service.answer(4, [8, 10])
        await new.value
        XCTAssertEqual(results.hits.map(\.id), [7, 8, 10])
        XCTAssertNil(results.more)
    }

    @MainActor
    func testSearchFailures() async {
        let service = Service(), results = SearchResults("x") { _, order, from in try await service.find(order, from) }
        func run(_ number: Int, _ action: @escaping @MainActor () async -> Void, then: () -> Void) async {
            let task = Task { await action() }
            await service.wait(for: number + 1)
            then()
            await task.value
        }
        await run(0, { await results.open(.relevance) }) { service.answer(0, [1], next: 20) }
        // The next page can be asked for again.
        await run(1, { await results.loadMore() }) { service.fail(1, V2EXError.server(500)) }
        XCTAssertEqual(results.moreError, .server(500))
        XCTAssertNotNil(results.more)
        await run(2, { await results.loadMore() }) { service.answer(2, [2], next: 40) }
        XCTAssertNil(results.moreError)
        XCTAssertEqual(results.hits.map(\.id), [1, 2])
        // A failed refresh keeps what is there; another order does not show the wrong results.
        await run(3, { await results.search(.relevance) }) { service.fail(3, V2EXError.offline) }
        XCTAssertEqual(results.error, .offline)
        XCTAssertEqual(results.hits.count, 2)
        await run(4, { await results.open(.newest) }) { service.fail(4, V2EXError.rateLimited) }
        XCTAssertEqual(results.error, .rateLimited)
        XCTAssertTrue(results.hits.isEmpty)
        // Back to the first order, whose results are gone.
        await run(5, { await results.open(.relevance) }) { service.answer(5, [3]) }
        XCTAssertNil(results.error)
        XCTAssertEqual(results.hits.map(\.id), [3])
        // Leaving the screen is no failure.
        await run(6, { await results.open(.newest) }) { service.fail(6, CancellationError()) }
        XCTAssertNil(results.error)
        XCTAssertFalse(results.loaded)
    }
}
