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
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        checkCodeSheet()
        if Self.isWide {
            app.keyboards.buttons["隐藏键盘"].firstMatch.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            shot("twostep-no-keyboard")
            checkCodeSheet()
        }
        app.buttons["submit-signin"].tap()
        waitForSheetToClose()
        XCTAssertTrue(app.buttons["账号"].waitForExistence(timeout: 10))
    }

    /// The sheet is as high as its content, also beside a keyboard, and everything in it is within reach.
    private func checkCodeSheet(line: UInt = #line) {
        let page = app.buttons["改用网页登录"]
        for button in [app.buttons["submit-signin"], app.buttons["忘记密码"], page] { XCTAssertTrue(button.isHittable, button.label, line: line) }
        guard Self.isWide else { return }
        // The outermost element around the title that does not fill the window
        let sheet = app.otherElements.containing(.staticText, identifier: "登录 V2EX").allElementsBoundByIndex.map(\.frame).first { $0.width < app.frame.width / 1.5 }
        let below = (sheet?.maxY ?? 0) - page.frame.maxY
        XCTAssertTrue((0...60).contains(below), "\(below) below the links in \(sheet ?? .zero)", line: line)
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

    /// Turned upright while writing, the bar once kept its width, which pushed both edges of the page and the send button off the screen.
    func testReplyBarFitsTurnedScreen() async throws {
        try XCTSkipUnless(Self.isWide, "A phone stays upright")
        XCUIDevice.shared.orientation = .landscapeLeft
        openAnswer(201, floor: 1)
        let send = app.buttons["send-reply"], whom = target.label
        let list = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Mock topic'")).firstMatch
        let text = "A reply that is long enough to need another line as soon as there is less room for it beside the list. "
        XCTAssertTrue(whom.hasPrefix("#1 "), whom)
        editor.typeText(text)
        tap("粗体")  // Leaves the cursor between the marks
        func fits(_ step: String, line: UInt = #line) -> CGFloat {
            Thread.sleep(forTimeInterval: 2)
            shot("turn-" + step)
            let page = list.frame.maxX...app.windows.firstMatch.frame.maxX, room = min(page.upperBound - page.lowerBound, 740)
            XCTAssertGreaterThanOrEqual(editor.frame.minX, page.lowerBound, step, line: line)
            XCTAssertLessThanOrEqual(send.frame.maxX, page.upperBound, step, line: line)
            XCTAssertEqual(editor.frame.width, room - 24, accuracy: 6, step, line: line)
            XCTAssertLessThanOrEqual(app.buttons["第 1 楼的操作"].firstMatch.frame.maxX, page.upperBound, step, line: line)
            XCTAssertTrue(send.isHittable, step, line: line)
            XCTAssertTrue(app.keyboards.firstMatch.exists, step, line: line)
            XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY + 2, step, line: line)
            XCTAssertEqual(target.label, whom, step, line: line)
            return editor.frame.width
        }
        let wide = fits("1-landscape")
        XCUIDevice.shared.orientation = .portrait
        let narrow = fits("2-upright")
        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertEqual(fits("3-landscape"), wide, accuracy: 1)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertEqual(fits("4-upright"), narrow, accuracy: 1)
        editor.typeText("big")
        XCTAssertEqual(editor.value as? String, text + "**big**")
        send.tap()
        see("回复已发送")
        let log = try await sent()
        XCTAssertEqual(log.count, 1, "\(log)")
        XCTAssertTrue(log.first?.contains("**big**") == true, "\(log)")
    }

    // MARK: Answering several people

    private var target: XCUIElement { app.staticTexts["reply-target"].firstMatch }
    private var editor: XCUIElement { app.textViews["reply-text"] }
    /// On a phone the choice is a sheet, in a wide window a popover without a header.
    private var isWide: Bool { app.windows.firstMatch.frame.width > 600 }

    private func person(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", "#\\d+ \(name)：.*")).firstMatch
    }

    private func openAnswer(_ topic: Int, floor: Int) {
        launch("t/\(topic)")
        see("Body of the topic")
        tap("写回复")
        signIn()
        waitForSheetToClose()
        answer(floor)
    }

    private func answer(_ floor: Int) {
        tap("第 \(floor) 楼的操作")
        app.buttons["回复"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
    }

    private func openPeople(with name: String = "ann", line: UInt = #line) {
        tap("加人", line: line)
        XCTAssertTrue(person(name).waitForExistence(timeout: 5), line: line)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), line: line)
        Thread.sleep(forTimeInterval: 1)
    }

    /// The keyboard has to come back and stay.
    private func closePeople(by label: String = "完成", with name: String = "ann", line: UInt = #line) {
        if isWide { app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.2)).tap() } else { app.buttons[label].firstMatch.tap() }
        XCTAssertTrue(person(name).waitForNonExistence(timeout: 5), line: line)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), line: line)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(app.keyboards.firstMatch.exists, line: line)
    }

    /// Floors and names in the list, from the top.
    private var listed: [String] {
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", "#\\d+ \\w+：.*")).allElementsBoundByIndex
            .sorted { $0.frame.minY < $1.frame.minY }.map { String($0.label.prefix { $0 != "：" }) }
    }

    private func sent() async throws -> [String] {
        try await get("/log").split(separator: "\n").map(String.init).filter { $0.contains(#""content""#) }
    }

    /// Choosing first and writing afterwards. A refused reply keeps the text and the people, and nothing is sent twice.
    func testAnswerSeveralPeople() async throws {
        openAnswer(201, floor: 4)
        XCTAssertTrue(target.label.hasPrefix("#4 bob："), target.label)
        openPeople()
        // Those who turned to me first, then the others by floor, each once and without myself.
        XCTAssertEqual(listed, ["#3 ann", "#4 bob", "#7 cat", "#1 fay", "#6 spammer", "#8 dan"])
        XCTAssertTrue(person("bob").isSelected)
        person("bob").tap()  // The last one stays
        XCTAssertTrue(person("bob").isSelected)
        person("cat").tap()
        person("ann").tap()
        XCTAssertTrue(person("cat").isSelected && person("ann").isSelected)
        shot("people-1-choosing")
        // The field is still empty, which must not lose anybody.
        closePeople()
        XCTAssertEqual(target.label, "回复 3 人：bob、cat、ann")
        shot("people-2-chosen")
        tap("收起键盘")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertEqual(target.label, "回复 3 人：bob、cat、ann")
        editor.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        editor.typeText("too fast")
        app.buttons["send-reply"].tap()
        see("You are replying too fast")
        XCTAssertEqual(editor.value as? String, "too fast")
        XCTAssertEqual(target.label, "回复 3 人：bob、cat、ann")
        shot("people-3-refused")
        try await Task.sleep(for: .seconds(2))
        var log = try await sent()
        XCTAssertEqual(log.count, 1, "\(log)")
        editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "- thanks\nall")
        tap("预览")
        let preview = app.textViews.matching(NSPredicate(format: "value CONTAINS '@bob @cat @ann' AND value CONTAINS 'thanks'")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        shot("people-4-preview")
        app.buttons["send-reply"].tap()
        see("回复已发送")
        XCTAssertTrue(app.buttons["写回复"].waitForExistence(timeout: 5))
        log = try await sent()
        XCTAssertEqual(log.count, 2, "\(log)")
        XCTAssertTrue(log.last?.contains(#""content": "@bob @cat @ann\r\n\r\n- thanks\r\n- all", "parent": """#) == true, "\(log)")
        // Nobody is left over for the next reply.
        answer(4)
        XCTAssertTrue(target.label.hasPrefix("#4 bob："), target.label)
        XCTAssertNotEqual(editor.value as? String, "- thanks\n- all")
    }

    /// In a wide window the list opens above the bar and covers neither the text nor whom it goes to.
    func testPeopleListLeavesBarFree() async throws {
        let screen = XCUIScreen.main.screenshot().image.size
        try XCTSkipIf(min(screen.width, screen.height) < 700)
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .portrait
        openAnswer(201, floor: 4)
        editor.typeText("same here")
        let isPerson = NSPredicate(format: "label MATCHES %@", "#\\d+ \\w+：.*")
        for (name, orientation) in [("portrait", UIDeviceOrientation.portrait), ("landscape", .landscapeLeft)] {
            XCUIDevice.shared.orientation = orientation
            sleep(2)
            // Where the bar will be under the list. Behind the list, its position is reported as it was with the keyboard.
            if app.keyboards.firstMatch.exists { tap("收起键盘") }
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), name)
            sleep(1)
            let bar = target.frame.minY
            XCTAssertLessThan(bar, editor.frame.minY, name)
            editor.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), name)
            sleep(1)
            shot("people-list-\(name)-0-writing")
            openPeople()
            shot("people-list-\(name)-1-open")
            // It must stay as it is, with everybody in it.
            for _ in 0..<3 {
                let list = app.scrollViews.containing(isPerson).firstMatch.frame
                let rows = app.buttons.matching(isPerson).allElementsBoundByIndex.map(\.frame)
                XCTAssertEqual(rows.count, 6, name)
                XCTAssertLessThanOrEqual(list.maxY, bar, name)
                XCTAssertGreaterThan(list.maxY, bar - 60, name)
                XCTAssertLessThan(list.height, 440, name)
                XCTAssertTrue(rows.allSatisfy { list.insetBy(dx: -1, dy: -1).contains($0) }, "\(name) \(list) \(rows)")
            }
            closePeople()
            XCTAssertEqual(editor.value as? String, "same here", name)
        }
    }

    /// Writing first, then adding and removing people. The last one left is answered as if chosen alone.
    func testAddPeopleWhileWriting() async throws {
        openAnswer(7, floor: 2)
        editor.typeText("same here")
        openPeople()
        person("ann").tap()
        closePeople(by: "关闭")
        XCTAssertEqual(editor.value as? String, "same here")
        XCTAssertEqual(target.label, "回复 2 人：bob、ann")
        // Closing the bar forgets the people and keeps the draft of that floor.
        app.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        answer(2)
        XCTAssertTrue(target.label.hasPrefix("#2 bob："), target.label)
        XCTAssertEqual(editor.value as? String, "same here")
        openPeople()
        person("ann").tap()
        person("bob").tap()
        person("ann").tap()  // The last one stays
        XCTAssertTrue(person("ann").isSelected)
        XCTAssertFalse(person("bob").isSelected)
        closePeople()
        XCTAssertTrue(target.label.hasPrefix("#1 ann："), target.label)
        app.buttons["send-reply"].tap()
        see("回复已发送")
        var log = try await sent()
        XCTAssertTrue(log.last?.contains(#""content": "@ann same here", "parent": "11""#) == true, "\(log)")

        answer(2)
        XCTAssertNotEqual(editor.value as? String, "same here")
        editor.typeText("both of you")
        openPeople()
        person("ann").tap()
        closePeople()
        app.buttons["send-reply"].tap()
        see("@bob @ann both of you")
        log = try await sent()
        XCTAssertEqual(log.count, 2, "\(log)")
        XCTAssertTrue(log.last?.contains(#""content": "@bob @ann both of you", "parent": """#) == true, "\(log)")
    }

    /// Nobody is answered without being in the list: blocking takes a chosen person away, and the user is never offered.
    func testBlockedAndOwnReplies() async throws {
        openAnswer(201, floor: 4)
        openPeople()
        person("ann").tap()
        person("cat").tap()
        closePeople()
        XCTAssertEqual(target.label, "回复 3 人：bob、ann、cat")
        tap("收起键盘")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        tap("第 3 楼的操作")
        tap("屏蔽 ann")
        see("已屏蔽 ann")
        XCTAssertEqual(target.label, "回复 2 人：bob、cat")
        openPeople(with: "bob")
        XCTAssertEqual(listed, ["#4 bob", "#7 cat", "#1 fay", "#6 spammer", "#8 dan"])
        shot("people-5-blocked")
        closePeople(with: "bob")
        editor.typeText("both")
        app.buttons["send-reply"].tap()
        see("回复已发送")
        var log = try await sent()
        XCTAssertTrue(log.last?.contains(#""content": "@bob @cat both", "parent": """#) == true, "\(log)")

        answer(2)
        XCTAssertTrue(target.label.hasPrefix("#2 me："), target.label)
        openPeople(with: "bob")
        XCTAssertFalse(person("me").exists)
        person("bob").tap()
        XCTAssertTrue(person("bob").isSelected)
        closePeople(with: "bob")
        XCTAssertTrue(target.label.hasPrefix("#4 bob："), target.label)
        editor.typeText("one")
        app.buttons["send-reply"].tap()
        see("回复已发送")
        log = try await sent()
        XCTAssertEqual(log.count, 2, "\(log)")
        XCTAssertTrue(log.last?.contains(#""content": "@bob one", "parent": "305""#) == true, "\(log)")
    }

    /// The list shows ann with another reply than the one being answered. Taking her away and back must not change the floor.
    func testAnsweredFloorStays() async throws {
        openAnswer(201, floor: 5)
        XCTAssertTrue(target.label.hasPrefix("#5 ann："), target.label)
        openPeople()
        person("bob").tap()
        person("ann").tap()
        XCTAssertFalse(person("ann").isSelected)
        person("ann").tap()
        person("bob").tap()
        XCTAssertTrue(person("ann").isSelected)
        closePeople()
        XCTAssertTrue(target.label.hasPrefix("#5 ann："), target.label)
        editor.typeText("yes")
        app.buttons["send-reply"].tap()
        see("回复已发送")
        let log = try await sent()
        XCTAssertEqual(log.count, 1, "\(log)")
        XCTAssertTrue(log.last?.contains(#""content": "@ann yes", "parent": "306""#) == true, "\(log)")
    }

    // MARK: Naming people with @

    private func mention(_ name: String) -> XCUIElement { app.buttons["提及 \(name)"].firstMatch }

    /// Who is offered, in reading order.
    private var mentions: [String] {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '提及 '")).allElementsBoundByIndex
            .map { ($0.frame, String($0.label.dropFirst(3))) }.sorted { ($0.0.minY, $0.0.minX) < ($1.0.minY, $1.0.minX) }.map(\.1)
    }

    private func expectMentions(_ names: [String], line: UInt = #line) {
        let end = Date(timeIntervalSinceNow: 5)
        while mentions != names, Date() < end { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertEqual(mentions, names, line: line)
    }

    /// Keys take effect a moment after they were typed.
    private func expectText(_ text: String, line: UInt = #line) {
        let end = Date(timeIntervalSinceNow: 5)
        while editor.value as? String != text, Date() < end { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertEqual(editor.value as? String, text, line: line)
    }

    private func openReply(_ topic: Int) {
        launch("t/\(topic)")
        see("Body of the topic")
        tap("写回复")
        signIn()
        waitForSheetToClose()
        tap("写回复")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
    }

    /// Two people in a reply to the topic, without choosing a floor first.
    func testMentionInReplyToTopic() async throws {
        openReply(201)
        editor.typeText("@")
        // Whoever replied last comes first, each once and without myself.
        expectMentions(["dan", "cat", "spammer", "ann", "bob", "fay"])
        shot("mention-1-all")
        // They must cover neither the text nor its buttons.
        let popup = app.descendants(matching: .any)["mentions"].firstMatch.frame
        XCTAssertLessThanOrEqual(popup.maxY, editor.frame.minY)
        XCTAssertGreaterThan(popup.maxY, editor.frame.minY - 60)
        editor.typeText("AN")
        expectMentions(["ann", "dan"])
        shot("mention-2-filtered")
        mention("ann").tap()
        expectMentions([])
        XCTAssertEqual(editor.value as? String, "@ann ")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        editor.typeText("@b")
        expectMentions(["bob"])
        mention("bob").tap()
        XCTAssertEqual(editor.value as? String, "@ann @bob ")
        editor.typeText("thanks")
        shot("mention-3-written")
        tap("预览")
        let preview = app.textViews.matching(NSPredicate(format: "value CONTAINS '@ann @bob thanks'")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        app.buttons["send-reply"].tap()
        see("回复已发送")
        let log = try await sent()
        XCTAssertEqual(log.count, 1, "\(log)")
        XCTAssertTrue(log.last?.contains(#""content": "@ann @bob thanks", "parent": """#) == true, "\(log)")
    }

    /// Naming somebody else does not change whom a reply answers, and a refused reply keeps everything.
    func testMentionInAnswer() async throws {
        openAnswer(201, floor: 4)
        editor.typeText("too fast @")
        expectMentions(["dan", "cat", "spammer", "ann", "fay"])  // bob is being answered
        shot("mention-4-answer")
        editor.typeText("fa")
        mention("fay").tap()
        XCTAssertEqual(editor.value as? String, "too fast @fay ")
        XCTAssertTrue(target.label.hasPrefix("#4 bob："), target.label)
        app.buttons["send-reply"].tap()
        see("You are replying too fast")
        XCTAssertEqual(editor.value as? String, "too fast @fay ")
        XCTAssertTrue(target.label.hasPrefix("#4 bob："), target.label)
        editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 14) + "see @fay")
        expectMentions(["fay"])  // A name written by hand, sent as it is
        app.buttons["send-reply"].tap()
        see("回复已发送")
        let log = try await sent()
        XCTAssertEqual(log.count, 2, "\(log)")
        XCTAssertTrue(log.last?.contains(#""content": "@bob see @fay", "parent": "305""#) == true, "\(log)")
    }

    /// Text that only looks like a name, and names nobody picked.
    func testMentionNotPicked() async throws {
        openReply(201)
        editor.typeText("me@")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(mentions, [])
        editor.typeText("b.c @")
        XCTAssertTrue(mention("ann").waitForExistence(timeout: 5))
        XCTAssertFalse(mention("me").exists)
        editor.typeText("nobody")
        expectMentions([])
        app.buttons["send-reply"].tap()
        see("回复已发送")
        let log = try await sent()
        XCTAssertTrue(log.last?.contains(#""content": "me@b.c @nobody", "parent": """#) == true, "\(log)")
    }

    /// Whoever is blocked while the topic is open is no longer offered, not even its author.
    func testMentionWithoutBlocked() async throws {
        openReply(201)
        editor.typeText("@")
        expectMentions(["dan", "cat", "spammer", "ann", "bob", "fay"])
        editor.typeText(XCUIKeyboardKey.delete.rawValue)
        tap("收起键盘")  // The empty bar closes
        for (floor, name) in [(6, "spammer"), (5, "ann")] {  // ann wrote the topic
            tap("第 \(floor) 楼的操作")
            tap("屏蔽 \(name)")
            see("已屏蔽 \(name)")
        }
        tap("写回复")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        editor.typeText("@")
        expectMentions(["dan", "cat", "bob", "fay"])
        shot("mention-6-blocked")
        editor.typeText("an")
        expectMentions(["dan"])
    }

    /// With a real keyboard. Without people to pick, the keys do what they always did.
    func testMentionKeys() async throws {
        // The simulator gets neither XCTest's constant for Return nor any Escape, so Escape has to be tried on a Mac.
        let returnKey = "\n"
        openReply(201)
        editor.typeText("@")
        expectMentions(["dan", "cat", "spammer", "ann", "bob", "fay"])
        editor.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(mention("cat").isSelected)
        shot("mention-5-keys")
        editor.typeKey(.downArrow, modifierFlags: [])
        editor.typeKey(.upArrow, modifierFlags: [])
        editor.typeKey(returnKey, modifierFlags: [])
        expectText("@cat ")
        editor.typeKey("z", modifierFlags: .command)
        expectText("@")
        editor.typeKey("z", modifierFlags: [.command, .shift])
        expectText("@cat ")
        editor.typeText("@fa")
        expectMentions(["fay"])
        editor.typeKey(.tab, modifierFlags: [])
        expectText("@cat @fay ")
        editor.typeText("so")
        editor.typeKey(returnKey, modifierFlags: [])
        expectText("@cat @fay so\n")
        editor.typeText("@b")
        expectMentions(["bob"])
        editor.typeKey(returnKey, modifierFlags: .command)
        // What the site got counts. Other tests look for the notice, which is soon gone.
        var log: [String] = []
        for _ in 0..<50 where log.isEmpty {
            try await Task.sleep(for: .seconds(0.2))
            log = try await sent()
        }
        try await Task.sleep(for: .seconds(2))
        log = try await sent()
        XCTAssertEqual(log.count, 1, "\(log)")
        XCTAssertTrue(log.last?.contains(#""path": "/t/201", "ok": true, "content": "@cat @fay so\r\n@b", "parent": """#) == true, "\(log)")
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
        XCTAssertFalse(app.buttons["search-topics"].exists)
        search.typeText("\n")  // Nothing to submit here
        XCTAssertTrue(search.exists)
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

    private func result(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    func testSearchTopics() async throws {
        let screen = XCUIScreen.main.screenshot().image.size, isWide = min(screen.width, screen.height) >= 700
        if isWide { XCUIDevice.shared.orientation = .landscapeLeft }
        launch("drawer")
        tap("登录")
        signIn()
        waitForSheetToClose()
        XCTAssertTrue(app.buttons["账号"].firstMatch.waitForExistence(timeout: 10))
        tap("搜索")
        let field = app.textFields["搜索节点和主题"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("lamp")
        XCTAssertTrue(app.buttons["search-topics"].waitForExistence(timeout: 5))
        sleep(2)
        shot("search-sheet")
        var log = try await get("/log")
        XCTAssertFalse(log.contains("/api/search"), log)  // Nothing leaves the device while typing
        field.typeText("\n")
        XCTAssertTrue(result("Topic 0 about lamp").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["搜索结果由 sov2ex.com 提供"].exists)
        XCTAssertTrue(result("回复 · A reply with lamp in it").exists)
        XCTAssertTrue(result("Some lamp & more <b>").exists)
        sleep(1)
        shot("search")
        app.buttons["最新"].tap()
        let first = result("New 0 about lamp"), last = result("New 24 about lamp")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        // On an iPad the list is on the left, beside the page.
        func swipe(_ from: CGFloat, _ to: CGFloat) {
            let x = isWide ? result("about lamp").frame.midX / app.frame.width : 0.5
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: from)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: to)))
        }
        for _ in 0..<15 where !last.exists { swipe(0.8, 0.3) }
        XCTAssertTrue(last.exists)
        shot("search-end")
        for _ in 0..<15 where !(first.exists && first.isHittable) { swipe(0.4, 0.9) }
        first.tap()
        see("Body of the topic")
        sleep(1)
        shot("search-topic")
        if !isWide { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        log = try await get("/log")
        let asked = log.split(separator: "\n").filter { $0.contains("/api/search") }
        XCTAssertEqual(asked.count, 3, log)  // Coming back does not search again
        XCTAssertTrue(asked.allSatisfy { $0.contains(#""q": "lamp""#) && $0.contains(#""cookie": null"#) }, log)
        XCTAssertTrue(asked[0].contains(#""sort": "sumup", "start": "0""#), log)
        XCTAssertTrue(asked[2].contains(#""sort": "created", "start": "20""#), log)
        if isWide { XCUIDevice.shared.orientation = .portrait }
    }

    func testSearchProblems() async throws {
        launch("search/nothing")
        see("没有找到相关主题")
        shot("search-nothing")
        for (words, problem) in [("busy", "请求太频繁，过一会儿再试"), ("broken", "搜索暂时不可用，过一会儿再试"), ("offline", "连不上 sov2ex.com，请检查网络")] {
            app.terminate()
            launch("search/" + words)
            see(problem)
            shot("search-" + words)
            if words == "offline" { continue }
            tap("重试")
            XCTAssertTrue(result("Topic 0 about \(words)").waitForExistence(timeout: 10), words)
        }

        // The next page fails once.
        app.terminate()
        launch("search/halfway")
        XCTAssertTrue(result("Topic 0 about halfway").waitForExistence(timeout: 10))
        for _ in 0..<12 where !(app.buttons["重试"].exists && app.buttons["重试"].isHittable) { app.swipeUp() }
        see("搜索暂时不可用，过一会儿再试")
        shot("search-halfway")
        tap("重试")
        for _ in 0..<5 where !result("Topic 24 about halfway").exists { app.swipeUp() }
        XCTAssertTrue(result("Topic 24 about halfway").exists)

        // The answer in the first order comes last.
        app.terminate()
        launch("search/slow")
        tap("最新")
        XCTAssertTrue(result("New 0 about slow").waitForExistence(timeout: 10))
        sleep(5)
        XCTAssertTrue(result("New 0 about slow").exists)
        XCTAssertFalse(result("Topic 0 about slow").exists)

        XCTAssertTrue(result("New 1 about slow").exists)
        app.terminate()
        app.launchArguments = app.launchArguments.map { $0 == "()" ? "(spammer)" : $0 }
        app.launchEnvironment["X2VE_ROUTE"] = "search/lamp"
        app.launch()
        XCTAssertTrue(result("Topic 2 about lamp").waitForExistence(timeout: 10))
        XCTAssertFalse(result("Topic 1 about lamp").exists)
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
