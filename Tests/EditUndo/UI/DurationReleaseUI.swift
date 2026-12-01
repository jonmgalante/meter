import XCTest

@MainActor
final class DurationReleaseUI: XCTestCase {
    private func candidate(_ phase: String) throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["METER_DURATION_PHASE"] == phase &&
                          ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Duration")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        return app
    }

    func testBrowseAndCancelOnMigratedStore() throws {
        let app = try candidate("cancel")
        app.tabBars.buttons["Workouts"].tap()
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("Historical 2k")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Historical 2k'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Recorded pace 112.6 seconds per 500 meters"))
        XCTAssertTrue(row.label.contains("Estimated finish, 7 minutes, 30.4 seconds"))
        row.tap()
        XCTAssertTrue(app.staticTexts["Estimated group work ≈ 7:30.4"].waitForExistence(timeout: 6))
        app.navigationBars.buttons["Edit Workout"].tap()
        let elapsed = app.textFields["session-elapsed"]
        elapsed.tap()
        elapsed.typeText("7:31.123")
        app.navigationBars.buttons["Cancel"].tap()
        let repeatButton = app.buttons["Repeat Workout"]
        repeatButton.tap()
        XCTAssertTrue(app.navigationBars["Repeat Workout"].waitForExistence(timeout: 5))
        app.segmentedControls.buttons["Duration"].tap()
        let time = app.textFields["Target time per rep (m:ss)"]
        time.tap()
        time.typeText("5:00")
        XCTAssertFalse(app.navigationBars.buttons["Save"].isEnabled)
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Historical 2k"].waitForExistence(timeout: 5))
    }

    func testSaveMeasured2kThroughRelease() throws {
        let app = try candidate("exact")
        app.navigationBars.buttons["Add Workout"].tap()
        let total = app.textFields["Total meters (e.g. 6000)"]
        total.tap()
        total.typeText("2000")
        let elapsed = app.textFields["session-elapsed"]
        elapsed.tap()
        elapsed.typeText("8:00.030")
        let measured = app.textFields["measured-group-work"]
        if !measured.isHittable { app.collectionViews.firstMatch.swipeUp() }
        measured.tap()
        measured.typeText("7:30.7")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Meters"].waitForExistence(timeout: 6))
        app.tabBars.buttons["Workouts"].tap()
        let row = app.buttons.matching(identifier: "history-workout")
            .matching(NSPredicate(format: "label CONTAINS %@", "Measured finish, 7 minutes, 30.7 seconds")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(row.label.contains("Estimated finish"))
    }

    func testRetainedStoreFailureScreen() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["METER_DURATION_PHASE"] == "failed-open" &&
                          ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Duration-Recovery")
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Workout store could not open"].waitForExistence(timeout: 8))
    }

    func testOldReleaseReadsRecoveryCopy() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["METER_DURATION_PHASE"] == "recovery-old" &&
                          ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Duration-Recovery")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Workouts"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'River six'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("6,000"))
        row.tap()
        XCTAssertTrue(app.navigationBars["River six"].waitForExistence(timeout: 5))
        app.terminate()
    }

    func testOldReleaseWritesStartingStore() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["METER_DURATION_PHASE"] == "prior" &&
                          ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Duration")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let button = app.navigationBars.buttons["Add Workout"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        let total = app.textFields["Total meters (e.g. 6000)"]
        total.tap()
        total.typeText("3817")
        app.navigationBars.buttons["Save"].tap()
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '3,817'")).firstMatch.waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home) // let the shipped main context complete its normal save
    }
}
