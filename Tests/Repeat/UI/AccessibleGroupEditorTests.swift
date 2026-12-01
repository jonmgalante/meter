import XCTest

@MainActor
final class AccessibleGroupEditorTests: XCTestCase {
    func testDistanceFieldsHaveOrderedLabelsAndKeyboardNavigation() throws {
        let device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? ""
        try XCTSkipUnless(device.hasPrefix("Meter-Disposable-"))
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launch()
        app.navigationBars.buttons["Add Workout"].tap()
        let fields = app.textFields
        let reps = fields["reps"]
        for _ in 0..<10 where !reps.isHittable { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
        XCTAssertTrue(reps.isHittable)
        let labels = ["Repetitions", "Distance per rep, meters", "Rest between reps, minutes and seconds",
                      "Recorded split, time per 500 meters", "Measured group work time excluding rest, minutes and seconds"]
        XCTAssertEqual(fields.allElementsBoundByIndex.map(\.label).filter(labels.contains), labels)

        reps.tap()
        let next = app.buttons["Next field"]
        let previous = app.buttons["Previous field"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(previous.isEnabled)
        next.tap()
        next.tap()
        app.typeText("0:00")
        XCTAssertEqual(fields["rest (e.g. 2:30r)"].value as? String, "0:00")
        app.typeText("\n")
        app.typeText("1:55.5")
        XCTAssertEqual(fields["avg split (e.g. 1:59.1)"].value as? String, "1:55.5")
        next.tap()
        app.typeText("8:00.001")
        XCTAssertEqual(fields["measured-group-work"].value as? String, "8:00.001")
        XCTAssertFalse(next.isEnabled)
        previous.tap()
        XCTAssertTrue(next.isEnabled)
        app.buttons["Hide keyboard"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Add Workout"].exists)
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Meters"].waitForExistence(timeout: 5))
    }
}
