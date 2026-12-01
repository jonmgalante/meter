import XCTest

@MainActor
final class ComparisonRehearsal: XCTestCase {
    func testShippedWorkoutsOpens() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Comparisons"
                          && ProcessInfo.processInfo.environment["METER_COMPARISON_OLD"] == "1")
        let app = XCUIApplication()
        app.launch()
        let tab = app.tabBars.buttons["Workouts"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 6))
        app.terminate()
    }

    func testOpenAndClearComparison() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Comparisons"
                          && ProcessInfo.processInfo.environment["METER_COMPARISON_FIXTURE"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let tab = app.tabBars.buttons["Workouts"]
        tab.tap()
        let filtered = ProcessInfo.processInfo.environment["METER_COMPARISON_FILTERED"] == "1"
        let search = app.searchFields.firstMatch
        if filtered {
            search.tap()
            search.typeText("Compare anchor")
        }
        let anchor = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Compare anchor'")).firstMatch
        let sameDay = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Same day peer'")).firstMatch
        XCTAssertTrue(anchor.waitForExistence(timeout: 8))
        XCTAssertEqual(sameDay.exists, !filtered)
        anchor.tap()
        let compare = app.buttons["Compare similar"]
        if !compare.isHittable { app.swipeUp() }
        compare.tap()
        XCTAssertTrue(app.navigationBars["Compare similar"].waitForExistence(timeout: 8))
        XCTAssertTrue(tab.isSelected)
        let benchmark = app.descendants(matching: .any).matching(identifier: "benchmark-prior").firstMatch
        XCTAssertTrue(benchmark.waitForExistence(timeout: 6))
        XCTAssertTrue(benchmark.label.contains("Best prior estimate") && benchmark.label.contains("16 minutes"))
        XCTAssertTrue(benchmark.label.contains("2 tied prior results"))
        let prior = comparisonRow(in: app)
        for _ in 0..<5 where !prior.exists || !prior.isHittable { app.swipeUp() }
        XCTAssertTrue(prior.isHittable)
        prior.tap()
        XCTAssertTrue(app.navigationBars["Earlier tie A"].waitForExistence(timeout: 6))
        app.navigationBars["Earlier tie A"].buttons.firstMatch.tap()
        app.navigationBars["Compare similar"].buttons["Clear comparison"].tap()
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 8))
        XCTAssertTrue(anchor.exists)
        if filtered { XCTAssertEqual(search.value as? String, "Compare anchor") }
        XCTAssertEqual(sameDay.exists, !filtered)
        app.terminate()
        app.launch()
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(anchor.waitForExistence(timeout: 8))
        XCTAssertTrue(sameDay.exists)
        app.terminate()
    }

    func testEditPriorResultRefreshesComparison() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Comparisons"
                          && ProcessInfo.processInfo.environment["METER_COMPARISON_EDIT"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Workouts"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Compare anchor'")).firstMatch.tap()
        let compare = app.buttons["Compare similar"]
        if !compare.isHittable { app.swipeUp() }
        compare.tap()
        let prior = comparisonRow(in: app)
        for _ in 0..<5 where !prior.exists || !prior.isHittable { app.swipeUp() }
        prior.tap()
        app.navigationBars.buttons["Edit Workout"].tap()
        let measured = app.textFields["measured-group-work"]
        for _ in 0..<3 where !measured.isHittable { app.swipeUp() }
        measured.tap()
        measured.typeText("15:59.007")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Earlier tie A"].waitForExistence(timeout: 8))
        app.navigationBars["Earlier tie A"].buttons.firstMatch.tap()
        let benchmark = app.descendants(matching: .any).matching(identifier: "benchmark-prior").firstMatch
        for _ in 0..<8 where !benchmark.isHittable { app.swipeDown() }
        XCTAssertTrue(benchmark.label.contains("Best prior estimate"))
        XCTAssertFalse(benchmark.label.contains("tied prior results"))
        let best = app.staticTexts["Personal best"]
        for _ in 0..<8 where !best.isHittable { app.swipeUp() }
        XCTAssertTrue(best.isHittable)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '15:59.007'")).firstMatch.exists)
        app.terminate()
    }

    private func comparisonRow(in app: XCUIApplication) -> XCUIElement {
        // The original Workouts list stays mounted with its filters. Identify
        // the visible comparison result by its score as well as its title.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Earlier tie A' AND label CONTAINS '16:00'")).firstMatch
    }
}
