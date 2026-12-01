import HealthKit
import SwiftData
import XCTest
@testable import MeteriOS

extension XCTestCase {
    @MainActor func delete(_ row: ExportRow, both: Bool, using scene: WorkoutDeletions,
                           exports: HealthExports, in container: ModelContainer) async throws -> WorkoutDeletion {
        let main = container.mainContext
        func listed() throws -> [ErgWorkout] { try main.fetch(FetchDescriptor<ErgWorkout>()) }
        let selected = try XCTUnwrap(try listed().first { $0.persistentModelID == row.key })
        let token = try await exports.delete(StoredWorkout(selected), both: both, using: scene, in: main, visibleRows: listed)
        return try XCTUnwrap(token)
    }
}

@MainActor private final class MemoryHealth: RowHealthStore {
    var available = true
    var distanceGrant = ExportGrant.allowed
    var workoutGrant = ExportGrant.ask
    var failAck = false
    var denyWorkout = false
    var loseLink = false
    var writes = [Int]()
    var removals = 0
    var records = [UUID: OwnHealth]()
    func authorize(workout: Bool) async throws {
        if distanceGrant == .ask { distanceGrant = .allowed }
        if workout && workoutGrant == .ask { workoutGrant = denyWorkout ? .denied : .allowed }
        guard distanceGrant == .allowed, !workout || workoutGrant == .allowed else { throw ExportFailure("Denied") }
    }
    func validate(_ v: HealthPayload, now: Date) throws {
        guard v.meters >= 0 else { throw ExportFailure("Invalid meters") }
        try SampleLimits(earliest: .distantPast, minimum: 0, maximum: .infinity).validate(v.span, now: now)
    }
    func own(_ id: UUID, includeWorkout: Bool) async throws -> OwnHealth {
        var r = records[id] ?? OwnHealth()
        if !includeWorkout { r.workout = nil }
        return r
    }
    func write(_ id: UUID, intent: ExportIntent) async throws {
        await Task.yield()
        writes.append(intent.revision)
        let d = OwnDistance(id: UUID(), revision: intent.revision, payload: intent.payload)
        let w = intent.payload.span.kind == .workout ? OwnWorkout(id: UUID(), revision: intent.revision, span: intent.payload.span,
                                                              linked: loseLink ? [] : [d.id], meters: Double(intent.payload.meters)) : nil
        records[id] = .init(distance: d, workout: w)
        if failAck { failAck = false; throw ExportFailure("Lost acknowledgement") }
    }
    func remove(_ id: UUID, workout: Bool) async throws { records[id] = nil; removals += 1 }
}

@MainActor final class HealthExportTests: XCTestCase {
    private var dir: URL!
    private var container: ModelContainer!
    private var backend: MemoryHealth!
    private var exports: HealthExports!
    private var zone: TimeZone!
    private var day: Date!

