import XCTest

@MainActor final class HealthDisplayChecks: XCTestCase {
    private let health = XCUIApplication(bundleIdentifier: "com.apple.Health")

    private func capture(_ name: String) {
        let hierarchy = XCTAttachment(string: health.debugDescription)
        hierarchy.name = name
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        let screen = XCTAttachment(screenshot: health.screenshot())
        screen.name = name
        screen.lifetime = .keepAlways
        add(screen)
        let labels = health.cells.allElementsBoundByIndex.map(\.label)
        print("Health \(name): \(labels.prefix(25))")
        print("Visible text: \(health.staticTexts.allElementsBoundByIndex.map(\.label).prefix(35))")
    }

    private func open(_ metric: String) throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Health-Export" && env["METER_HEALTH_DISPLAY"] == "1")
        continueAfterFailure = false
        health.launch()
        for _ in 0..<4 {
            let next = ["Continue", "Next", "Done", "Set Up Later"].map { health.buttons[$0].firstMatch }
                .first { $0.exists && $0.isHittable }
            guard let next else { break }
            next.tap()
        }
        let search = health.tabBars.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Search' OR label CONTAINS[c] 'Browse'")).firstMatch
        if search.exists { search.tap() }
        let activity = health.cells["UIA.Health.Search.HKDisplayCategoryIdentifierFitness"]
        XCTAssertTrue(activity.waitForExistence(timeout: 8), health.debugDescription)
        activity.tap()
        let hit = health.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH[c] %@ AND (elementType == %d OR elementType == %d OR elementType == %d)", metric, XCUIElement.ElementType.staticText.rawValue, XCUIElement.ElementType.cell.rawValue, XCUIElement.ElementType.button.rawValue)).firstMatch
        for _ in 0..<16 where !hit.exists || !hit.isHittable { health.swipeUp() }
        XCTAssertTrue(hit.exists && hit.isHittable, health.debugDescription)
        hit.tap()
        capture(metric)
    }

    private func openAllData() {
        let all = health.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Show All Data'")).firstMatch
        for _ in 0..<9 where !all.exists || !all.isHittable { health.swipeUp() }
        XCTAssertTrue(all.exists && all.isHittable, health.debugDescription)
        all.tap()
        capture("All recorded data")
    }

    func testRowingDistanceInHealth() throws {
        try open("Rowing Distance")
        openAllData()
        let day = health.cells["11 km, Jun 12, 2025"]
        XCTAssertTrue(day.waitForExistence(timeout: 5), health.debugDescription)
        day.tap()
        capture("Two noon distances")
        let quantities = health.cells.allElementsBoundByIndex.filter { $0.isHittable }
        XCTAssertEqual(quantities.count, 2, health.debugDescription)
        XCTAssertTrue(quantities.allSatisfy { $0.label.contains("Jun 12, 2025 at 12:00") && $0.label.contains("MeteriOS") })
        for km in [5, 6] {
            let row = health.cells.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "\(km) km,")).firstMatch
            XCTAssertTrue(row.exists, health.debugDescription)
            row.tap()
            capture("\(km) km sample detail")
            XCTAssertTrue(health.staticTexts["MeteriOS"].exists)
            XCTAssertTrue(health.staticTexts["Was User Entered"].exists)
            XCTAssertTrue(health.staticTexts["Yes"].exists)
            health.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    func testNoWorkoutsInHealth() throws {
        try open("Workouts")
        openAllData()
        let empty = health.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'No Data' OR label CONTAINS[c] 'No Records'")).firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 5), health.debugDescription)
        capture("Empty workout history")
    }

    func testRemoveSyntheticSixKilometersInHealth() throws {
        try open("Rowing Distance")
        openAllData()
        let day = health.cells["11 km, Jun 12, 2025"]
        XCTAssertTrue(day.waitForExistence(timeout: 5), health.debugDescription)
        day.tap()
        let six = health.cells.matching(NSPredicate(format: "label BEGINSWITH '6 km, Jun 12, 2025 at 12:00' AND label ENDSWITH 'MeteriOS'"))
        XCTAssertEqual(six.count, 1, health.debugDescription)
        six.element.swipeLeft()
        let remove = health.buttons.matching(NSPredicate(format: "label IN %@", ["trash", "Delete"])).firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 3), health.debugDescription)
        XCTAssertTrue(six.element.frame.contains(CGPoint(x: remove.frame.midX, y: remove.frame.midY)))
        remove.tap()
        // Some Health versions ask to confirm deletion of this single entry.
        let confirm = health.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Delete", "Delete Sample", "Delete Entry"])).firstMatch
        if confirm.waitForExistence(timeout: 1) { confirm.tap() }
        XCTAssertTrue(six.element.waitForNonExistence(timeout: 5), health.debugDescription)
        XCTAssertEqual(health.cells.matching(NSPredicate(format: "label BEGINSWITH '5 km,' AND label ENDSWITH 'MeteriOS'")).count, 1)
        capture("Six kilometer distance removed in Health")
    }

    func testPromotedWorkoutInHealth() throws {
        try open("Workouts")
        openAllData()
        let rows = health.cells.allElementsBoundByIndex.filter { $0.isHittable }
        XCTAssertEqual(rows.count, 1, health.debugDescription)
        rows[0].tap()
        capture("Recorded workout")
        // Depending on the version, All Recorded Data groups entries by day.
        if !health.staticTexts["MeteriOS"].exists {
            let entry = health.cells.matching(NSPredicate(format: "label CONTAINS[c] 'rowing' OR label CONTAINS[c] 'MeteriOS'")).firstMatch
            XCTAssertTrue(entry.exists, health.debugDescription)
            entry.tap()
            capture("Rowing workout detail")
        }
        XCTAssertTrue(health.staticTexts["MeteriOS"].exists, health.debugDescription)
        XCTAssertTrue(health.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'rowing'")).firstMatch.exists)
        for label in ["Indoor Workout", "20m 0.5s", "Related Samples", "Total Rowing Distance", "5 km"] {
            XCTAssertTrue(health.staticTexts[label].exists, "Missing \(label) on the Health workout detail.")
        }
    }
}
