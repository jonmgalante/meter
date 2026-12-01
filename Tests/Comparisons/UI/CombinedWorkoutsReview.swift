import XCTest

/// Runs only on a disposable review simulator seeded with the two-year synthetic log.
@MainActor final class CombinedWorkoutsReview: XCTestCase {
    private let app = XCUIApplication()
    private let source = "Club intervals · November"

    override func setUpWithError() throws {
        let name = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? ""
        try XCTSkipUnless(name.hasPrefix("Meter-main-updated-Review-"))
        continueAfterFailure = false
        app.launch()
    }

    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func reveal(_ control: XCUIElement) {
        for _ in 0..<6 where !control.exists || !control.isHittable { app.swipeUp() }
        XCTAssertTrue(control.exists && control.isHittable, app.debugDescription)
    }

    func testLogEditorAndComparison() {
        XCTAssertEqual(app.tabBars.buttons.matching(identifier: "Workouts").count, 1)
        app.segmentedControls.buttons["Y"].tap()
        capture("01 Summary")
        app.tabBars.buttons["Workouts"].tap()
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("4x1k 2:30\n")
        let selected = row(source)
        XCTAssertTrue(selected.waitForExistence(timeout: 7))
        XCTAssertTrue(selected.label.contains("1:57.5 /500 m"))
        XCTAssertFalse(row("Long-rest intervals").exists)
        capture("02 Filtered workouts")
        selected.tap()
        XCTAssertTrue(app.navigationBars[source].waitForExistence(timeout: 7))
        capture("03 Workout detail")
        let repeatButton = app.buttons["Repeat Workout"]
        reveal(repeatButton)
        repeatButton.tap()
        XCTAssertTrue(app.navigationBars["Repeat Workout"].waitForExistence(timeout: 7))
        XCTAssertEqual(app.textFields["Total meters (e.g. 6000)"].value as? String, "4000")
        XCTAssertEqual(app.textFields["reps"].value as? String, "4")
        XCTAssertEqual(app.textFields["rest (e.g. 2:30r)"].value as? String, "2:30")
        capture("04 Repeat draft")
        app.buttons["Cancel"].tap()
        app.buttons["Edit Workout"].tap()
        XCTAssertTrue(app.navigationBars["Edit Workout"].waitForExistence(timeout: 7))
        XCTAssertEqual(app.textFields["Total meters (e.g. 6000)"].value as? String, "5000")
        app.buttons["Cancel"].tap()
        let compare = app.buttons["Compare similar"]
        reveal(compare)
        compare.tap()
        let prior = app.descendants(matching: .any).matching(identifier: "benchmark-prior").firstMatch
        XCTAssertTrue(prior.waitForExistence(timeout: 7))
        XCTAssertTrue(prior.label.contains("Best prior estimate") && prior.label.contains("15 minutes, 32 seconds"))
        let delta = app.descendants(matching: .any).matching(identifier: "benchmark-difference").firstMatch
        XCTAssertTrue(delta.label.contains("8 seconds slower"))
        capture("05 Comparison")
        app.buttons["Clear comparison"].tap()
        XCTAssertEqual(search.value as? String, "4x1k 2:30")
        XCTAssertTrue(selected.exists)
        app.terminate()
    }

    func testHealthPreviewAndBackupMenu() {
        app.tabBars.buttons["Workouts"].tap()
        app.buttons["Apple Health export"].tap()
        XCTAssertTrue(app.navigationBars["Apple Health export"].waitForExistence(timeout: 7))
        app.buttons["Preview date range"].tap()
        XCTAssertTrue(app.staticTexts["Distinct sessions"].waitForExistence(timeout: 12))
        capture("06 Health preview")
        app.buttons["Close"].tap()
        app.buttons["Workout backups"].tap()
        XCTAssertTrue(app.buttons["Import Backup"].exists)
        XCTAssertTrue(app.buttons["Export & Share"].exists)
        capture("07 Backup actions")
        app.buttons["Export & Share"].tap()
        let files = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save to Files'")).firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 12), app.debugDescription)
        capture("08 Share sheet")
        app.terminate()
    }
}
