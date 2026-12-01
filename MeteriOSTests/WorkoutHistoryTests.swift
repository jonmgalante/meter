import SwiftData
import XCTest
@testable import MeteriOS

@MainActor
final class WorkoutHistoryTests: XCTestCase {
    private func deleteVisible(_ target: HistoryRowTarget, matching criteria: HistoryCriteria,
                               listed: [ErgWorkout], in context: ModelContext) throws -> Bool {
        guard let row = HistoryRowActions.resolve(target, matching: criteria, in: listed),
              HistoryRowActions.resolve(target, matching: criteria, in: try context.fetch(FetchDescriptor<ErgWorkout>())) != nil else { return false }
        return try WorkoutDeletions().delete(WorkoutRowID(row), visible: listed.filter(criteria.predicate()), in: context)
    }

    func testRowFinishRoundsOnceAtRecordedPrecision() {
        XCTAssertEqual(WorkoutListRow.estimatedFinish(pace: 112.6, meters: 2000), 450_400)
        // 64.35 seconds lands exactly halfway between displayed tenths.
        XCTAssertEqual(WorkoutListRow.estimatedFinish(pace: 128.7, meters: 250), 64_400)
        XCTAssertEqual(WorkoutListRow.estimatedFinish(pace: 128.75, meters: 250), 64_380)
        XCTAssertEqual(WorkoutListRow.estimatedFinish(pace: 128.753, meters: 250), 64_377)
        XCTAssertNil(WorkoutListRow.estimatedFinish(pace: nil, meters: 2000))
        XCTAssertNil(WorkoutListRow.estimatedFinish(pace: .infinity, meters: 2000))
        XCTAssertNil(WorkoutListRow.estimatedFinish(pace: 120, meters: 0))
        XCTAssertNil(WorkoutListRow.estimatedFinish(pace: 120, meters: .max))
    }

    func testCollidingUUIDCanOpenButCannotCreateAnAmbiguousUndo() throws {
        try withStore(disposableStore()) { main in
            let a = workout("A", [group(0, 4, 1000, 60)])
            let b = workout("B", [group(0, 4, 1000, 150)])
            b.id = a.id
            b.pieces[0].id = a.pieces[0].id
            main.insert(a)
            main.insert(b)
            try main.save()
            let before = try history(main).map(\.token)
            let filter = HistoryCriteria(search: "4x1k 2:30")
            XCTAssertTrue(HistoryRowActions.resolve(HistoryRowTarget(b), matching: filter, in: [a,b]) === b)
            XCTAssertThrowsError(try deleteVisible(HistoryRowTarget(b), matching: filter, listed: [a,b], in: main))
            XCTAssertEqual(try history(main).map(\.token), before)
            XCTAssertEqual(try main.fetchCount(FetchDescriptor<ErgWorkout>()), 2)
        }
    }

    private func group(_ i: Int, _ reps: Int, _ meters: Int, _ rest: Int?, _ split: Double? = nil) -> ErgPiece {
        let piece = ErgPiece(orderIndex: i, reps: reps, metersPerRep: meters, restSeconds: rest, avgSplitSecPer500: split)
        piece.reps = reps
        return piece
    }

    private func workout(_ title: String, _ groups: [ErgPiece], _ total: Int = 5000) -> ErgWorkout {
        ErgWorkout(startDate: Date(timeIntervalSinceReferenceDate: 800000000.625),
                   title: title, totalMeters: total, pieces: groups)
    }

    func testReviewedStoreBrowsingAndFilteredExportAreReadOnlyAcrossReopen() throws {
        let url = try disposableStore(prior: true)
        let tokens = try withStore(url) { context in
            try assertReviewedGraph(context)
            let before = try history(context).map(\.token)
            let all = try context.fetch(FetchDescriptor<ErgWorkout>())
            let full = HistoryCriteria().sections(in: all)
            XCTAssertEqual(full.count, 2)
            XCTAssertEqual(full.first?.workouts.map(\.id), [fixtureID(2), fixtureID(1)])
            let initiallyFirst = HistoryRowTarget(try XCTUnwrap(full.first?.workouts.first))
            var filter = HistoryCriteria(search: "4 × 1,000 m", oldestFirst: true, rest: .seconds(150))
            let shown = filter.sections(in: all).flatMap(\.workouts)
            XCTAssertEqual(shown.map(\.id), [fixtureID(1)])
            let current = try XCTUnwrap(shown.first)
            XCTAssertTrue(HistoryRowActions.resolve(HistoryRowTarget(current), matching: filter, in: all) === current)
            XCTAssertNil(HistoryRowActions.resolve(initiallyFirst, matching: filter, in: all))
            XCTAssertFalse(try deleteVisible(initiallyFirst, matching: filter, listed: all, in: context))
            XCTAssertEqual(HistoryCriteria.like(current).sections(in: all).flatMap(\.workouts).map(\.id), [fixtureID(1)])
            filter = HistoryCriteria()
            XCTAssertEqual(filter.sections(in: all).flatMap(\.workouts).count, 3)
            let export = try BackupStore.snapshot(for: context)
            XCTAssertEqual(export.workouts.count, 3)
            XCTAssertEqual(export.pieces.count, 3)
            XCTAssertEqual(export.workouts.flatMap(\.pieces).count, 2)
            XCTAssertFalse(context.hasChanges)
            XCTAssertEqual(try history(context).map(\.token), before)
            return before
        }
        try withStore(url) { context in
            try assertReviewedGraph(context)
            XCTAssertEqual(try history(context).map(\.token), tokens)
        }
    }

