import XCTest

@MainActor
final class EditUndoRehearsal: XCTestCase {
    private var app: XCUIApplication!
    private var logTab: XCUIElement { app.tabBars.buttons["Workouts"] }
    private var summaryTab: XCUIElement { app.tabBars.buttons["Summary"] }
    private var total: XCUIElement { app.textFields["Total meters (e.g. 6000)"] }
    private var save: XCUIElement { app.navigationBars.buttons["Save"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Edit-Undo")
        app = XCUIApplication()
        app.launch()
        XCTAssertTrue(logTab.waitForExistence(timeout: 10))
        logTab.tap()
    }

    private func phase(_ name: String) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["METER_EDIT_PHASE"] == name)
    }

    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func reveal(_ element: XCUIElement) {
        for _ in 0..<8 {
            if element.exists && element.isHittable { return }
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }

    private func open(_ title: String) {
        let source = row(title)
        reveal(source)
        source.tap()
        let bar = app.navigationBars[title]
        if !bar.waitForExistence(timeout: 4) {
            XCTAssertTrue(app.navigationBars["Workouts"].exists || app.navigationBars["Summary"].exists)
            source.tap()
        }
        XCTAssertTrue(bar.waitForExistence(timeout: 5), app.debugDescription)
    }

    private func edit() {
        app.navigationBars.buttons["Edit Workout"].tap()
        XCTAssertTrue(app.navigationBars["Edit Workout"].waitForExistence(timeout: 5))
    }

    private func back(_ detail: String) {
        let bar = app.navigationBars[detail]
        XCTAssertTrue(bar.waitForExistence(timeout: 6), app.debugDescription)
        bar.buttons.firstMatch.tap()
    }

    private func replaceNumber(_ field: XCUIElement, with value: String) {
        let old = field.value as? String ?? ""
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        field.typeText(value)
        XCTAssertEqual(field.value as? String, value)
    }

    private var notes: XCUIElement {
        let one = app.textFields["workout-notes"]
        return one.exists ? one : app.textViews["workout-notes"]
    }

    private func delete(_ title: String) {
        let source = row(title)
        reveal(source)
        let actions = app.buttons.matching(identifier: "Delete")
        let action = actions.element
        var rowFrame = source.frame
        for _ in 0..<2 {
            guard source.exists, source.isHittable else { return XCTFail("Lost the row for \(title)") }
            rowFrame = source.frame
            // A short horizontal pan reveals the button. A press can highlight a
            // row without opening its swipe actions, especially after layout changes.
            let start = source.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.5))
            let end = source.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.5))
            start.press(forDuration: 0, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.15)
            if action.waitForExistence(timeout: 2) { break }
        }
        XCTAssertEqual(actions.count, 1, app.debugDescription)
        XCTAssertTrue(action.isHittable)
        XCTAssertTrue(rowFrame.contains(CGPoint(x: action.frame.midX, y: action.frame.midY)), "Delete belongs to a different row")
        action.tap()
        app.buttons["Delete from Meter only"].tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertFalse(source.exists)
    }

    private func daySummary(_ value: String) {
        summaryTab.tap()
        let day = app.segmentedControls.buttons["D"]
        XCTAssertTrue(day.waitForExistence(timeout: 6), app.debugDescription)
        day.tap()
        XCTAssertTrue(app.staticTexts[value].waitForExistence(timeout: 7), app.debugDescription)
    }

    func testCancelBackgroundSwipeAndUnchangedSave() {
        open("Harbor intervals")
        edit()
        XCTAssertEqual(total.value as? String, "4400")
        XCTAssertEqual(app.textFields["avg split (e.g. 1:59.1)"].firstMatch.value as? String, "117.12345678901234")
        replaceNumber(total, with: "4800")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertEqual(total.value as? String, "4800")
        app.navigationBars.buttons["Cancel"].tap()
        edit()
        XCTAssertEqual(total.value as? String, "4400")
        let bar = app.navigationBars["Edit Workout"]
        let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(app.navigationBars["Harbor intervals"].waitForExistence(timeout: 6))
        edit()
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.navigationBars["Harbor intervals"].waitForExistence(timeout: 6))
    }

    func testNotesOnlyEdit() throws {
        try phase("notes")
        open("Harbor intervals")
        edit()
        reveal(notes)
        notes.tap()
        notes.typeKey("a", modifierFlags: .command)
        notes.typeText("Dock note revised")
        XCTAssertEqual(notes.value as? String, "Dock note revised")
        save.tap()
        XCTAssertTrue(app.navigationBars["Harbor intervals"].waitForExistence(timeout: 6))
    }

    func testDeleteEditUndoAcrossTabs() throws {
        try phase("workflow")
        daySummary("10,400m")
        logTab.tap()
        delete("Harbor intervals")
        XCUIDevice.shared.press(.home)
        app.activate()
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertLessThan(undo.frame.maxY, min(summaryTab.frame.minY, logTab.frame.minY))
        daySummary("6,000m")
        open("River six")
        edit()
        replaceNumber(total, with: "6100")
        save.tap()
        XCTAssertTrue(app.navigationBars["River six"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["6,100m"].waitForExistence(timeout: 5), app.debugDescription)
        back("River six")
        XCTAssertTrue(app.staticTexts["6,100m"].waitForExistence(timeout: 5))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.staticTexts["10,500m"].waitForExistence(timeout: 7), app.debugDescription)
        XCTAssertFalse(app.buttons["Undo"].exists)
        logTab.tap()
        open("Harbor intervals")
        reveal(app.staticTexts["Dock note revised"])
        XCTAssertTrue(app.staticTexts["Dock note revised"].exists)
    }

    func testBothManualAddRoutes() throws {
        try phase("adds")
        app.navigationBars["Workouts"].buttons["Add Data"].tap()
        app.buttons["Add Workout"].tap()
        XCTAssertEqual(app.textFields["meters (e.g. 1k)"].value as? String, "2000")
        total.tap()
        total.typeText("2101")
        save.tap()
        XCTAssertTrue(app.navigationBars["Add Data"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        daySummary("12,601m")
        app.navigationBars.buttons["Add Workout"].tap()
        XCTAssertTrue(app.navigationBars.buttons["Cancel"].exists)
        XCTAssertEqual(app.textFields["reps"].value as? String, "1")
        total.tap()
        total.typeText("2303")
        save.tap()
        XCTAssertTrue(app.staticTexts["14,904m"].waitForExistence(timeout: 7))
    }

    func testStackUsesDisplayedTokenAndExpiresOnRelaunch() throws {
        try phase("expiry")
        delete("Harbor intervals")
        delete("Meters only")
        app.buttons["All deleted workouts"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Undo Harbor intervals'")).firstMatch.tap()
        open("Harbor intervals")
        back("Harbor intervals")
        XCTAssertTrue(app.buttons["Undo"].exists)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["Undo"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(logTab.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Undo"].exists)
        daySummary("14,904m")
        logTab.tap()
        XCTAssertFalse(row("Meters only").exists)
    }
}
