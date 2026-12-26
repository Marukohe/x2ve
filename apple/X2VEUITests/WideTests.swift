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

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ route: String? = nil) {
        if let route { app.launchEnvironment["X2VE_ROUTE"] = route }
        app.launchArguments = ["-appearance", ProcessInfo.processInfo.environment["LOOK"] ?? "system", "-AppleLanguages", "(zh-Hans)",
                               "-account", "", "-blocked", "()"]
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
        let named = row.frame.width
        XCTAssertTrue((150...240).contains(named), "\(named)")
        shot("size-2-named")
        handle.tap()
        sleep(1)
        XCTAssertLessThan(row.frame.width, 80)
        XCTAssertTrue(row.isHittable)
        shot("size-3-icons")
        app.terminate()
        launch()
        XCTAssertTrue(handle.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS ' · '")).firstMatch.waitForExistence(timeout: 20))
        XCTAssertLessThan(row.frame.width, 80)
        handle.tap()
        sleep(1)
        XCTAssertEqual(row.frame.width, named, accuracy: 2)
        drag(-300)
        XCTAssertLessThan(row.frame.width, 80)
        row.tap()
        // The width once failed to follow now and then.
        for round in 1...8 {
            handle.tap()
            sleep(1)
            if round.isMultiple(of: 2) { XCTAssertLessThan(row.frame.width, 80, "\(round)") } else { XCTAssertEqual(row.frame.width, named, accuracy: 2, "\(round)") }
        }
        handle.tap()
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
        app.buttons["关闭"].firstMatch.tap()
        sleep(1)
        app.buttons["设置"].firstMatch.tap()
        shot("wide-6-settings")
        app.buttons["关闭"].firstMatch.tap()
        sleep(1)
        XCUIDevice.shared.orientation = .portrait
        shot("wide-7-portrait")
        XCTAssertTrue(more.isHittable)
    }
}
