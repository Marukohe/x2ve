import XCTest

/// Signing in and acting as a member, always against scripts/mock-v2ex.py and never the real site.
@MainActor
final class AccountTests: XCTestCase {
    private let app = XCUIApplication()
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    private static var isFenced = false
    private let host = "http://127.0.0.1:8378"
    /// An iPad, where a list and a page are side by side. The test runner itself is a phone app even there.
    private static let isWide = {
        let screen = XCUIScreen.main.screenshot().image.size
        return min(screen.width, screen.height) >= 700
    }()

    override func setUp() async throws {
        continueAfterFailure = false
        // On its side an iPad shows the sidebar as well; upright it is hidden at first.
        if Self.isWide { XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["PORTRAIT"] == nil ? .landscapeLeft : .portrait }
        _ = try await get("/reset")
        // Links to the real site open in Safari, on purpose or by mistake. With the mock site as its proxy they are only noted there.
        if !Self.isFenced || safari.state == .notRunning {
            safari.launchArguments = ["-WebKit2HTTPProxy", host, "-WebKit2HTTPSProxy", host]
            safari.launch()
            Self.isFenced = true
        }
    }

    // Not async: that would hang after a failure until the time is up.
    override nonisolated func tearDown() {
        MainActor.assumeIsolated { if Self.isWide { XCUIDevice.shared.orientation = .portrait } }
    }

    private func get(_ path: String) async throws -> String {
        String(decoding: try await URLSession.shared.data(from: URL(string: host + path)!).0, as: UTF8.self)
    }

