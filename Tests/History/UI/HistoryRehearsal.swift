import XCTest

@MainActor
final class HistoryRehearsal: XCTestCase {
    private var app: XCUIApplication!
    private var rows: XCUIElementQuery { app.buttons.matching(identifier: "history-workout") }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-History-Rehearsal",
                          "Use the dedicated prior-build fixture simulator.")
        app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Workouts"].tap()
    }

    private func row(_ title: String) -> XCUIElement {
        rows.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func text(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func assertFirst(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let first = rows.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(first.label.hasPrefix(title), first.label, file: file, line: line)
    }

    private func search(_ query: String) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        field.typeText(query)
    }

    private func clear() {
        app.buttons["Clear Filters"].firstMatch.tap()
        assertFirst("Evening session A")
    }

    private func changeOrder(from: String, to: String) {
        app.buttons[from].firstMatch.tap()
        app.buttons[to].firstMatch.tap()
    }

    private func reveal(_ action: String, on row: XCUIElement, leading: Bool) {
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: leading ? 0.10 : 0.90, dy: 0.5))
        let to = row.coordinate(withNormalizedOffset: CGVector(dx: leading ? 0.48 : 0.52, dy: 0.5))
        from.press(forDuration: 0.08, thenDragTo: to)
        XCTAssertTrue(app.buttons[action].firstMatch.waitForExistence(timeout: 3))
        app.buttons[action].firstMatch.tap()
    }

    func testTimedLookupAndOpenFilteredB() {
        assertFirst("Evening session A")
        let start = ProcessInfo.processInfo.systemUptime
        search("4x1k 2:30")
        let first = rows.firstMatch
        let label = first.label
        XCTAssertTrue(label.hasPrefix("Race rehearsal B"), label)
        XCTAssertTrue(label.contains("Recorded pace 113.7 seconds per 500 meters"), label)
        let seconds = ProcessInfo.processInfo.systemUptime - start
        let note = String(format: "Full Workouts tab → search → read first matching split: %.3f s\n%@", seconds, label)
        let attachment = XCTAttachment(string: note)
        attachment.name = "Timed lookup"
        attachment.lifetime = .keepAlways
        add(attachment)
        print(note)
        XCTAssertTrue(label.contains("2:30 rest"), label)
        XCTAssertTrue(label.contains("Work 4,500 m"), label)
        XCTAssertTrue(label.contains("Session 4,950 m"), label)
        let screen = XCTAttachment(screenshot: app.screenshot())
        screen.name = "Filtered Workouts"
        screen.lifetime = .keepAlways
        add(screen)
        first.tap()
        XCTAssertTrue(app.navigationBars["Race rehearsal B"].waitForExistence(timeout: 5))
        XCTAssertTrue(text("Orchid finish · B detail").exists)
        XCTAssertTrue(text("450m").exists)
        XCTAssertTrue(text("4,950m").exists)
    }

    func testShowSimilarSortClearAndNumericFilters() {
        assertFirst("Evening session A")
        reveal("Show Similar", on: row("Race rehearsal B"), leading: true)
        assertFirst("Race rehearsal B")
        XCTAssertTrue(row("Earlier intervals C").exists)
        XCTAssertFalse(row("Zero-rest finish").exists)
        XCTAssertFalse(row("Reversed groups").exists)
        let similar = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Similar to'")).firstMatch
        XCTAssertTrue(similar.label.contains("Rest unknown"))
        changeOrder(from: "Newest first", to: "Oldest first")
        assertFirst("Earlier intervals C")
        clear()

        app.buttons["Filters"].tap()
        func choose(_ name: String, _ value: String) {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.tap()
            app.buttons[value].firstMatch.tap()
        }
        choose("Reps", "4")
        choose("Distance per rep", "1,000")
        choose("Rest", "2:30")
        choose("Session total", "4,950")
        app.buttons["Apply"].tap()
        assertFirst("Race rehearsal B")
        XCTAssertEqual(rows.count, 1)
        clear()

        reveal("Show Similar", on: row("Harbor easy"), leading: true)
        assertFirst("Harbor easy")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Session 6,000 m'")).firstMatch.exists)
        clear()

        app.buttons["Filters"].tap()
        app.switches["From date"].switches.firstMatch.tap()
        app.switches["Through date"].switches.firstMatch.tap()
        app.buttons["Apply"].tap()
        assertFirst("Evening session A")
        XCTAssertEqual(rows.count, 2)
        clear()
    }

    func testFilteredShareAndBothAddAndDetailEntrypoints() {
        assertFirst("Evening session A")
        app.buttons["Add Data"].tap()
        app.buttons["Add Workout"].tap()
        XCTAssertTrue(app.textFields["Total meters (e.g. 6000)"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Done"].tap()

        search("Orchid")
        assertFirst("Race rehearsal B")
        XCTAssertEqual(rows.count, 1)
        app.buttons["Workout backups"].tap()
        XCTAssertTrue(app.buttons["Import Backup"].exists)
        app.buttons["Export & Share"].tap()
        let saveToFiles = text("Save to Files")
        XCTAssertTrue(saveToFiles.waitForExistence(timeout: 10))
        saveToFiles.tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        save.tap()
        if app.buttons["Replace"].firstMatch.waitForExistence(timeout: 1) { app.buttons["Replace"].firstMatch.tap() }
        XCTAssertTrue(app.buttons["Workout backups"].waitForExistence(timeout: 8))
        clear()
        app.tabBars.buttons["Summary"].tap()
        app.navigationBars.buttons["Add Workout"].tap()
        XCTAssertTrue(app.textFields["Total meters (e.g. 6000)"].exists)
        app.buttons["Cancel"].tap()
        app.segmentedControls.buttons["D"].tap()
        XCTAssertTrue(text("9,650m").exists)
        app.buttons["chevron.left"].firstMatch.tap()
        let harbor = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Harbor easy'")).firstMatch
        XCTAssertTrue(harbor.waitForExistence(timeout: 5))
        harbor.tap()
        XCTAssertTrue(app.navigationBars["Harbor easy"].waitForExistence(timeout: 4))
        XCTAssertTrue(text("Total only, 雪").exists)
        XCTAssertTrue(text("6,000m").exists)
        XCTAssertFalse(text("Extra meters").exists)
    }

    func testExplicitlyDeleteSortedB() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["METER_HISTORY_PHASE"] == "delete",
                          "Run this phase separately after the independent read-only audit passes.")
        assertFirst("Evening session A")
        reveal("Show Similar", on: row("Race rehearsal B"), leading: true)
        changeOrder(from: "Newest first", to: "Oldest first")
        assertFirst("Earlier intervals C")
        let b = row("Race rehearsal B")
        XCTAssertTrue(b.label.contains("Recorded pace 113.7 seconds per 500 meters"))
        XCTAssertTrue(b.label.contains("Session 4,950 m"))
        reveal("Delete", on: b, leading: false)
        app.buttons["Delete from Meter only"].tap()
        XCTAssertFalse(b.exists)
        assertFirst("Earlier intervals C")
        clear()
        app.tabBars.buttons["Summary"].tap()
        app.segmentedControls.buttons["D"].tap()
        XCTAssertTrue(text("4,700m").exists)
        XCUIDevice.shared.press(.home) // normal app background autosave
    }

    func testSaveThroughBothAddEntrypoints() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["METER_HISTORY_PHASE"] == "add",
                          "Run the two deliberate Add saves after the independent deletion audit.")
        assertFirst("Evening session A")
        XCTAssertFalse(row("Race rehearsal B").exists)
        app.tabBars.buttons["Summary"].tap()
        app.segmentedControls.buttons["D"].tap()
        XCTAssertTrue(text("4,700m").exists)
        app.tabBars.buttons["Workouts"].tap()
        func save(_ total: String) {
            let field = app.textFields["Total meters (e.g. 6000)"]
            field.tap()
            field.typeText(total)
            app.navigationBars.buttons["Save"].tap()
        }
        app.buttons["Add Data"].tap()
        app.buttons["Add Workout"].tap()
        save("4321")
        app.buttons["Done"].tap()
        app.tabBars.buttons["Summary"].tap()
        app.navigationBars.buttons["Add Workout"].tap()
        save("5432")
        app.tabBars.buttons["Workouts"].tap()
        for total in ["4,321", "5,432"] {
            let saved = rows.matching(NSPredicate(format: "label CONTAINS %@", "Session \(total) m")).firstMatch
            XCTAssertTrue(saved.waitForExistence(timeout: 4))
            saved.tap()
            XCTAssertTrue(text("\(total)m").waitForExistence(timeout: 4), String(app.debugDescription.prefix(4000)))
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCUIDevice.shared.press(.home)
    }
}