    func testSearchSameGroupDateAndSessionSemantics() {
        let mixed = workout("Café", [group(0, 4, 1000, 60, 120.4), group(1, 10, 250, 150), group(2, 1, 6000, nil)], 13250)
        mixed.notes = "Blåbær 🚣"
        let zero = workout("", [group(0, 10, 250, 0)])
        let total = workout("River", [], 6000)
        total.notes = "Planned 4 × 1,000 m for next time"
        let incomplete = workout("", [group(0, 0, -4, nil)], 7)
        for input in ["4x1k", "4 × 1,000 m", "1x6k", "10x250", "cafe", "blåbær", "2:00.4", "2:30 rest"] {
            XCTAssertTrue(HistoryCriteria(search: input).predicate()(mixed), input)
        }
        for input in ["14x1k", "4x10k", "1x6", "0x250", "4x1k 2:30"] {
            XCTAssertFalse(HistoryCriteria(search: input).predicate()(mixed), input)
        }
        XCTAssertTrue(HistoryCriteria(search: "4x1k").predicate()(total))
        total.notes = "14 × 1,000 m"
        XCTAssertFalse(HistoryCriteria(search: "4x1k").predicate()(total))
        XCTAssertTrue(HistoryCriteria(search: "river", sessionTotal: 6000).predicate()(total))
        XCTAssertFalse(HistoryCriteria(meters: 6000).predicate()(total))
        XCTAssertTrue(HistoryCriteria(reps: 0, meters: -4, rest: .unknown).predicate()(incomplete))
        XCTAssertTrue(HistoryCriteria(reps: 10, meters: 250, rest: .seconds(150), sessionTotal: 13250).predicate()(mixed))
        XCTAssertFalse(HistoryCriteria(reps: 4, meters: 250, rest: .seconds(150)).predicate()(mixed))
        XCTAssertFalse(HistoryCriteria(search: "4x1k", rest: .seconds(150)).predicate()(mixed))
        XCTAssertTrue(HistoryCriteria(search: "10x250 2:30").predicate()(mixed))
        XCTAssertFalse(HistoryCriteria(reps: 10, rest: .unknown).predicate()(zero))
        XCTAssertTrue(HistoryCriteria(reps: 10, rest: .seconds(0)).predicate()(zero))
        XCTAssertFalse(HistoryCriteria(reps: 1, rest: .seconds(0)).predicate()(mixed))
        XCTAssertTrue(HistoryCriteria(reps: 1, rest: .unknown).predicate()(mixed))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let key = Date(timeIntervalSince1970: 1710053999.125) // DST transition day
        mixed.dayKey = key
        let next = cal.date(byAdding: .day, value: 1, to: key)!
        XCTAssertTrue(HistoryCriteria(from: key, through: key).predicate(calendar: cal)(mixed))
        XCTAssertFalse(HistoryCriteria(from: next).predicate(calendar: cal)(mixed))
        mixed.dayKey = cal.startOfDay(for: next)
        XCTAssertFalse(HistoryCriteria(through: key).predicate(calendar: cal)(mixed))
    }