    private func launch(_ route: String? = nil) {
        app.launchEnvironment["X2VE_HOST"] = host
        if let route { app.launchEnvironment["X2VE_ROUTE"] = route }
        // Empty values hide what earlier tests saved.
        app.launchArguments = ["-appearance", ProcessInfo.processInfo.environment["LOOK"] ?? "system", "-AppleLanguages", "(zh-Hans)",
                               "-account", "", "-blocked", "()", "-pinned", "", "-siteNodes", "", "-feed", "", "-replyStyle", "tree"]
        app.launch()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func tap(_ label: String, line: UInt = #line) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), label, line: line)
        button.tap()
    }

    private func see(_ text: String, line: UInt = #line) {
        let match = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 10), text, line: line)
    }

    /// The sidebar is a drawer on a phone, which the route opens. On an iPad it may have to be shown first.
    private func tapInSidebar(_ label: String, line: UInt = #line) {
        if Self.isWide {
            let toggle = app.buttons.matching(NSPredicate(format: "label ENDSWITH '边栏'")).firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 20), line: line)
            if toggle.label == "显示边栏" { toggle.tap() }
        }
        tap(label, line: line)
    }

    /// The match on the open page. On an iPad the list beside it often shows the same names, and comes first.
    private func onPage(_ matches: XCUIElementQuery, line: UInt = #line) -> XCUIElement {
        guard Self.isWide else { return matches.firstMatch }
        let bar = app.navigationBars.containing(.button, identifier: "更多").firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10), line: line)
        let edge = bar.frame.minX
        for _ in 0..<20 {
            if let match = matches.allElementsBoundByIndex.first(where: { $0.frame.minX >= edge }) { return match }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return matches.element(boundBy: matches.count)  // There is none
    }

    /// Popovers on an iPad have no button for it; a tap beside them closes them.
    private func closeActions() {
        if Self.isWide { app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.7)).tap() } else { app.buttons["关闭"].firstMatch.tap() }
    }

    /// Whether a sheet or a popover is open. SwiftUI's sheets are not among `sheets`, but the system marks the space around them.
    private var hasPanel: Bool {
        app.sheets.firstMatch.exists || app.popovers.firstMatch.exists || app.descendants(matching: .any)["PopoverDismissRegion"].firstMatch.exists
    }

    private func signIn(name: String = "me", password: String = "right") {
        let fields = [app.textFields["用户名"], app.secureTextFields["密码"], app.textFields["图中的验证码"]]
        XCTAssertTrue(fields[0].waitForExistence(timeout: 20))
        shot("form")
        // Everything fits, so swiping up must not move the form.
        let top = fields[0].frame.minY
        app.buttons["submit-signin"].swipeUp()
        XCTAssertEqual(fields[0].frame.minY, top, accuracy: 1)
        shot("swiped")
        for (field, text) in zip(fields, [name, password, "abcd"]) {
            field.tap()
            // Secure fields clear themselves when edited again; the name stays after a failed attempt.
            if field.value as? String != text { field.typeText(text) }
        }
        // It stays off until the captcha has loaded.
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: app.buttons["submit-signin"])
        waitForExpectations(timeout: 20)
        app.buttons["submit-signin"].tap()
    }

    private func waitForSheetToClose() {
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 15))
    }

    func testSignInNotificationsAndSignOut() async throws {
        launch("drawer")
        tapInSidebar("登录")
        signIn(password: "wrong")
        see("Wrong password")
        shot("signin")
        signIn()
        waitForSheetToClose()
        shot("signedin-drawer")
        tapInSidebar("账号")
        see("提醒")
        shot("account")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '提醒'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["提醒"].waitForExistence(timeout: 5))
        see("Nice work")
        see("感谢了你")
        shot("notifications")
        app.staticTexts["Nice work"].firstMatch.tap()
        see("Body of the topic")
        app.terminate()

        launch("drawer")
        tapInSidebar("登录")  // The saved account is hidden by the launch arguments, so sign in again.
        signIn()
        waitForSheetToClose()
        tapInSidebar("账号")
        tap("退出登录")
        XCTAssertTrue(app.buttons["登录"].firstMatch.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(2))
        let log = try await get("/log")
        XCTAssertTrue(log.contains("/signout"), log)
    }

    func testHumanCheck() async throws {
        _ = try await get("/reset?check=1")
        launch("drawer")
        tapInSidebar("登录")
        let check = app.webViews.links["I am human"]
        XCTAssertTrue(check.waitForExistence(timeout: 15))
        see("这一步需要你在 V2EX 的页面上完成")
        shot("check")
        check.tap()
        signIn()
        waitForSheetToClose()
        XCTAssertTrue(app.buttons["账号"].waitForExistence(timeout: 10))
    }

    func testTwoStep() {
        launch("drawer")
        tapInSidebar("登录")
        signIn(name: "twostep")
        let code = app.textFields["两步验证码"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap()
        code.typeText("123456")
        shot("twostep")
        app.buttons["submit-signin"].tap()
        waitForSheetToClose()
        XCTAssertTrue(app.buttons["账号"].waitForExistence(timeout: 10))
    }

    func testMembersOnlyTopic() {
        launch("t/8")
        shot("members-only")
        tap("登录")
        signIn()
        waitForSheetToClose()
        see("Body of the topic")
    }

    func testActions() async throws {
        launch("t/7")
        see("Body of the topic")
        tap("写回复")  // Signed out, so this asks to sign in first
        signIn()
        waitForSheetToClose()

        shot("reading")
        tap("更多")
        shot("topic-more")
        tap("加入收藏")
        see("已加入收藏")

        tap("更多")
        XCTAssertTrue(app.buttons["取消收藏"].firstMatch.waitForExistence(timeout: 10))
        shot("topic-actions")
        closeActions()
        XCTAssertTrue(app.buttons["取消收藏"].waitForNonExistence(timeout: 5))

        tap("第 2 楼的操作")
        see("屏蔽 bob")
        shot("reply-actions")
        app.buttons["回复"].firstMatch.tap()
        let editor = app.descendants(matching: .any)["reply-text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(1.5))
        // The topic stays in view, with the reply being answered above the bar.
        XCTAssertTrue(onPage(app.staticTexts.matching(identifier: "Mock topic")).isHittable)
        XCTAssertTrue(app.buttons["第 2 楼的操作"].isHittable)
        XCTAssertLessThan(app.buttons["第 2 楼的操作"].frame.maxY, editor.frame.minY)
        editor.typeText("too fast")
        shot("composer")
        app.buttons["send-reply"].tap()
        see("You are replying too fast")
        // The mock refuses anything containing "too fast", so write something else.
        editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "a & 50% + b")
        app.buttons["send-reply"].tap()
        see("回复已发送")
        see("a & 50% + b")
        shot("replied")

        let log = try await get("/log")
        let sent = log.split(separator: "\n").map(String.init)
        XCTAssertEqual(sent.filter { $0.contains("/favorite/topic/7") }.count, 1, log)
        XCTAssertTrue(sent.last?.contains(#""content": "@bob a & 50% + b", "parent": "12""#) == true, log)
    }

    /// Asks before spending coins.
    func testThankTopic() async throws {
        launch("t/7")
        tap("写回复")
        signIn()
        waitForSheetToClose()
        tap("更多")
        tap("感谢作者")
        see("无法撤销")
        shot("thank")
        app.alerts.buttons["取消"].tap()
        var log = try await get("/log")
        XCTAssertFalse(log.contains("/thank/"), log)
        tap("更多")
        tap("感谢作者")
        XCTAssertTrue(app.alerts.buttons["感谢"].waitForExistence(timeout: 5))
        app.alerts.buttons["感谢"].tap()
        see("感谢已发送")
        tap("更多")
        XCTAssertTrue(app.buttons["已感谢"].firstMatch.waitForExistence(timeout: 10))
        shot("thanked")
        log = try await get("/log")
        XCTAssertEqual(log.components(separatedBy: "/thank/topic/7").count, 2, log)
    }

    func testThankReply() async throws {
        launch("t/7")
        tap("写回复")
        signIn()
        waitForSheetToClose()
        tap("第 2 楼的操作")
        see("屏蔽 bob")
        app.buttons["感谢"].firstMatch.tap()
        XCTAssertTrue(app.alerts.buttons["感谢"].waitForExistence(timeout: 5))
        app.alerts.buttons["感谢"].tap()
        see("感谢已发送")
        let log = try await get("/log")
        XCTAssertEqual(log.components(separatedBy: "/thank/reply/12").count, 2, log)
    }

    func testFormattingAndPreview() async throws {
        launch("t/7")
        see("Body of the topic")
        tap("写回复")
        signIn()
        waitForSheetToClose()
        let editor = app.textViews["reply-text"]
        tap("写回复")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        shot("bar-empty")
        tap("粗体")
        editor.typeText("big")
        XCTAssertEqual(editor.value as? String, "**big**")
        // Past the closing marker, then a list that goes on by itself.
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        editor.typeText("\n")
        tap("无序列表")
        editor.typeText("one\ntwo")
        XCTAssertEqual(editor.value as? String, "**big**\n\n- one\n- two")
        shot("bar-writing")
        tap("预览")
        XCTAssertTrue(app.buttons["继续编辑"].waitForExistence(timeout: 5))
        let preview = app.textViews.matching(NSPredicate(format: "value CONTAINS 'one' AND NOT value CONTAINS '**'")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        shot("bar-preview")
        tap("继续编辑")
        // A quote first, the tightest case under the round corners
        let text = editor.value as? String ?? ""
        editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count) + "> quoted\n")
        editor.typeText("\n- one\n")
        tap("预览")
        see("quoted")
        Thread.sleep(forTimeInterval: 1)
        shot("bar-quote")
        tap("继续编辑")
        let quoted = editor.value as? String ?? ""
        editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: quoted.count) + "**big**\n\n- one\ntwo")
        XCTAssertEqual(editor.value as? String, "**big**\n\n- one\n- two")
        tap("预览")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        app.buttons["send-reply"].tap()
        see("回复已发送")
        XCTAssertTrue(app.buttons["写回复"].waitForExistence(timeout: 5))
        let log = try await get("/log")
        XCTAssertTrue(log.contains(#""content": "**big**\r\n\r\n- one\r\n- two", "parent": """#), log)
    }

    /// Leaving a topic while writing once left the bar under the keyboard on return.
    func testReplyBarStaysAboveKeyboard() async throws {
        launch("t/100")
        tap("写回复")
        signIn()
        waitForSheetToClose()
        let editor = app.textViews["reply-text"], keyboard = app.keyboards.firstMatch, send = app.buttons["send-reply"]
        func write(_ name: String, line: UInt = #line) {
            // A round button while reading, a field once there is a draft
            if app.buttons["写回复"].exists { tap("写回复") } else { editor.tap() }
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5), name, line: line)
            Thread.sleep(forTimeInterval: 1.5)
            shot("kb-" + name)
            XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY + 2, name, line: line)
        }
        func leave() {
            // While writing, the first tap only hides the keyboard.
            if keyboard.exists {
                app.buttons["shadow_finch 的主页"].firstMatch.tap()
                XCTAssertTrue(keyboard.waitForNonExistence(timeout: 3))
                Thread.sleep(forTimeInterval: 0.7)
            }
            app.buttons["shadow_finch 的主页"].firstMatch.tap()
            see("第 42 号会员")
        }
        write("1-open")
        leave()
        app.buttons["BackButton"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.5)
        shot("kb-2-back")
        XCTAssertFalse(keyboard.exists)
        write("3-again")
        editor.typeText("draft")
        leave()
        // On a wide window the edge belongs to the sidebar, so the swipes are for phones.
        let isWide = app.windows.firstMatch.frame.width > 600
        if isWide { app.buttons["BackButton"].firstMatch.tap() }
        else { try TouchPath.drag([CGPoint(x: 2, y: 400), CGPoint(x: 330, y: 400)]) }
        Thread.sleep(forTimeInterval: 1.5)
        shot("kb-4-swipe")
        XCTAssertFalse(keyboard.exists)
        XCTAssertEqual(editor.value as? String, "draft")
        write("5-draft")
        if isWide { return }
        // A back swipe that is cancelled, and a drag that pushes the keyboard down and up again
        try TouchPath.drag([CGPoint(x: 2, y: 300), CGPoint(x: 250, y: 300), CGPoint(x: 20, y: 300)], step: 0.8)
        Thread.sleep(forTimeInterval: 1)
        write("6-cancelled")
        let top = keyboard.frame.minY
        try TouchPath.drag([CGPoint(x: 200, y: top - 200), CGPoint(x: 200, y: top + 100), CGPoint(x: 200, y: top - 60)])
        Thread.sleep(forTimeInterval: 1)
        write("7-dragged")
    }

    /// Answering a floor must bring up the keyboard even if the system takes the focus away while the sheet closes.
    func testAnswerKeepsKeyboard() async throws {
        for delay in ["0", "350", "700"] {
            app.launchEnvironment["X2VE_LOSE_FOCUS"] = delay
            launch("t/7")
            see("Body of the topic")
            tap("写回复")
            if app.textFields["用户名"].waitForExistence(timeout: 4) {
                signIn()
                waitForSheetToClose()
            } else { tap("收起键盘") }
            tap("第 2 楼的操作")
            app.buttons["回复"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 2)
            shot("answer-\(delay)")
            XCTAssertTrue(app.keyboards.firstMatch.exists, delay)
            see("#2 bob")
            // Once open, closing it by hand must stick.
            app.buttons["关闭"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1.5)
            XCTAssertFalse(app.keyboards.firstMatch.exists, delay)
            _ = try await get("/reset")
        }
    }

    /// Sheets of fixed height must come back down if the system makes them fill the screen.
    func testSheetKeepsHeight() {
        app.launchEnvironment["X2VE_TALL_SHEET"] = "1"
        launch("t/7")
        tap("第 1 楼的操作")
        Thread.sleep(forTimeInterval: 3)
        shot("sheet-height")
        if Self.isWide {
            // There is no sheet on an iPad: the same actions open beside the button, only as high as their rows.
            let menu = app.popovers.firstMatch.frame, rows = app.buttons["回复"].firstMatch.frame.union(app.buttons["屏蔽 ann"].firstMatch.frame)
            XCTAssertTrue(menu.insetBy(dx: -20, dy: -20).intersects(app.buttons["第 1 楼的操作"].firstMatch.frame), "\(menu)")
            XCTAssertTrue(menu.contains(rows) && menu.height < rows.height + 40, "\(menu) \(rows)")
        } else {
            XCTAssertGreaterThan(app.buttons["关闭"].firstMatch.frame.minY, app.frame.height / 2)
        }
        tap("屏蔽 ann")
        see("已屏蔽 ann")
    }

    /// A tap beside the bar only puts the keyboard away, whatever is under the finger.
    func testHideKeyboard() async throws {
        launch("t/7")
        tap("写回复")
        signIn()
        waitForSheetToClose()
        let editor = app.textViews["reply-text"], keyboard = app.keyboards.firstMatch
        let titles = app.staticTexts.matching(identifier: "Mock topic"), avatars = app.buttons.matching(identifier: "ann 的主页")
        func open(line: UInt = #line) {
            // A round button while reading, a field once there is a draft
            if app.buttons["写回复"].exists { tap("写回复") } else { editor.tap() }
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5), line: line)
            Thread.sleep(forTimeInterval: 1)
        }
        func gone(_ name: String, line: UInt = #line) {
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 3), name, line: line)
            Thread.sleep(forTimeInterval: 0.7)
            shot("hide-" + name)
            XCTAssertTrue(onPage(titles).isHittable, name, line: line)
            XCTAssertFalse(hasPanel || app.buttons.matching(NSPredicate(format: "label BEGINSWITH '屏蔽 '")).firstMatch.exists, name, line: line)
        }
        // Without the keyboard the same button does open its actions, and `hasPanel` notices.
        tap("第 1 楼的操作")
        see("屏蔽 ann")
        XCTAssertTrue(hasPanel)
        closeActions()
        XCTAssertTrue(app.buttons["屏蔽 ann"].waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.7)
        open()
        shot("hide-0-open")
        onPage(titles).tap()
        gone("1-title")
        XCTAssertTrue(app.buttons["写回复"].firstMatch.isHittable)  // The empty bar closed
        open()
        app.textViews.matching(NSPredicate(format: "value CONTAINS 'Body of the topic'")).firstMatch.tap()
        gone("2-text")
        open()
        onPage(avatars).tap()
        gone("3-avatar")
        open()
        app.buttons["第 1 楼的操作"].firstMatch.tap()
        gone("4-button")
        open()
        editor.typeText("draft")
        tap("收起键盘")
        gone("5-draft")
        XCTAssertEqual(editor.value as? String, "draft")
        // With the keyboard away, everything reacts again.
        onPage(avatars).tap()
        see("第 42 号会员")
    }

    /// V2EX links open inside the app, but this one must leave it.
    func testOpenInBrowser() async throws {
        launch("t/7")
        see("Body of the topic")
        tap("更多")
        tap("在浏览器中打开")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15))
        var asked = ""
        for _ in 0..<30 where !asked.contains("www.v2ex.com:443") {
            try await Task.sleep(for: .milliseconds(500))
            asked = try await get("/outside")
        }
        XCTAssertTrue(asked.contains("www.v2ex.com:443"), asked)
    }

    /// The heading is there before the page has loaded.
    func testSlowTopic() async throws {
        launch("settings")
        tap("清除离线内容")  // Earlier tests have opened the same topic
        tap("关闭")
        see("Mock topic")
        _ = try await get("/reset?slow=1")
        app.staticTexts["Mock topic"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.5)
        shot("slow-1-loading")
        XCTAssertTrue(onPage(app.staticTexts.matching(identifier: "Mock topic")).isHittable)
        XCTAssertFalse(app.buttons["写回复"].exists)
        see("Body of the topic")
        shot("slow-2-loaded")
    }

    func testMemberPage() async throws {
        launch()
        tap("ann 的主页")  // The avatar in the list, not the row
        see("第 42 号会员 · 2015-06-01 加入")
        see("Hello there")
        see("Mock / Tester")
        see("I write about tests.")
        see("ann-hub")
        XCTAssertTrue(onPage(app.staticTexts.matching(identifier: "Mock topic")).waitForExistence(timeout: 10))
        shot("member-topics")
        tap("回复")
        see("Written by ann")
        see("3 天前")
        shot("member-replies")
        app.staticTexts["Written by ann"].firstMatch.tap()
        see("Body of the topic")
        tap("bob 的主页")  // A reply's avatar
        see("对方隐藏了主题列表")
        shot("member-hidden")
    }

    func testMemberActions() {
        launch("member/bob")
        see("对方隐藏了主题列表")
        tap("更多")
        shot("member-actions")
        tap("屏蔽 bob")
        see("你已屏蔽这位用户")
        shot("member-blocked")
        tap("取消屏蔽")
        see("对方隐藏了主题列表")

        // Links to other sites open a web page inside the app.
        launch("member/ann")
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "ann-hub")).firstMatch.tap()
        XCTAssertTrue(app.webViews.staticTexts["Another site"].waitForExistence(timeout: 15))
    }

    func testNewTopic() async throws {
        launch()
        tap("新主题")  // Signed out, so this asks to sign in first
        signIn()
        waitForSheetToClose()
        tap("新主题")
        let post = app.buttons["post-topic"], title = app.descendants(matching: .any)["topic-title"].firstMatch, text = app.textViews["topic-text"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        title.typeText("too soon\n")  // Return goes on to the content
        text.typeText("**bold** & 50% + b")
        XCTAssertFalse(post.isEnabled)  // No node yet
        shot("compose")
        app.buttons["topic-node"].tap()
        let search = app.textFields["搜索节点"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("python")
        shot("compose-node")
        app.staticTexts["节点 0"].firstMatch.tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 10))
        tap("预览")
        XCTAssertTrue(app.scrollViews["topic-preview"].waitForExistence(timeout: 10))
        shot("compose-preview")
        tap("继续编辑")
        post.tap()
        see("You posted a moment ago")
        shot("compose-refused")
        // Closing keeps the draft.
        tap("关闭")
        XCTAssertTrue(post.waitForNonExistence(timeout: 10))
        tap("新主题")
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        XCTAssertEqual(text.value as? String, "**bold** & 50% + b")
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()  // Puts the cursor at the end
        title.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "Hello")
        post.tap()
        XCTAssertTrue(post.waitForNonExistence(timeout: 10))
        see("**bold** & 50% + b")
        shot("compose-posted")
        let sent = try await get("/log").split(separator: "\n").filter { $0.contains("/write") }
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent[1].contains(#""ok": true"#) && sent[1].contains(#""content": "**bold** & 50% + b", "node": "python", "syntax": "markdown""#), String(sent[1]))
        XCTAssertTrue(sent[1].contains(#""title": "Hello""#), String(sent[1]))
    }

    /// Cloudflare may guard the page of the daily reward. The check is the user's; the rest goes on by itself.
    func testDailyRewardBehindHumanCheck() async throws {
        let screen = XCUIScreen.main.screenshot().image.size
        if min(screen.width, screen.height) >= 700 { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        launch("drawer")
        tap("登录")
        signIn()
        waitForSheetToClose()
        _ = try await get("/guard")
        tap("账号")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '每日签到'")).firstMatch.tap()
        let check = app.webViews.links["I am human"]
        XCTAssertTrue(check.waitForExistence(timeout: 15))
        sleep(1)
        shot("daily-check")
        check.tap()
        see("+12 铜币")
        see("1 银币 · 62 铜币")
        sleep(1)
        shot("daily-checked")
        let log = try await get("/log")
        XCTAssertEqual(log.components(separatedBy: "/mission/daily/redeem").count, 2, log)
    }

    func testDailyRewardAndFavoriteNodes() async throws {
        // On an iPad the sidebar is only in view while it lies on its side.
        let screen = XCUIScreen.main.screenshot().image.size
        if min(screen.width, screen.height) >= 700 { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        launch("drawer")
        tap("登录")
        signIn()
        waitForSheetToClose()
        XCTAssertTrue(app.buttons["Alpha"].waitForExistence(timeout: 10))
        shot("synced-sidebar")
        tap("账号")
        see("1 银币 · 50 铜币")
        shot("daily")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '每日签到'")).firstMatch.tap()
        see("+12 铜币")
        see("1 银币 · 62 铜币")
        shot("daily-collected")
        tap("收藏")
        tap("节点")
        tap("取消收藏Beta")
        XCTAssertTrue(app.buttons["取消收藏Beta"].waitForNonExistence(timeout: 5))
        shot("favorite-nodes")
        tap("Alpha")
        see("Mock topic")
        tap("从侧栏移除")
        XCTAssertTrue(app.buttons["固定到侧栏"].waitForExistence(timeout: 5))
        tap("固定到侧栏")
        try await Task.sleep(for: .seconds(3))
        let log = try await get("/log")
        XCTAssertEqual(log.components(separatedBy: "/mission/daily/redeem").count, 2, log)
        for action in ["/unfavorite/node/2", "/unfavorite/node/1", "/favorite/node/1"] { XCTAssertTrue(log.contains("\"" + action), log) }
    }

    func testShare() {
        launch("t/7")
        see("Body of the topic")
        tap("分享")
        let sheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        shot("share")
    }

    func testReportAndBlock() async throws {
        launch("t/7")
        see("Buy my things")
        tap("第 3 楼的操作")
        tap("屏蔽 spammer")
        see("已屏蔽 spammer")
        XCTAssertTrue(app.staticTexts["Buy my things"].waitForNonExistence(timeout: 5))
        shot("blocked")

        tap("写回复")
        signIn()
        waitForSheetToClose()
        tap("更多")
        shot("more")
        tap("举报主题")
        see("已向 V2EX 举报")
        let log = try await get("/log")
        XCTAssertTrue(log.contains("/report/topic/7"), log)

        if !Self.isWide { app.navigationBars.buttons.firstMatch.tap() }  // Beside the page the list is always there
        see("Members only")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Spam topic'")).firstMatch.exists)
        if !Self.isWide { tap("打开侧栏") }
        tapInSidebar("设置")
        see("已屏蔽的用户")
        shot("blocked-settings")
        app.swipeUp()
        tap("取消屏蔽")
        XCTAssertTrue(app.buttons["取消屏蔽"].waitForNonExistence(timeout: 5))
    }

    func testReportSignedOut() {
        launch("t/7")
        see("Body of the topic")
        tap("更多")
        tap("举报主题")  // Asks to sign in first
        signIn()
        waitForSheetToClose()
        see("Body of the topic")
    }

    /// Wherever signing in is asked for, also in the menus that close at the same moment, the form comes up, every time.
    func testSignInFromMenus() {
        launch("t/7")
        see("Body of the topic")
        let name = app.textFields["用户名"]
        for (menu, item) in [("更多", "感谢作者"), ("更多", "加入收藏"), ("更多", "举报主题"), ("第 2 楼的操作", "感谢"), ("第 2 楼的操作", "回复")] {
            tap(menu)
            tap(item)
            XCTAssertTrue(name.waitForExistence(timeout: 10), item)
            Thread.sleep(forTimeInterval: 1)
            shot("ask-\(item)")
            tap("关闭")
            XCTAssertTrue(name.waitForNonExistence(timeout: 5), item)
            Thread.sleep(forTimeInterval: 1)
        }
        tap("写回复")
        signIn()
        waitForSheetToClose()
        tap("第 2 楼的操作")
        tap("查看对话")
        XCTAssertTrue(app.staticTexts["对话"].waitForExistence(timeout: 10))
    }

    /// Pages opened from one another stay in the app, however they were reached.
    func testLinksBetweenPages() async throws {
        launch()
        tap("ann 的主页")
        see("第 42 号会员")
        onPage(app.staticTexts.matching(identifier: "Mock topic")).tap()
        see("Body of the topic")
        onPage(app.buttons.matching(identifier: "Test")).tap()  // Its node
        XCTAssertTrue(app.navigationBars["Test"].waitForExistence(timeout: 10))
        shot("links-node")
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.buttons["写回复"].waitForExistence(timeout: 10))
        onPage(app.buttons.matching(identifier: "ann 的主页")).tap()
        see("I write about tests.")
        app.links["My topic"].firstMatch.tap()
        XCTAssertTrue(app.buttons["写回复"].waitForExistence(timeout: 10))
        shot("links-topic")
        XCTAssertEqual(app.state, .runningForeground)
        let outside = try await get("/outside")
        XCTAssertFalse(outside.contains("v2ex.com"), outside)
    }
}
