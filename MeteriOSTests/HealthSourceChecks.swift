import HealthKit
import SwiftData
import XCTest
@testable import MeteriOS

@MainActor final class HealthSourceChecks: XCTestCase {
    private let ids = ["10000000-0000-4000-8000-000000000001","10000000-0000-4000-8000-000000000002"].map { UUID(uuidString: $0)! }
    private let bridge = AppleRowStore()
    private let store = HKHealthStore()

    private func onlySynthetic(_ stage: String) throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Health-Export" && env["METER_HEALTH_PHASE"] == stage)
    }
    private func own(_ type: HKSampleType) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { continuation in
            let q = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForObjects(from: HKSource.default()), limit: HKObjectQueryNoLimit, sortDescriptors: nil) {
                _, result, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: result ?? []) }
            }
            store.execute(q)
        }
    }
    private func verify(_ promoted: Bool, restoredSix: Bool = false) async throws {
        let type = HKQuantityType(.distanceRowing)
        let distances = try await own(type).compactMap { $0 as? HKQuantitySample }
        XCTAssertEqual(distances.count, 2)
        XCTAssertEqual(distances.map { $0.quantity.doubleValue(for: .meter()) }.sorted(), [5000,6000])
        XCTAssertEqual(distances.reduce(0) { $0 + $1.quantity.doubleValue(for: .meter()) }, 11000)
        let limits = (type.isMinimumDurationRestricted ? type.minimumAllowedDuration : 0,
                      type.isMaximumDurationRestricted ? type.maximumAllowedDuration : Double.infinity)
        print("Rowing Distance duration limits in seconds \(limits). Source \(HKSource.default().bundleIdentifier).")
        for (i,id) in ids.enumerated() {
            let r = try await bridge.own(id, includeWorkout: promoted)
            let d = try XCTUnwrap(r.distance)
            XCTAssertEqual(d.payload.meters, [5000,6000][i])
            XCTAssertEqual(d.revision, (promoted && i == 0) || (restoredSix && i == 1) ? 2 : 1)
            XCTAssertTrue(r.matches(d.payload))
            let cal = HealthSpan.calendar(try XCTUnwrap(TimeZone(identifier: d.payload.span.zone)))
            XCTAssertEqual(cal.component(.day, from: d.payload.span.end), 12)
            if !promoted || i == 1 {
                XCTAssertEqual(d.payload.span.start, d.payload.span.end)
                XCTAssertEqual(cal.component(.hour, from: d.payload.span.end), 12)
            } else {
                XCTAssertEqual(r.workout?.linked, [d.id])
                XCTAssertEqual(d.payload.span.end.timeIntervalSince(d.payload.span.start), 1200.5, accuracy: 0.000001)
            }
        }
        if promoted {
            let workouts = try await own(HKObjectType.workoutType())
            XCTAssertEqual(workouts.count, 1)
        } else {
            XCTAssertEqual(store.authorizationStatus(for: HKObjectType.workoutType()), .notDetermined)
            // No workout grant is requested for this historical distance-only check.
            // Health may deny even the empty source query before first authorization.
            do {
                let workouts = try await own(HKObjectType.workoutType())
                XCTAssertTrue(workouts.isEmpty)
            } catch {
                let e = error as NSError
                XCTAssertEqual(e.domain, HKErrorDomain)
                XCTAssertTrue([HKError.Code.errorAuthorizationNotDetermined.rawValue, HKError.Code.errorAuthorizationDenied.rawValue].contains(e.code))
                print("Workout count unavailable to a distance-only writer: \(e.localizedDescription)")
            }
        }
    }
    func testDistanceOnly() async throws { try onlySynthetic("distance"); try await verify(false) }
    func testPromoted() async throws { try onlySynthetic("promoted"); try await verify(true) }

    func testRecordedZeroDistance() async throws {
        try onlySynthetic("zero-distance")
        let zone = TimeZone(identifier: "America/New_York")!
        let day = HealthSpan.calendar(zone).date(from: DateComponents(year: 2025, month: 6, day: 15))!
        let dir = URL.temporaryDirectory.appending(path: "Meter-Synthetic-Zero-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: dir.appending(path: "log.store"))])
        let row = ErgWorkout(startDate: day, totalMeters: 0)
        row.dayKey = day
        container.mainContext.insert(row)
        try container.mainContext.save()
        let exports = HealthExports(health: bridge, journal: ExportJournal(url: dir.appending(path: "local/receipts.json")))
        let id = row.id
        let value = HealthPayload(meters: 0, span: try .noon(on: day, in: zone))
        let initial = try await exports.preview(ExportRow.all(container), from: day, through: day, zone: zone)
        let plan = try XCTUnwrap(initial.first)
        XCTAssertEqual(plan.status, .add)
        XCTAssertEqual(plan.value, value)
        try await exports.export(plan, in: container)
        let result = try await bridge.own(id, includeWorkout: true)
        XCTAssertTrue(result.matches(value, revision: 1))
        let again = try await exports.preview(ExportRow.all(container), from: day, through: day, zone: zone)
        XCTAssertEqual(again.first?.status, .same)
        XCTAssertThrowsError(try bridge.validate(.init(meters: -1, span: value.span), now: Date()))
        try await bridge.remove(id, workout: false)
    }

    func testManualRemovalAndExplicitRestore() async throws {
        try onlySynthetic("removed")
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)])
        let rows = try ExportRow.all(container)
        XCTAssertEqual(Set(rows.map(\.id)), Set(ids))
        let exports = HealthExports.shared
        let row = try XCTUnwrap(rows.first { $0.id == ids[1] })
        let receipt = try XCTUnwrap(exports.journal.read().entries[row.id]?.receipt)
        let zone = try XCTUnwrap(TimeZone(identifier: receipt.span.zone))
        let absent = try await bridge.own(row.id, includeWorkout: true)
        XCTAssertEqual(absent, OwnHealth())
        await exports.resumePending(in: container)
        let plans = try await exports.preview(rows, from: row.day, through: row.day, zone: zone)
        let explicit = try XCTUnwrap(plans.first { $0.row.id == row.id })
        XCTAssertEqual(explicit.status, .removed)
        XCTAssertEqual(explicit.value, receipt)
        XCTAssertEqual(plans.first { $0.row.id == ids[0] }?.status, .same)
        try await exports.export(explicit, in: container)
        try await verify(true, restoredSix: true)

        // A restored local backup carries its app UUIDs, without this device's journal.
        let newJournal = ExportJournal(url: URL.temporaryDirectory.appending(path: UUID().uuidString + "/receipts.json"))
        let restored = HealthExports(health: bridge, journal: newJournal)
        let rediscovered = try await restored.preview(rows, from: row.day, through: row.day, zone: zone)
        XCTAssertEqual(rediscovered.count, 2)
        for item in rediscovered {
            XCTAssertEqual(item.status, .same)
            XCTAssertTrue(item.needsReceipt)
            try await restored.export(item, in: container)
            let after = try await bridge.own(item.row.id, includeWorkout: true)
            XCTAssertEqual(after, item.remote)
        }
    }

    func testConfirmed2kEditDeleteAndUndo() async throws {
        try onlySynthetic("lifecycle")
        let dir = URL.temporaryDirectory.appending(path: "Meter-Synthetic-Health-Lifecycle-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        print("Retain synthetic lifecycle store on failure: \(dir.path)")
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: dir.appending(path: "log.store"))])
        let exports = HealthExports(health: bridge, journal: ExportJournal(url: dir.appending(path: "local/receipts.json")))
        let zone = TimeZone(identifier: "America/New_York")!
        let day = HealthSpan.calendar(zone).date(from: DateComponents(year: 2025, month: 6, day: 13))!
        let w = ErgWorkout(startDate: day, totalMeters: 2000, pieces: [ErgPiece(orderIndex: 0, metersPerRep: 2000, avgSplitSecPer500: 112.6)])
        let id = w.id
        print("Synthetic lifecycle workout \(id.uuidString)")
        w.dayKey = day
        container.mainContext.insert(w)
        try container.mainContext.save()
        func plan(_ span: HealthSpan? = nil) async throws -> ExportPreview {
            let p = try await exports.preview(ExportRow.all(container), from: day, through: day, zone: zone, overrides: span.map { [id:$0] } ?? [:])
            return try XCTUnwrap(p.first)
        }
        func delivered(_ target: UUID) async throws {
            for _ in 0..<200 {
                if try exports.journal.read().entries[target]?.pending == nil { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw ExportFailure(exports.message ?? "Operation still pending")
        }
        let initial = try await plan()
        XCTAssertEqual(initial.value?.span.kind, .noon)
        let first = try await bridge.own(id, includeWorkout: true)
        XCTAssertNil(first.workout)
        let finish = day.addingTimeInterval(15*3600)
        let confirmed = try HealthSpan.workout(finish: finish, elapsed: 450700, zone: zone)
        try await exports.export(plan(confirmed), in: container)
        var observed = try await bridge.own(id, includeWorkout: true)
        XCTAssertTrue(observed.matches(.init(meters: 2000, span: confirmed), revision: 1))
        w.totalMeters = 2100
        try container.mainContext.save()
        try await exports.export(plan(), in: container)
        observed = try await bridge.own(id, includeWorkout: true)
        XCTAssertTrue(observed.matches(.init(meters: 2100, span: confirmed), revision: 2))
        let scene = WorkoutDeletions()
        let localOnly = try await delete(plan().row, both: false, using: scene, exports: exports, in: container)
        let retained = try await bridge.own(id, includeWorkout: true)
        XCTAssertEqual(retained, observed)
        XCTAssertTrue(try scene.undo(localOnly.id, in: container.mainContext))
        let both = try await delete(plan().row, both: true, using: scene, exports: exports, in: container)
        try await delivered(id)
        let removed = try await bridge.own(id, includeWorkout: true)
        XCTAssertEqual(removed, OwnHealth())
        XCTAssertTrue(try scene.undo(both.id, in: container.mainContext))
        try await delivered(id)
        let restored = try await bridge.own(id, includeWorkout: true)
        XCTAssertTrue(restored.matches(.init(meters: 2100, span: confirmed), revision: 4))
        _ = try await delete(plan().row, both: true, using: scene, exports: exports, in: container)
        try await delivered(id)
        // Exercise the same explicit local writer as the two manual Add routes.
        try await exports.setAutomatic(true)
        let future = ErgWorkout(startDate: day, totalMeters: 5000, pieces: [ErgPiece(orderIndex: 0, reps: 4, metersPerRep: 1000, restSeconds: 150)])
        future.dayKey = day
        let futureID = future.id
        let noon = try HealthSpan.noon(on: day, in: zone)
        XCTAssertTrue(try NewWorkoutWriter().save(WorkoutDraft(StoredWorkout(future).record), in: container, exports: exports, timing: noon))
        try await delivered(futureID)
        let automatic = try await bridge.own(futureID, includeWorkout: true)
        XCTAssertTrue(automatic.matches(.init(meters: 5000, span: noon), revision: 1))
        try await exports.setAutomatic(false)
        // Simulate a user removing this source's disposable quantity in Health.
        try await bridge.remove(futureID, workout: false)
        await exports.resumePending(in: container)
        let missing = try await plan()
        XCTAssertEqual(missing.status, .removed)
        let afterRemoval = try await bridge.own(futureID, includeWorkout: true)
        XCTAssertEqual(afterRemoval, OwnHealth())
        try await verify(true)
    }
}
