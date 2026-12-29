import XCTest

/// Every way of showing replies, on the mock site's topic made for it.
@MainActor
final class ReplyLayoutTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }

    private func launch(_ style: String) {
        app.launchEnvironment["X2VE_HOST"] = "http://127.0.0.1:8378"
        app.launchEnvironment["X2VE_ROUTE"] = "t/200"
        app.launchArguments = ["-appearance", ProcessInfo.processInfo.environment["LOOK"] ?? "system", "-AppleLanguages", "(zh-Hans)", "-account", "", "-blocked", "()"]
            + (style.isEmpty ? [] : ["-replyStyle", style])
        app.launch()
        XCTAssertTrue(floor(1).waitForExistence(timeout: 20))
        sleep(1)
    }

    private func floor(_ number: Int) -> XCUIElement { app.buttons["第 \(number) 楼的操作"].firstMatch }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPictures() {
        for style in ["flat", "strip", "nested", "lines", "quotes"] {
            launch(style)
            shot("layout-\(style)")
            app.swipeUp()
            sleep(1)
            shot("layout-\(style)-below")
        }
    }

    func testTreeFolds() {
        launch("tree")
        shot("layout-tree")
        // Naming two members answers neither, so floor 5 is not among the replies to floor 2.
        XCTAssertGreaterThan(floor(5).frame.minY, floor(9).frame.minY)
        XCTAssertLessThan(floor(3).frame.minY, floor(2).frame.minY)
        app.buttons["收起第 1 楼的回复"].tap()
        XCTAssertTrue(floor(3).waitForNonExistence(timeout: 5))
        let unfold = app.buttons["6 条回复"].firstMatch
        XCTAssertTrue(unfold.exists)
        sleep(1)
        shot("layout-tree-folded")
        unfold.tap()
        XCTAssertTrue(floor(3).waitForExistence(timeout: 5))
        app.swipeUp()
        sleep(1)
        shot("layout-tree-below")
    }

    func testChipsPreview() {
        launch("chips")
        shot("layout-chips")
        app.buttons["parent"].firstMatch.tap()
        sleep(1)
        shot("layout-chips-parent")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'every evening'")).count + app.textViews.matching(NSPredicate(format: "value CONTAINS 'every evening'")).count, 2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        sleep(1)
        app.buttons["answer"].firstMatch.tap()
        sleep(1)
        shot("layout-chips-answer")
    }

    /// The choice in the settings changes the open topic at once.
    func testChoosing() throws {
        launch("tree")
        app.terminate()
        app.launchArguments.removeLast(2)
        app.launchEnvironment["X2VE_ROUTE"] = "settings"
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '回复显示方式'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        XCTAssertTrue(app.buttons["引用楼层"].waitForExistence(timeout: 5))
        sleep(1)
        shot("layout-choices")
        app.buttons["引用楼层"].tap()
        XCTAssertTrue(app.buttons["引用楼层"].isSelected)
        app.buttons["楼中楼"].tap()
        XCTAssertTrue(app.buttons["楼中楼"].isSelected)
        app.buttons.matching(identifier: "关闭").allElementsBoundByIndex.last!.tap()
        XCTAssertTrue(app.buttons["引用楼层"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("楼中楼"), row.label)
        sleep(1)
        shot("layout-settings")
    }
}
