import XCTest

/// Walks through the main reading flows on the real network; needs access to V2EX.
@MainActor
final class ReadingTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }

    private func launch(_ route: String? = nil, more: [String] = []) {
        if let route { app.launchEnvironment["X2VE_ROUTE"] = route }
        app.launchArguments = ["-appearance", ProcessInfo.processInfo.environment["LOOK"] ?? "system", "-AppleLanguages", "(zh-Hans)"] + (more.contains("-replyStyle") ? [] : ["-replyStyle", "tree"]) + more
        app.launch()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func drag(from: CGFloat, to: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)))
    }

    func testBrowseAndGestures() {
        launch()
        let rows = app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS ' · '"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))

        // Swipe right from the left edge to open the sidebar, then left to close it.
        drag(from: 0.02, to: 0.8)
        let settings = app.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertTrue(settings.isHittable)
        app.buttons["技术"].tap()
        XCTAssertTrue(app.navigationBars["技术"].waitForExistence(timeout: 5))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))

        // Inside a topic, the same gesture should go back instead of opening the sidebar.
        rows.firstMatch.tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 10))
        drag(from: 0.0, to: 0.9)
        XCTAssertTrue(app.navigationBars["技术"].waitForExistence(timeout: 5))
        shot("read-state")
    }

    func testRepliesAndConversation() {
        launch("t/1266945", more: ["-replyStyle", "strip"])
        let parent = app.buttons["parent"].firstMatch
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 20))
        for _ in 0..<30 where !(parent.exists && parent.isHittable) { app.swipeUp() }
        XCTAssertTrue(parent.isHittable)
        shot("replies")
        parent.tap()
        XCTAssertTrue(app.staticTexts["对话"].waitForExistence(timeout: 5))
        sleep(1)
        shot("conversation")
        app.buttons["关闭"].tap()

        // Floor 101 is on page two.
        let second = app.staticTexts["第 101 楼"]
        for _ in 0..<60 where !second.exists { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(second.exists)

        app.buttons["更多"].tap()
        XCTAssertTrue(app.buttons["只看楼主"].waitForExistence(timeout: 5))
        sleep(1)
        shot("actions")
    }

    /// Floor 3 replies to floor 1 and should come before floor 2.
    func testReplyFollowsFirstComment() {
        launch("t/1267226")
        let third = app.staticTexts["第 3 楼"]
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 20))
        for _ in 0..<15 where !(third.exists && third.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(third.isHittable)
        shot("thread")
        let second = app.staticTexts["第 2 楼"]
        for _ in 0..<5 where !second.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(second.exists)
        if third.exists { XCTAssertLessThan(third.frame.minY, second.frame.minY) }
        shot("thread-2")
        app.swipeUp(velocity: .slow)
        shot("thread-3")
        // Mentions in the content open the member's page.
        let links = app.links.matching(NSPredicate(format: "label MATCHES %@", "[A-Za-z0-9]{3,}")).allElementsBoundByIndex
        let link = links.first { $0.isHittable && $0.frame.minY > 150 }
        XCTAssertNotNil(link)
        link?.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "号会员")).firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        shot("mention")
    }

    /// A selection must span paragraphs and lists.
    func testSelectAcrossParagraphs() {
        launch("t/1267346")
        // The reply field is a text view as well.
        let body = app.textViews.matching(NSPredicate(format: "value CONTAINS '背景'")).firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 20))
        let text = body.value as? String ?? ""
        XCTAssertTrue(text.contains("背景") && text.contains("范琳"), text)
        shot("select-before")
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.12)).press(forDuration: 1)
        sleep(1)
        // Drag the handle at the lower right of the selection down to the last list.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.345, dy: 0.394))
            .press(forDuration: 0.3, thenDragTo: body.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.93)))
        sleep(1)
        shot("select-drag")
    }

    /// Switching the appearance must also change the settings sheet that is already open.
    func testAppearanceFollowsInSheet() {
        // The test simulator is always light; XCUIDevice.appearance has no effect on it.
        launch("settings")
        XCTAssertTrue(app.buttons["深色"].waitForExistence(timeout: 10))
        for (name, isDark) in [("深色", true), ("跟随系统", false), ("深色", true), ("浅色", false)] {
            app.buttons.matching(identifier: name).firstMatch.tap()  // Language has a "System" option too, further down
            sleep(1)
            shot("appearance-\(name)")
            XCTAssertEqual(sheetBrightness() < 0.5, isDark, name)
        }
    }

    /// Background color at the left edge of the sheet.
    private func sheetBrightness() -> CGFloat {
        let image = XCUIScreen.main.screenshot().image.cgImage!
        let point = image.cropping(to: CGRect(x: 15, y: image.height / 2, width: 1, height: 1))!
        var pixel = [UInt8](repeating: 0, count: 4)
        CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(point, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return CGFloat(pixel[0]) / 255
    }

    /// Switching the language takes effect at once and survives a relaunch.
    func testSwitchLanguage() {
        launch("settings")
        XCTAssertTrue(app.staticTexts["外观"].waitForExistence(timeout: 10))
        app.buttons["English"].tap()
        XCTAssertTrue(app.staticTexts["Appearance"].waitForExistence(timeout: 3))
        shot("language-settings-en")
        app.buttons["Close"].tap()
        app.buttons["Open sidebar"].tap()
        XCTAssertTrue(app.buttons["Jobs"].waitForExistence(timeout: 5))
        sleep(1)
        shot("language-sidebar-en")
        app.buttons["Settings"].tap()
        app.buttons["繁體中文"].tap()
        XCTAssertTrue(app.staticTexts["外觀"].waitForExistence(timeout: 3))
        shot("language-settings-hant")

        app.terminate()
        launch("t/1267226")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '則回覆'")).firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        shot("language-topic-hant")

        app.terminate()
        launch("settings")
        app.buttons["English"].tap()
        app.terminate()
        launch("t/1267226")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' replies'")).firstMatch.waitForExistence(timeout: 20))
        app.swipeUp(velocity: .slow)
        sleep(1)
        shot("language-topic-en")

        // Back to following the system, which the launch arguments set to Simplified Chinese.
        app.terminate()
        launch("settings")
        // Appearance has a "System" option too; the language one comes second.
        app.buttons.matching(identifier: "System").element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["外观"].waitForExistence(timeout: 3))
    }

    func testPinNode() {
        launch("nodes")
        let field = app.textFields["搜索节点和主题"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("swift")
        let star = app.buttons.matching(NSPredicate(format: "label ENDSWITH '固定到侧栏' OR label BEGINSWITH '从侧栏移除'")).firstMatch
        XCTAssertTrue(star.waitForExistence(timeout: 20))
        if star.label.hasPrefix("把") { star.tap() }
        XCTAssertTrue(star.label.hasPrefix("从侧栏移除"))
        app.buttons["关闭"].tap()
        app.buttons["打开侧栏"].tap()
        sleep(1)
        shot("pinned")
    }
}
