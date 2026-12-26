import XCTest

/// Leaves an iPad simulator on its side for scripts/perf.sh, which has no other way to turn it. Does nothing by default.
@MainActor
final class TurnTests: XCTestCase {
    func testLandscape() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TURN"] != nil)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCUIApplication().launch()
    }
}