    override func setUpWithError() throws {
        dir = URL.temporaryDirectory.appending(path: "Meter-Health-Synthetic-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: dir.appending(path: "old.store"))])
        backend = MemoryHealth()
        exports = HealthExports(health: backend, journal: ExportJournal(url: dir.appending(path: "ledger/receipts.json")))
        zone = TimeZone(identifier: "America/New_York")!
        day = HealthSpan.calendar(zone).date(from: DateComponents(year: 2025, month: 3, day: 9))!
    }
    override func tearDownWithError() throws {
        container = nil
        if testRun?.totalFailureCount == 0 { try FileManager.default.removeItem(at: dir) }
    }
    @discardableResult private func add(_ meters: Int, id: UUID = UUID(), extra: Bool = false, date: Date? = nil) throws -> ErgWorkout {
        let pieces = extra ? [ErgPiece(orderIndex: -3, reps: 4, metersPerRep: 1000, restSeconds: 150, avgSplitSecPer500: 111.234567890123)] : []
        let w = ErgWorkout(startDate: date ?? day, title: "Synthetic", totalMeters: meters, notes: "Private\n雪", pieces: pieces)
        w.id = id; w.dayKey = date ?? day
        container.mainContext.insert(w)
        try container.mainContext.save()
        return w
    }
    private func preview(zone other: TimeZone? = nil, _ override: [UUID: HealthSpan] = [:]) async throws -> [ExportPreview] {
        try await exports.preview(ExportRow.all(container), from: day.addingTimeInterval(-48*3600), through: day.addingTimeInterval(48*3600),
                                  zone: other ?? zone, overrides: override)
    }
    func testPreviewNoWritesDuplicateAcrossRangeAndDSTTravel() async throws {
        let a = try add(5000, extra: true)
        let b = try add(6000)
        _ = try add(2, id: b.id, date: day.addingTimeInterval(10*86400))
        let plan = try await preview()
        XCTAssertEqual(plan.filter { $0.status == .ambiguous }.count, 1)
        XCTAssertEqual(plan.filter(\.canExport).map(\.value?.meters), [5000])
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appending(path: "ledger").path))
        XCTAssertTrue(backend.writes.isEmpty)
        let target = try XCTUnwrap(plan.first { $0.row.id == a.id })
        let noon = try XCTUnwrap(target.value?.span)
        XCTAssertEqual(noon.start, noon.end)
        XCTAssertEqual(noon.start.timeIntervalSince(day), 11 * 3600)
        let fall = HealthSpan.calendar(zone).date(from: DateComponents(year: 2025, month: 11, day: 2))!
        XCTAssertEqual(try HealthSpan.noon(on: fall, in: zone).end.timeIntervalSince(fall), 13 * 3600)
        XCTAssertThrowsError(try HealthSpan.noon(on: day, in: TimeZone(identifier: "America/Los_Angeles")!))
        let firstTap = Task { try await exports.export(target, in: container) }
        let secondTap = Task { try await exports.export(target, in: container) }
        let attempts = [await firstTap.result, await secondTap.result]
        XCTAssertEqual(attempts.filter { if case .success = $0 { true } else { false } }.count, 1)
        XCTAssertEqual(backend.writes, [1])
        let travel = try await preview(zone: TimeZone(identifier: "Asia/Tokyo"))
        XCTAssertEqual(travel.first { $0.row.id == a.id }?.value?.span, noon)
        XCTAssertEqual(travel.first { $0.row.id == a.id }?.status, .same)
        a.startDate = day.addingTimeInterval(3600.125)
        try container.mainContext.save()
        let dated = try await preview()
        XCTAssertEqual(dated.first { $0.row.id == a.id }?.status, .blocked)
    }

    func testLossOfAcknowledgementPromotionEditAndManualRemoval() async throws {
        let a = try add(5000, extra: true)
        _ = try add(6000)
        let initial = try await preview()
        let first = try XCTUnwrap(initial.first { $0.row.id == a.id })
        backend.failAck = true
        do { try await exports.export(first, in: container); XCTFail() } catch {}
        exports = HealthExports(health: backend, journal: exports.journal)
        let plans = try await preview()
        for plan in plans { try await exports.export(plan, in: container) }
        XCTAssertEqual(backend.writes.sorted(), [1,1])
        XCTAssertEqual(backend.records.values.compactMap(\.distance?.payload.meters).reduce(0,+), 11000)
        XCTAssertTrue(backend.records.values.allSatisfy { $0.workout == nil })
        let span = try HealthSpan.workout(finish: day.addingTimeInterval(14*3600), elapsed: 1_200_500, zone: zone)
        let promoted = try await preview([a.id:span])
        try await exports.export(try XCTUnwrap(promoted.first { $0.row.id == a.id }), in: container)
        XCTAssertEqual(backend.records.values.compactMap(\.workout).count, 1)
        XCTAssertEqual(backend.records[a.id]?.workout?.linked, [try XCTUnwrap(backend.records[a.id]?.distance?.id)])
        XCTAssertEqual(backend.records.values.compactMap(\.distance?.payload.meters).reduce(0,+), 11000)
        a.totalMeters = 5100
        try container.mainContext.save()
        let changed = try await preview()
        try await exports.export(try XCTUnwrap(changed.first { $0.row.id == a.id }), in: container)
        XCTAssertEqual(backend.records[a.id]?.highest, 3)
        backend.records[a.id] = nil
        let missing = try await preview()
        XCTAssertEqual(missing.first { $0.row.id == a.id }?.status, .removed)
        await exports.resumePending(in: container)
        XCTAssertNil(backend.records[a.id])
        try await exports.export(try XCTUnwrap(missing.first { $0.row.id == a.id }), in: container)
        XCTAssertEqual(backend.records[a.id]?.highest, 4)
    }

    func testTimingMustBeConfirmedAndLinkMustVerify() async throws {
        let w = try add(2000)
        let p = try await preview()
        XCTAssertEqual(p[0].value?.span.kind, .noon)
        XCTAssertEqual(HealthSpan.milliseconds("7:30.7"), 450700)
        for bad in ["0","2:60","3:","1.0005","NaN","-7"] { XCTAssertNil(HealthSpan.milliseconds(bad)) }
        let finish = day.addingTimeInterval(15*3600)
        let timed = try HealthSpan.workout(finish: finish, elapsed: 450700, zone: zone)
        XCTAssertEqual(finish.timeIntervalSince(timed.start), 450.7, accuracy: 0.000001)
        var plan = try await preview([w.id:timed])
        backend.denyWorkout = true
        do { try await exports.export(plan[0], in: container); XCTFail() } catch {}
        XCTAssertTrue(backend.records.isEmpty)
        try await exports.export(p[0], in: container)
        backend.workoutGrant = .allowed
        backend.loseLink = true
        plan = try await preview([w.id:timed])
        do { try await exports.export(plan[0], in: container); XCTFail() } catch {}
        XCTAssertNotNil(try exports.journal.read().entries[w.id]?.pending)
        XCTAssertEqual(backend.records[w.id]?.distance?.payload.meters, 2000)
        backend.distanceGrant = .denied
        let denied = try await preview()
        XCTAssertEqual(denied[0].status, .blocked)
    }

    func testDurableAutomaticPauseLocalSaveAndExplicitRetry() async throws {
        XCTAssertFalse(exports.automatic)
        try await exports.setAutomatic(true)
        let id = UUID()
        let span = try HealthSpan.noon(on: day, in: zone)
        try exports.stageNew(id: id, day: day, meters: 5000, span: span)
        do { try await exports.resume(id, in: container); XCTFail() } catch {}
        XCTAssertTrue(backend.writes.isEmpty)
        _ = try add(5000, id: id)
        try await exports.setAutomatic(false)
        exports = HealthExports(health: backend, journal: exports.journal)
        await exports.resumePending(in: container)
        XCTAssertTrue(backend.writes.isEmpty)
        try await exports.resume(id, in: container, explicit: true)
        XCTAssertEqual(backend.writes, [1])
        let saved = ErgWorkout(startDate: day, totalMeters: 6000)
        XCTAssertTrue(try NewWorkoutWriter().save(WorkoutDraft(StoredWorkout(saved).record), in: container, exports: exports, timing: nil))
        XCTAssertEqual(try ExportRow.all(container).count, 2)
        XCTAssertEqual(backend.writes, [1])
        try await exports.setAutomatic(true)
        backend.failAck = true
        let piece = ErgPiece(orderIndex: 0, reps: 4, metersPerRep: 1000, restSeconds: 150, avgSplitSecPer500: 111.5)
        let local = ErgWorkout(startDate: day, totalMeters: 5000, notes: "Private", pieces: [piece])
        local.dayKey = day
        XCTAssertTrue(try NewWorkoutWriter().save(WorkoutDraft(StoredWorkout(local).record), in: container, exports: exports, timing: span))
        for _ in 0..<100 where exports.message == nil { await Task.yield() }
        let reader = ModelContext(container)
        let committed = try XCTUnwrap(try reader.fetch(FetchDescriptor<ErgWorkout>()).first { $0.id == local.id })
        XCTAssertEqual(committed.pieces.map(\.id), [piece.id])
        XCTAssertEqual(committed.totalMeters, 5000)
        XCTAssertNotNil(try exports.journal.read().entries[local.id]?.pending)
        try await exports.resume(local.id, in: container, explicit: true)
        XCTAssertEqual(backend.records[local.id]?.distance?.payload.meters, 5000)
        XCTAssertEqual(backend.writes, [1,1])
    }

    func testLocalOnlyBothStoresUndoAndRestoredUUID() async throws {
        let a = try add(5000, extra: true)
        a.sessionElapsedMs = 450_700
        let piece = try XCTUnwrap(a.pieces.first)
        piece.targetDurationMsPerRep = 300_000
        piece.metersPerRep = 0
        piece.measuredGroupWorkMs = 1_200_113
        let distances = Data("[1199,1200,1201,1203]".utf8)
        piece.achievedMetersByRepData = distances
        try container.mainContext.save()
        let id = a.id
        let plan = try await preview()
        try await exports.export(plan[0], in: container)
        let scene = WorkoutDeletions()
        let token = try await delete(plan[0].row, both: false, using: scene, exports: exports, in: container)
        XCTAssertTrue(try ExportRow.all(container).isEmpty)
        XCTAssertNotNil(backend.records[id])
        XCTAssertTrue(try scene.undo(token.id, in: container.mainContext))
        let restored = try await preview()
        XCTAssertEqual(restored[0].status, .same)
        let oldJournal = exports.journal
        exports = HealthExports(health: backend, journal: ExportJournal(url: dir.appending(path: "new-install/receipts.json")))
        let importedID = try await preview()
        XCTAssertEqual(importedID[0].status, .same)
        XCTAssertTrue(importedID[0].needsReceipt)
        try await exports.export(importedID[0], in: container)
        XCTAssertEqual(try exports.journal.read().entries[id]?.receiptRevision, 1)
        XCTAssertEqual(backend.writes, [1])
        exports = HealthExports(health: backend, journal: oldJournal)
        let removed = try await delete(restored[0].row, both: true, using: scene, exports: exports, in: container)
        for _ in 0..<100 where backend.records[id] != nil { await Task.yield() }
        XCTAssertNil(backend.records[id])
        XCTAssertThrowsError(try scene.undo(removed.id, in: container.mainContext) { _ in
            throw CocoaError(.fileWriteOutOfSpace)
        })
        XCTAssertEqual(scene.stack.first?.id, removed.id)
        let reserved = try XCTUnwrap(exports.journal.read().entries[id])
        XCTAssertTrue(reserved.removed)
        XCTAssertNil(reserved.pending)
        XCTAssertTrue(try ExportRow.all(container).isEmpty)
        XCTAssertTrue(try scene.undo(removed.id, in: container.mainContext))
        for _ in 0..<100 where backend.records[id] == nil { await Task.yield() }
        XCTAssertEqual(backend.records[id]?.distance?.payload.meters, 5000)
        XCTAssertEqual(backend.records[id]?.distance?.revision, reserved.revision)
        let reader = ModelContext(container)
        let rows = try reader.fetch(FetchDescriptor<ErgWorkout>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(token.source.record, StoredWorkout(rows[0]).record)
        XCTAssertEqual(rows[0].sessionElapsedMs, 450_700)
        let restoredPiece = try XCTUnwrap(rows[0].pieces.first)
        XCTAssertEqual(restoredPiece.measuredGroupWorkMs, 1_200_113)
        XCTAssertEqual(restoredPiece.targetDurationMsPerRep, 300_000)
        XCTAssertEqual(restoredPiece.achievedMetersByRepData, distances)
    }
}
