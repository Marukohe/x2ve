import XCTest

/// Every way of showing replies, on the mock site's topic made for it.
@MainActor
final class ReplyLayoutTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }

    private func launch(_ style: String, topic: Int = 200) {
        app.launchEnvironment["X2VE_HOST"] = "http://127.0.0.1:8378"
        app.launchEnvironment["X2VE_ROUTE"] = "t/\(topic)"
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

    /// Code wraps inside its box, however narrow, and only the table scrolls sideways.
    func testCodeWraps() {
        launch("nested", topic: 300)
        let window = app.windows.firstMatch.frame
        func code(_ text: String, _ index: Int = 0) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).element(boundBy: index)
        }
        func check(_ element: XCUIElement, lines: CGFloat, _ name: String) -> CGRect {
            for _ in 0..<12 where !element.exists || element.frame.maxY > window.maxY - 60 { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(element.exists, name)
            let frame = element.frame
            XCTAssertGreaterThanOrEqual(frame.minX, window.minX, name)
            XCTAssertLessThanOrEqual(frame.maxX, window.maxX - 16, name)
            XCTAssertGreaterThan(frame.height, lines * 17, name)
            return frame
        }
        shot("code-topic")
        // The code has 8 lines of its own, the address one.
        let whole = check(code("fun labels"), lines: 9, "indented")
        let address = check(code("0123456789abcdef"), lines: 2, "address")
        XCTAssertEqual(address.minX, whole.minX, accuracy: 1)
        let cell = app.staticTexts["Column 1"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        let last = app.staticTexts["Column 8"].firstMatch
        if last.frame.maxX > window.maxX {
            let before = cell.frame.minX
            cell.swipeLeft()
            XCTAssertLessThan(cell.frame.minX, before - 40)
        }
        shot("code-table")
        app.swipeUp()
        sleep(1)
        shot("code-replies")
        _ = check(code("print(sum"), lines: 1, "long line")
        let narrow = check(code("0123456789abcdef", 1), lines: 1, "nested address")
        XCTAssertGreaterThan(narrow.minX, address.minX + 30)
        let nested = check(code("fun labels", 1), lines: 9, "nested and indented")
        XCTAssertGreaterThanOrEqual(nested.height, whole.height)
        sleep(1)
        shot("code-nested")
        code("fun labels", 1).press(forDuration: 1.2)
        let copy = app.descendants(matching: .any).matching(NSPredicate(format: "label == '拷贝'")).firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "Code can no longer be selected")
        shot("code-selected")
    }
}
