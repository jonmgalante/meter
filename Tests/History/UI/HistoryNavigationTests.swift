import XCTest

@MainActor
final class HistoryNavigationTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Meter-Disposable-") == true)
        continueAfterFailure = false
    }

    private func assertSeparateTargets(_ first: XCUIElement, _ second: XCUIElement) {
        for target in [first, second] {
            XCTAssertGreaterThanOrEqual(target.frame.width, 44, target.label)
            XCTAssertGreaterThanOrEqual(target.frame.height, 44, target.label)
        }
        XCTAssertFalse(first.frame.intersects(second.frame))
    }

    func testWorkoutsFilterAndSortTargets() {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Workouts"].tap()
        let filters = app.buttons["Filters"]
        let newest = app.buttons["Newest first"]
        XCTAssertTrue(filters.waitForExistence(timeout: 5))
        assertSeparateTargets(filters, newest)
        filters.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 3, dy: 3)).tap()
        let sheet = app.navigationBars["Filters"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.buttons["Cancel"].tap()

        newest.tap()
        let popover = app.popovers.firstMatch
        let selected = popover.buttons["Newest first"]
        let other = popover.buttons["Oldest first"]
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        XCTAssertTrue(selected.isSelected)
        assertSeparateTargets(selected, other)
        other.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 3, dy: 3)).tap()
        let oldest = app.buttons["Oldest first"]
        let clear = app.buttons["Clear Filters"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        assertSeparateTargets(filters, oldest)
        assertSeparateTargets(oldest, clear)
        clear.tap()
        XCTAssertTrue(newest.waitForExistence(timeout: 5))
        XCTAssertFalse(clear.exists)
    }

    func testPreviousMonthHitTargetAndCurrentBoundary() throws {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Summary"].tap()
        app.segmentedControls.buttons["M"].tap()

        let previous = app.buttons["Previous month"]
        let next = app.buttons["Next month"]
        XCTAssertTrue(previous.waitForExistence(timeout: 5))
        XCTAssertTrue(previous.isEnabled)
        XCTAssertFalse(next.isEnabled)
        assertSeparateTargets(previous, next)

        let today = Date()
        let lastMonth = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: -1, to: today))
        let month = DateFormatter()
        month.dateFormat = "LLLL yyyy"
        let center = previous.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.withOffset(CGVector(dx: 20, dy: 0)).tap()
        XCTAssertTrue(app.staticTexts[month.string(from: lastMonth)].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(next.isEnabled)
        next.tap()
        XCTAssertTrue(app.staticTexts[month.string(from: today)].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled)
    }
}
