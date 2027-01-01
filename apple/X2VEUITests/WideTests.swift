import XCTest

/// The three-column layout of wide windows, on the real network. Skipped on phones.
@MainActor
final class WideTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        let screen = XCUIScreen.main.screenshot().image.size  // The test runner itself is a phone app even on an iPad
        try XCTSkipIf(min(screen.width, screen.height) < 700)
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    // Not async: that would hang after a failure until the time is up.
    override nonisolated func tearDown() { MainActor.assumeIsolated { XCUIDevice.shared.orientation = .portrait } }

    private func launch(_ route: String? = nil) {
        if let route { app.launchEnvironment["X2VE_ROUTE"] = route }
        // Empty values hide what earlier tests saved, such as a list that exists on the mock site only.
        app.launchArguments = ["-appearance", ProcessInfo.processInfo.environment["LOOK"] ?? "system", "-AppleLanguages", "(zh-Hans)",
                               "-account", "", "-blocked", "()", "-pinned", "", "-siteNodes", "", "-feed", "", "-replyStyle", "tree"]
        app.launch()
    }

    private func shot(_ name: String) {
        sleep(2)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private var rows: [XCUIElement] {
        app.buttons.matching(NSPredicate(format: "label CONTAINS ' · '")).allElementsBoundByIndex.filter(\.isHittable)
    }

    /// Actions open beside the button that was tapped, wherever it is; against the mock site.
    func testMenusBesideButtons() throws {
        app.launchEnvironment["X2VE_HOST"] = "http://127.0.0.1:8378"
        launch("t/100")
        let more = app.buttons["更多"].firstMatch, copy = app.buttons["复制链接"], reply = app.buttons["回复"].firstMatch
        XCTAssertTrue(app.buttons["写回复"].waitForExistence(timeout: 20))  // Comes with the topic; the first reply may be far below
        func drag(from: CGFloat, to: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: from))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: to)))
        }
        /// Scrolls to the replies if none is in view: down first, then back up in case it went past them.
        func buttonsInView() -> [XCUIElement] {
            for step in 0...24 {
                let found = app.buttons.matching(NSPredicate(format: "label ENDSWITH '楼的操作'")).allElementsBoundByIndex.filter(\.isHittable)
                if !found.isEmpty { return found }
                if step < 12 { drag(from: 0.8, to: 0.3) } else { drag(from: 0.3, to: 0.8) }
                sleep(1)
            }
            return []
        }
        func close(_ item: XCUIElement) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5)).tap()
            XCTAssertTrue(item.waitForNonExistence(timeout: 5))
            sleep(1)
        }
        let corner = more.frame
        more.tap()
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        shot("menu-0-topic")
        XCTAssertLessThan(copy.frame.minY, 400)
        XCTAssertGreaterThan(copy.frame.maxX, corner.minX - 40)
        close(copy)
        // A tap while the popover closes may be lost, but the next one has to work.
        more.tap()
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5)).tap()
        app.buttons["设置"].firstMatch.tap()
        sleep(1)
        let done = app.buttons["关闭"].firstMatch
        if !done.exists { app.buttons["设置"].firstMatch.tap() }
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        sleep(1)
        for round in 1...4 {
            let buttons = buttonsInView()
            let button = try XCTUnwrap(round.isMultiple(of: 2) ? buttons.first : buttons.last, "Round \(round): no reply button in view, even after scrolling")
            let frame = button.frame
            button.tap()
            XCTAssertTrue(reply.waitForExistence(timeout: 5))
            shot("menu-\(round)-reply")
            let block = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '屏蔽 '")).firstMatch
            let menu = reply.frame.union(block.frame)
            XCTAssertTrue(menu.insetBy(dx: -60, dy: -60).intersects(frame), "\(menu) \(frame)")
            close(reply)
            drag(from: 0.8, to: 0.45)
            sleep(2)
        }
    }

    /// Without enough room the system moves buttons into a menu of its own.
    func testSidebarButtonsFit() {
        for (scale, width, named) in [(1.0, 170, false), (1.0, 190, true), (1.22, 185, false), (1.22, 200, true), (1.22, 170, false)] {
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-sidebarWidth", "<real>\(width)</real>", "-textScale", "<real>\(scale)</real>"]
            app.launch()
            XCTAssertTrue(app.buttons["技术"].firstMatch.waitForExistence(timeout: 20))
            XCTAssertTrue(app.buttons["搜索"].firstMatch.waitForExistence(timeout: 5), "\(scale) \(width)")
            XCTAssertEqual(app.staticTexts["x2ve"].firstMatch.exists, named, "\(scale) \(width)")
            shot("fit-\(Int(scale * 100))-\(width)")
        }
    }

    func testSidebarSize() {
        launch()
        let handle = app.buttons["调整侧栏大小"], row = app.buttons["技术"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS ' · '")).firstMatch.waitForExistence(timeout: 20))
        func drag(_ distance: CGFloat) {
            let from = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: distance, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(1)
        }
        drag(400)  // Whatever an earlier run left
        XCTAssertGreaterThan(row.frame.width, 260)
        shot("size-1-wide")
        drag(-100)
        var named = row.frame.width
        XCTAssertTrue((150...240).contains(named), "\(named)")
        shot("size-2-named")
        handle.doubleTap()
        sleep(1)
        XCTAssertLessThan(row.frame.width, 80)
        XCTAssertTrue(row.isHittable)
        shot("size-3-icons")
        app.terminate()
        launch()
        XCTAssertTrue(handle.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS ' · '")).firstMatch.waitForExistence(timeout: 20))
        XCTAssertLessThan(row.frame.width, 80)
        handle.doubleTap()
        sleep(1)
        XCTAssertEqual(row.frame.width, named, accuracy: 2)
        drag(-300)
        XCTAssertLessThan(row.frame.width, 80)
        row.tap()
        // A finger lands on either side of the edge, moves quickly, and rarely goes straight.
        handle.doubleTap()
        sleep(1)
        let window = app.coordinate(withNormalizedOffset: .zero)
        for (round, offset) in [-20.0, -8, 0, 6, 14, 21].enumerated() {
            for (distance, name) in [(90.0, "wider"), (-90.0, "narrower")] {
                let before = row.frame.width, from = window.withOffset(CGVector(dx: handle.frame.maxX + offset, dy: 260 + 60 * Double(round)))
                from.press(forDuration: 0.01, thenDragTo: from.withOffset(CGVector(dx: distance, dy: 25)), withVelocity: .fast, thenHoldForDuration: 0)
                sleep(1)
                let change = row.frame.width - before
                XCTAssertGreaterThan(distance > 0 ? change : -change, 40, "\(name) from \(offset)")
            }
        }
        shot("size-4-dragged")
        // Also after hiding and showing the sidebar.
        let toggle = app.buttons.matching(NSPredicate(format: "identifier == 'ToggleSidebar' OR label CONTAINS '边栏' OR label CONTAINS 'Sidebar'")).firstMatch
        toggle.tap()
        sleep(1)
        toggle.tap()
        sleep(1)
        let shown = row.frame.width, again = window.withOffset(CGVector(dx: handle.frame.maxX + 14, dy: 400))
        again.press(forDuration: 0.01, thenDragTo: again.withOffset(CGVector(dx: 80, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(1)
        XCTAssertGreaterThan(row.frame.width - shown, 40)
        drag(170 - handle.frame.maxX)  // The least width with names
        shot("size-5-least")
        named = row.frame.width
        // Next to the edge the list still scrolls and its rows can be tapped.
        let topic = rows[2], top = topic.frame.minY
        let side = window.withOffset(CGVector(dx: handle.frame.maxX + 12, dy: 600))
        side.press(forDuration: 0.01, thenDragTo: side.withOffset(CGVector(dx: 6, dy: -200)))
        sleep(1)
        XCTAssertTrue(!topic.exists || topic.frame.minY < top - 100)
        window.withOffset(CGVector(dx: handle.frame.maxX + 14, dy: rows[1].frame.midY)).tap()
        XCTAssertTrue(app.buttons["更多"].firstMatch.waitForExistence(timeout: 20))
        drag(-300)
        // The width once failed to follow now and then.
        for round in 1...8 {
            handle.doubleTap()
            sleep(1)
            if round.isMultiple(of: 2) { XCTAssertLessThan(row.frame.width, 80, "\(round)") } else { XCTAssertEqual(row.frame.width, named, accuracy: 2, "\(round)") }
        }
        handle.doubleTap()
    }

    /// The sidebar marks a list only while the column beside it shows that list; against the mock site.
    func testSidebarFollowsList() async throws {
        let host = "http://127.0.0.1:8378"
        _ = try await URLSession.shared.data(from: URL(string: host + "/reset")!)
        app.launchEnvironment["X2VE_HOST"] = host
        launch()
        let handle = app.buttons["调整侧栏大小"], hot = app.buttons["最热"].firstMatch, account = app.buttons["账号"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 20))
        /// Other columns have selected buttons of their own, such as the order of search results.
        func marked() -> [String] {
            app.buttons.matching(NSPredicate(format: "isSelected == true")).allElementsBoundByIndex.filter { $0.frame.maxX <= handle.frame.midX }.map(\.label)
        }
        func backToHot(line: UInt = #line) {
            hot.tap()
            XCTAssertTrue(app.navigationBars["最热"].waitForExistence(timeout: 10), line: line)
            XCTAssertEqual(marked(), ["最热"], line: line)
        }
        backToHot()  // Whatever an earlier run left

        // A page beside the list changes nothing.
        let topic = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Mock topic'")).firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout: 20))
        topic.tap()
        XCTAssertTrue(app.buttons["更多"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(marked(), ["最热"])
        shot("follow-1-topic")

        app.buttons["搜索"].firstMatch.tap()
        let words = app.textFields["搜索节点和主题"]
        XCTAssertTrue(words.waitForExistence(timeout: 10))
        words.tap()
        words.typeText("lamp\n")
        XCTAssertTrue(app.navigationBars["lamp"].waitForExistence(timeout: 10))
        XCTAssertTrue(words.waitForNonExistence(timeout: 5))
        XCTAssertEqual(marked(), [])
        shot("follow-2-search")
        backToHot()
        shot("follow-3-back")

        app.buttons["登录"].firstMatch.tap()
        for (field, text) in [(app.textFields["用户名"], "me"), (app.secureTextFields["密码"], "right"), (app.textFields["图中的验证码"], "abcd")] {
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText(text)
        }
        let submit = app.buttons["submit-signin"]
        await fulfillment(of: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: submit)], timeout: 20)  // The captcha has to load
        submit.tap()
        XCTAssertTrue(account.waitForExistence(timeout: 20))
        XCTAssertTrue(submit.waitForNonExistence(timeout: 15))
        for name in ["收藏", "提醒"] {
            account.tap()
            let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            item.tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 10))
            XCTAssertTrue(item.waitForNonExistence(timeout: 5))
            XCTAssertEqual(marked(), [], name)
            shot("follow-4-" + name)
            backToHot()
        }
    }

    func testColumns() {
        launch()
        XCTAssertTrue(app.staticTexts["选择一个主题"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["技术"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS ' · '")).firstMatch.waitForExistence(timeout: 20))
        shot("wide-1-start")
        let more = app.buttons["更多"].firstMatch
        rows[1].tap()
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        shot("wide-2-topic")
        // Another topic takes the place of the first one, so there is nothing to go back to.
        rows[3].tap()
        sleep(3)
        shot("wide-3-other")
        XCTAssertFalse(app.buttons["BackButton"].exists)
        // Choosing another list keeps the page open.
        app.buttons["技术"].firstMatch.tap()
        sleep(3)
        XCTAssertTrue(more.exists)
        shot("wide-4-list")
        more.tap()
        XCTAssertTrue(app.buttons["复制链接"].waitForExistence(timeout: 5))
        shot("wide-5-more")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.95)).tap()
        XCTAssertTrue(app.buttons["复制链接"].waitForNonExistence(timeout: 5))
        sleep(1)
        app.buttons["设置"].firstMatch.tap()
        shot("wide-6-settings")
        app.buttons["关闭"].firstMatch.tap()
        sleep(1)
        XCUIDevice.shared.orientation = .portrait
        shot("wide-7-portrait")
        XCTAssertTrue(more.isHittable)
    }

    private enum SidebarPlace: String { case away, beside, over }

    /// Where the sidebar comes to rest, next to a list from the mock site.
    private func expectSidebar(_ expected: SidebarPlace, _ step: String, line: UInt = #line) {
        let row = app.buttons["技术"].firstMatch, topic = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Mock topic'")).firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout: 20), step, line: line)
        shot("turn-\(step)")  // Waits for the screen to settle
        let isShown = row.exists && row.isHittable
        let place: SidebarPlace = !isShown ? .away : topic.frame.minX >= app.buttons["调整侧栏大小"].frame.maxX - 12 ? .beside : .over
        XCTAssertEqual(place.rawValue, expected.rawValue, step, line: line)
    }

    private var sidebarToggle: XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'ToggleSidebar' OR label ENDSWITH '边栏'")).firstMatch
    }

    /// The sidebar leaves when it would cover the list and returns once it has room of its own.
    func testSidebarAfterTurning() {
        app.launchEnvironment["X2VE_HOST"] = "http://127.0.0.1:8378"
        XCUIDevice.shared.orientation = .portrait
        launch()
        expectSidebar(.away, "1-upright")
        // Also when it has not been open before.
        XCUIDevice.shared.orientation = .landscapeLeft
        expectSidebar(.beside, "2-landscape")
        XCUIDevice.shared.orientation = .portrait
        expectSidebar(.away, "3-upright")
        sidebarToggle.tap()
        expectSidebar(.over, "4-opened")
        app.buttons["技术"].firstMatch.tap()
        expectSidebar(.away, "5-chosen")
        XCUIDevice.shared.orientation = .landscapeRight
        expectSidebar(.beside, "6-landscape")
        XCUIDevice.shared.orientation = .portrait
        expectSidebar(.away, "7-upright")
        app.terminate()

        XCUIDevice.shared.orientation = .landscapeLeft
        launch()
        expectSidebar(.beside, "8-started-in-landscape")
        // Hidden by hand, it stays away until the screen is turned.
        sidebarToggle.tap()
        expectSidebar(.away, "9-hidden")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Mock topic'")).firstMatch.tap()
        let more = app.buttons["更多"].firstMatch, copy = app.buttons["复制链接"]
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        more.tap()
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.95)).tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
        expectSidebar(.away, "10-still-hidden")
        sidebarToggle.tap()
        expectSidebar(.beside, "11-shown")
    }

    /// The keyboard leaves an upright screen wider than high, which must not bring the sidebar.
    func testSidebarWhileWriting() async throws {
        let host = "http://127.0.0.1:8378"
        _ = try await URLSession.shared.data(from: URL(string: host + "/reset")!)
        app.launchEnvironment["X2VE_HOST"] = host
        XCUIDevice.shared.orientation = .portrait
        launch("t/7")
        let reply = app.buttons["写回复"].firstMatch, send = app.buttons["submit-signin"], keyboard = app.keyboards.firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 20))
        reply.tap()  // Signed out, so this asks to sign in first
        for (field, text) in [(app.textFields["用户名"], "me"), (app.secureTextFields["密码"], "right"), (app.textFields["图中的验证码"], "abcd")] {
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText(text)
        }
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: send)
        await fulfillment(of: [ready], timeout: 20)
        send.tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: 15))
        if !keyboard.waitForExistence(timeout: 3) { reply.tap() }
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        expectSidebar(.away, "writing-1-upright")
        XCUIDevice.shared.orientation = .landscapeLeft
        expectSidebar(.beside, "writing-2-landscape")
        XCUIDevice.shared.orientation = .portrait
        expectSidebar(.away, "writing-3-upright")
        XCTAssertTrue(keyboard.exists)
    }
}