    func testSimilarUsesOrderedTargetsAndOrdinaryTotalFilter() {
        let b = workout("B", [group(1, 1, 500, nil), group(0, 4, 1000, 150, 113.7)])
        let c = workout("C", [group(6, 4, 1000, 150, 130), group(7, 1, 500, nil)], 5950)
        c.notes = "Another result"
        c.dayKey = .distantPast
        let similar = HistoryCriteria.like(b)
        XCTAssertTrue(similar.predicate()(c))
        XCTAssertTrue(similar.descriptions.joined().contains("Rest unknown"))
        c.pieces[0].orderIndex = 8
        XCTAssertFalse(similar.predicate()(c))
        c.pieces[0].orderIndex = 6
        c.pieces[1].restSeconds = 0
        XCTAssertFalse(similar.predicate()(c))
        c.pieces[1].restSeconds = nil
        c.pieces[1].reps = 2
        XCTAssertFalse(similar.predicate()(c))
        c.pieces[1].reps = 1
        c.pieces[1].metersPerRep = 499
        XCTAssertFalse(similar.predicate()(c))
        let ordinary = HistoryCriteria.like(workout("", [], 5950))
        XCTAssertNil(ordinary.similar)
        XCTAssertEqual(ordinary.sessionTotal, 5950)
        XCTAssertTrue(ordinary.predicate()(c))
    }

    func testStaleVisibilityMovedIdentityAndCascade() throws {
        let url = try disposableStore()
        var removed: HistoryRowTarget?
        var survivorPiece: UUID?
        try withStore(url) { context in
            let a = workout("A", [group(0, 4, 1000, 60)])
            let b = workout("B", [group(0, 4, 1000, 150), group(1, 1, 500, nil)])
            let c = workout("C", [group(0, 4, 1000, 150)])
            let orphan = group(9, 3, 333, nil)
            a.startDate.addTimeInterval(3600)
            c.dayKey.addTimeInterval(-86400)
            for w in [a, b, c] { context.insert(w) }
            context.insert(orphan)
            try context.save()
            let all = [a, b, c]
            let full = HistoryCriteria()
            let narrowed = HistoryCriteria(search: "4x1k 2:30")
            let targetA = HistoryRowTarget(a), targetB = HistoryRowTarget(b)
            XCTAssertTrue(full.sections(in: all).first?.workouts.first === a)
            XCTAssertTrue(narrowed.sections(in: all).first?.workouts.first === b)
            XCTAssertTrue(HistoryRowActions.resolve(targetB, matching: narrowed, in: all) === b)
            let before = try history(context).map(\.token)
            XCTAssertNil(HistoryRowActions.resolve(targetA, matching: narrowed, in: all))
            XCTAssertNil(HistoryRowActions.resolve(targetB, matching: narrowed, in: [b, b]))
            XCTAssertFalse(try deleteVisible(targetA, matching: narrowed, listed: all, in: context))
            XCTAssertFalse(try deleteVisible(targetB, matching: narrowed, listed: [b, b], in: context))
            XCTAssertFalse(try deleteVisible(targetB, matching: full, listed: [a, c], in: context))
            XCTAssertFalse(context.hasChanges)
            XCTAssertEqual(try history(context).map(\.token), before)
            var oldest = narrowed
            oldest.oldestFirst = true
            XCTAssertTrue(oldest.sections(in: all).first?.workouts.first === c)
            XCTAssertTrue(HistoryRowActions.resolve(targetB, matching: oldest, in: all.reversed()) === b)
            XCTAssertTrue(try deleteVisible(targetB, matching: oldest, listed: all, in: context))
            try context.save()
            XCTAssertNil(HistoryRowActions.resolve(targetB, matching: narrowed, in: try context.fetch(FetchDescriptor<ErgWorkout>())))
            XCTAssertFalse(try deleteVisible(targetB, matching: full, listed: all, in: context))
            removed = targetB
            survivorPiece = a.pieces.first?.id
        }
        try withStore(url) { context in
            let all = try context.fetch(FetchDescriptor<ErgWorkout>())
            XCTAssertEqual(Set(all.map(\.title)), ["A", "C"])
            let a = try XCTUnwrap(all.first { $0.title == "A" })
            XCTAssertEqual(a.pieces.map(\.id), [try XCTUnwrap(survivorPiece)])
            XCTAssertEqual(a.pieces.first?.restSeconds, 60)
            XCTAssertNil(HistoryRowActions.resolve(try XCTUnwrap(removed), matching: HistoryCriteria(), in: all))
            XCTAssertEqual(try context.fetch(FetchDescriptor<ErgPiece>()).count, 3)
            XCTAssertEqual(all.flatMap(\.pieces).count, 2)
        }
    }

