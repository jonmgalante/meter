import XCTest

@MainActor final class HealthExportRehearsal: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Health-Export"
                          && ProcessInfo.processInfo.environment["METER_HEALTH_REHEARSAL"] == "1")
    }

    private func openExport() {
        app.launch()
        app.tabBars.buttons["Workouts"].tap()
        app.buttons["Apple Health export"].tap()
        app.buttons["Preview date range"].tap()
    }

    private func reveal(_ element: XCUIElement) {
        for _ in 0..<7 where !element.exists || !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, app.debugDescription)
    }

    private func allowWrite(_ type: String) {
        let grant = app.switches[type].firstMatch
        XCTAssertTrue(grant.waitForExistence(timeout: 18), app.debugDescription)
        let writeCells = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'UIA.Health.Write.'"))
        XCTAssertEqual(writeCells.count, 1, app.debugDescription)
        XCTAssertEqual(app.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'UIA.Health.Read.'")).count, 0)
        if grant.value as? String != "1" { grant.tap() }
        let allow = app.buttons["UIA.Health.Allow.Button"]
        XCTAssertTrue(allow.isEnabled, app.debugDescription)
        allow.tap()
    }

    private func confirm(_ count: Int) {
        let send = app.buttons["Export selected rows (\(count))"]
        reveal(send)
        send.tap()
        app.buttons["Export to Apple Health"].tap()
    }

    func test00OpenOldRelease() {
        app.launch()
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Synthetic intervals'")).firstMatch.exists)
        XCTAssertFalse(app.buttons["Apple Health export"].exists)
        app.terminate()
    }

    func test01PreviewAndCancel() {
        openExport()
        XCTAssertTrue(app.staticTexts["Distinct sessions"].waitForExistence(timeout: 10))
        let send = app.buttons["Export selected rows (2)"]
        reveal(send)
        send.tap()
        app.buttons["Cancel"].tap()
        app.buttons["Close"].tap()
        app.terminate()
    }

    func test02ExportOnlyDistance() {
        openExport()
        confirm(2)
        allowWrite("Rowing Distance")
        let verified = app.staticTexts["Verified 2 exports."]
        reveal(verified)
        app.terminate()
    }

    func test03PromoteIntervals() {
        openExport()
        let timing = app.buttons["health-timing-10000000-0000-4000-8000-000000000001"]
        reveal(timing)
        timing.tap()
        app.buttons["health-export-mode"].tap()
        app.buttons["Indoor rowing workout"].tap()
        let elapsed = app.textFields["health-elapsed"]
        elapsed.tap()
        elapsed.typeText("20:00.5")
        app.buttons["Confirm timing"].tap()
        for _ in 0..<6 where !app.buttons["Export selected rows (1)"].isHittable { app.swipeDown() }
        confirm(1)
        allowWrite("Workouts")
        let verified = app.staticTexts["Verified 1 export."]
        reveal(verified)
        app.terminate()
    }
}