    func testCapturedAddTargetSurvivesTemporaryIDPromotion() throws {
        let url = try disposableStore()
        try withStore(url) { context in
            context.autosaveEnabled = false
            let added = workout("New", [group(0, 1, 2000, nil)], 5432)
            context.insert(added)
            let temporary = added.persistentModelID
            let target = HistoryRowTarget(added)
            let navigation = Set([target])
            XCTAssertTrue(HistoryRowActions.resolve(target, matching: HistoryCriteria(), in: [added]) === added)
            try context.save()
            XCTAssertNotEqual(added.persistentModelID, temporary)
            let rows = try context.fetch(FetchDescriptor<ErgWorkout>())
            XCTAssertTrue(navigation.contains(HistoryRowTarget(added)))
            XCTAssertTrue(target.attached === added)
            XCTAssertTrue(HistoryRowActions.resolve(target, matching: HistoryCriteria(), in: rows) === added)
            XCTAssertFalse(context.hasChanges)
        }
    }

    func testSharedPhysicalPieceBlocksDeleteEvenWhenOtherOwnerIsFilteredOut() throws {
        let url = try disposableStore()
        try withStore(url) { context in
            let shared = group(0, 1, 1000, nil)
            let a = workout("A", [shared])
            let b = workout("B", [])
            context.insert(a)
            context.insert(b)
            try context.save()
            b.pieces = [shared]
            let ids = try context.fetch(FetchDescriptor<ErgWorkout>()).filter {
                $0.pieces.contains { $0.persistentModelID == shared.persistentModelID }
            }
            guard ids.count == 2 else {
                XCTFail("The fixture needs two visible references to the same physical piece.")
                return
            }
            XCTAssertThrowsError(try deleteVisible(HistoryRowTarget(a), matching: HistoryCriteria(search: "A"),
                                                   listed: [a], in: context))
            XCTAssertFalse(a.isDeleted)
            XCTAssertFalse(b.isDeleted)
            XCTAssertFalse(shared.isDeleted)
            context.rollback()
        }
    }

    func testEqualDatesAndUUIDsHaveRepeatableOrderAcrossReopen() throws {
        let url = try disposableStore()
        let titles = try withStore(url) { context in
            let a = workout("Left", []), b = workout("Right", [])
            b.id = a.id
            context.insert(a)
            context.insert(b)
            try context.save()
            let ordered = HistoryCriteria().sections(in: [a,b]).flatMap(\.workouts).map(\.persistentModelID)
            XCTAssertEqual(HistoryCriteria().sections(in: [b,a]).flatMap(\.workouts).map(\.persistentModelID), ordered)
            XCTAssertEqual(HistoryCriteria(oldestFirst: true).sections(in: [b,a]).flatMap(\.workouts).map(\.persistentModelID), ordered)
            return HistoryCriteria().sections(in: [a,b]).flatMap(\.workouts).map(\.title)
        }
        try withStore(url) { context in
            let all = try context.fetch(FetchDescriptor<ErgWorkout>())
            XCTAssertEqual(HistoryCriteria().sections(in: all).flatMap(\.workouts).map(\.title), titles)
        }
    }

    func testUnusualUnitsAndSafeArithmetic() {
        XCTAssertEqual(TimeFormat.formatSplit(119.99), "2:00.0")
        XCTAssertEqual(TimeFormat.formatSplit(0), "0:00.0")
        XCTAssertEqual(TimeFormat.formatSplit(nil), "")
        XCTAssertEqual(TimeFormat.formatSplit(.infinity), "Unavailable")
        XCTAssertEqual(TimeFormat.formatSplit(.nan), "Unavailable")
        XCTAssertTrue(TimeFormat.formatSplit(.greatestFiniteMagnitude).hasSuffix(" s"))
        XCTAssertEqual(TimeFormat.formatRest(Int.min), "\(Int.min) s")
        XCTAssertNil(WorkoutHistory.workMeters([]))
        XCTAssertNil(WorkoutHistory.workMeters([group(0, Int.max, 2, nil)]))
        XCTAssertNil(WorkoutHistory.workMeters([group(0, 1, Int.max, nil), group(1, 1, 1, nil)]))
        XCTAssertNil(WorkoutHistory.workMeters([group(0, 0, 1000, nil)]))
        XCTAssertEqual(WorkoutHistory.workMeters([group(0, 4, 1000, nil), group(1, 1, 500, 0)]), 4500)
        XCTAssertEqual(WorkoutHistory.dateLabel(Date(timeIntervalSinceReferenceDate: .greatestFiniteMagnitude)), "Date unavailable")
        XCTAssertNil(IntervalSearch(whole: "900000000000000000000x1k"))
        XCTAssertNil(IntervalSearch(whole: "1x1k 1900000000000000000:30"))
    }
}
