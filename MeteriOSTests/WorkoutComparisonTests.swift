import SwiftData
import XCTest
@testable import MeteriOS

@MainActor
final class WorkoutComparisonTests: XCTestCase {
    private var directory: URL!
    private var store: ModelContainer!
    private var calendar: Calendar!
    private var origin: Date!

    override func setUpWithError() throws {
        continueAfterFailure = false
        directory = FileManager.default.temporaryDirectory.appending(path: "Synthetic-Comparisons-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        print("Disposable comparison store \(directory.path)")
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        store = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: directory.appending(path: "work.store"))])
        store.mainContext.autosaveEnabled = false
        calendar = Calendar.current
        origin = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_749_081_600))
    }

    override func tearDownWithError() throws {
        store = nil
        if testRun?.totalFailureCount == 0 { try FileManager.default.removeItem(at: directory) }
    }

    private func piece(_ reps: Int = 1, _ meters: Int = 2000, _ rest: Int? = nil, _ split: Double? = 112.6,
                       order: Int = 0) -> ErgPiece {
        ErgPiece(orderIndex: order, reps: reps, metersPerRep: meters, restSeconds: rest, avgSplitSecPer500: split)
    }

    @discardableResult
    private func row(_ title: String, _ day: Int, _ pieces: [ErgPiece], total: Int = 6000, hour: Int = 0) throws -> ErgWorkout {
        let date = calendar.date(byAdding: .day, value: day, to: origin)!
        let w = ErgWorkout(startDate: date.addingTimeInterval(Double(hour * 3600)), title: title, totalMeters: total,
                           notes: "Dock, 雪\nSecond line", pieces: pieces)
        store.mainContext.insert(w)
        try store.mainContext.save()
        return w
    }

    private func comparison(_ w: ErgWorkout) throws -> WorkoutComparison {
        try XCTUnwrap(WorkoutComparison(selectedID: w.persistentModelID, history: ComparisonSession.read(in: store)))
    }

    func testSummary2kAndContinuousDistanceUseDifferentBenchmarks() throws {
        try row("Single", 0, [piece()])
        try row("Intervals", 1, [piece(4, 2000, 150, 105)])
        let single = try row("Selected 2k", 2, [piece()])
        let report = try comparison(single)
        XCTAssertEqual(report.bestEstimate.map(\.session.title), ["Single"])
        XCTAssertEqual(report.bestEstimate.first?.score?.text, "≈ 7:30.4")
        let all = try store.mainContext.fetch(FetchDescriptor<ErgWorkout>())
        let highlight = try XCTUnwrap(HighlightEngine.computeHighlights(workouts: all).first { $0.kind == .best2kEver })
        XCTAssertEqual(highlight.primaryValue, "1:45.0 /500m")
        XCTAssertEqual(highlight.body, "≈ 7:00.0 for 2k")

        try row("Only total", 0, [], total: 6000)
        try row("Warmup included", 1, [piece(1, 5000)], total: 6000)
        try row("Continuous", 0, [piece(1, 6000)], total: 6550)
        let six = try row("Selected 6k", 2, [piece(1, 6000)])
        XCTAssertEqual(try comparison(six).last.map(\.session.title), ["Continuous"])
        let totals = try row("Only total again", 2, [], total: 6000)
        let noPlan = try comparison(totals)
        XCTAssertEqual(noPlan.earlierCount, 1)
        XCTAssertTrue(noPlan.best.isEmpty && noPlan.bestEstimate.isEmpty && noPlan.last.isEmpty)
        XCTAssertNil(noPlan.benchmark)
    }

    func testRestOrderAndGroupAverages() throws {
        for rest in [150, 180, 0, nil] as [Int?] {
            let name = rest.map(String.init) ?? "unknown"
            try row(name, 0, [piece(4, 1000, rest, 120)])
            let selected = try row("Selected \(name)", 1, [piece(4, 1000, rest, 110)])
            let report = try comparison(selected)
            XCTAssertEqual(report.last.map(\.session.title), [name])
            XCTAssertEqual(report.last.first?.score?.text, "≈ 16:00")
            XCTAssertEqual(report.bestEstimate.count, rest == nil ? 0 : 1)
        }
        try row("Short intervals", 0, [piece(10, 250, 45, 100)])
        let short = try row("Short today", 1, [piece(10, 250, 45)])
        XCTAssertEqual(try comparison(short).bestEstimate.first?.score?.text, "≈ 8:20")
        try row("In order", 0, [piece(1, 1000, 0, 120, order: -5), piece(2, 500, 45, 100, order: 8)])
        try row("Reverse", 0, [piece(2, 500, 45, 100, order: 0), piece(1, 1000, 0, 120, order: 1)])
        let ordered = try row("Selected", 2, [piece(2, 500, 45, 100, order: 3), piece(1, 1000, 0, 120, order: 1)])
        XCTAssertEqual(try comparison(ordered).bestEstimate.map(\.session.title), ["In order"])
    }

    func testEarlierOnlyDatePrecisionLastAndTies() throws {
        let first = try row("Earlier", 0, [piece()])
        XCTAssertTrue(try comparison(first).last.isEmpty)
        try row("Tied A", 1, [piece(1, 2000, nil, 110)])
        try row("Tied B", 1, [piece(1, 2000, nil, 110.04)], hour: 11)
        try row("Missing", 2, [piece(1, 2000, nil, nil)])
        let selected = try row("Selected", 3, [piece(1, 2000, nil, 90)])
        first.id = selected.id // app UUIDs can repeat in the unversioned model
        try store.mainContext.save()
        try row("Same day", 3, [piece(1, 2000, nil, 80)], hour: 7)
        try row("Later", 4, [piece(1, 2000, nil, 70)])
        let report = try comparison(selected)
        XCTAssertEqual(Set(report.last.map(\.session.title)), ["Tied A", "Tied B"])
        XCTAssertEqual(Set(report.bestEstimate.map(\.session.title)), ["Tied A", "Tied B"])
        XCTAssertEqual(report.chart.count, 3)
        XCTAssertEqual(report.earlierCount, 4)
        XCTAssertEqual(report.days.flatMap(\.entries).filter { !$0.earlier }.map(\.session.title), ["Same day"])
        XCTAssertTrue(report.days.flatMap(\.entries).contains { $0.session.title == "Missing" && $0.score == nil })
        let timedAnchor = try row("With time", 3, [piece()], hour: 12)
        let timedReport = try comparison(timedAnchor)
        XCTAssertEqual(timedReport.last.map(\.session.title), ["Same day"])
        XCTAssertEqual(timedReport.benchmark?.leader.session.title, "Same day")
    }

    func testCompleteWorkAndSourcePrecision() {
        typealias P = ComparisonSession.Piece
        func group(_ target: ComparisonSession.Target, _ reps: Int, _ time: Int64?, _ split: Double?, _ achieved: Int?) -> P {
            P(order: 0, group: .init(target: target, reps: reps, rest: 150), measuredMs: time, split: split, achievedMeters: achieved)
        }
        let two = group(.distance(2000), 1, 450700, 112.6, nil)
        XCTAssertEqual(ComparisonScore.result(for: [two])?.text, "7:30.7")
        XCTAssertEqual(ComparisonScore.result(for: [group(.distance(2000), 1, 450701, nil, nil)])?.text, "7:30.701")
        XCTAssertNil(ComparisonScore.result(for: [group(.distance(2000), 1, 0, nil, nil)]))
        let set = group(.distance(2000), 4, 1_800_001, 100, nil)
        XCTAssertEqual(ComparisonScore.result(for: [set])?.text, "30:00.001")
        let timed = group(.duration(300000), 4, nil, nil, 4803)
        XCTAssertEqual(ComparisonScore.result(for: [timed])?.value, 4803)
        XCTAssertEqual(ComparisonScore.result(for: [group(.duration(300000), 4, nil, nil, 0)])?.value, 0)
        XCTAssertNil(ComparisonScore.result(for: [two, timed]))
        let distance = group(.distance(2000), 1, 480000, nil, nil)
        let duration = group(.duration(300000), 1, 300000, nil, 1000)
        XCTAssertEqual(ComparisonScore.result(for: [distance, duration])?.text, "2:10 /500 m")
        XCTAssertEqual(ComparisonScore.result(for: [distance, group(.duration(300000), 1, nil, 150, 1000)])?.text, "≈ 2:10 /500 m")
        for split in [Double.nan, .infinity, -1, 0, .greatestFiniteMagnitude] {
            XCTAssertNil(ComparisonScore.result(for: [group(.distance(2000), 1, nil, split, nil)]))
        }
        XCTAssertNil(ComparisonScore.result(for: [group(.distance(.max), 10, 450000, nil, nil)]))
    }

    func testPriorBenchmarkUsesStrictDatesRestAndRoundedEstimates() throws {
        func set(_ split: Double, rest: Int = 150) -> ErgPiece { piece(4, 1000, rest, split) }
        let prior = try row("July", 1, [set(118.5)])
        try row("Longer rest", 0, [set(97, rest: 180)])
        let faster = try row("August", 2, [set(116.5)])
        let slower = try row("November", 4, [set(117.5)])
        XCTAssertEqual(try comparison(slower).benchmark?.difference, "8 seconds slower")
        try row("Unordered peer", 2, [set(100)], hour: 7)
        var report = try comparison(faster)
        XCTAssertEqual(report.benchmark?.leader.id, prior.persistentModelID)
        XCTAssertEqual(report.benchmark?.difference, "16 seconds faster")
        XCTAssertEqual(report.benchmark?.onlyPriorOfSource, true)
        XCTAssertTrue(report.hasUnorderedPeers)

        let differentPlan = try row("No match", 5, [piece(1, 1900)])
        XCTAssertNil(try comparison(differentPlan).benchmark)
        // The previously unordered peer is strictly earlier for November.
        XCTAssertEqual(try comparison(slower).benchmark?.score.text, "≈ 13:20")
        let tie = try row("Tie", 3, [set(116.54, rest: 45)])
        XCTAssertNil(try comparison(tie).benchmark)
        try row("Prior at split precision", 1, [set(116.50, rest: 45)])
        try row("Another prior", 0, [set(116.51, rest: 45)])
        report = try comparison(tie)
        XCTAssertEqual(report.benchmark?.tieCount, 2)
        XCTAssertEqual(report.benchmark?.difference, "Tied · 0 seconds")
    }

    func testBenchmarkKeepsMeasuredAndEstimatedSourcesSeparate() throws {
        let estimate = try row("Split only", 0, [piece()])
        func measured(_ ms: Int64) -> ErgPiece {
            let group = piece()
            group.measuredGroupWorkMs = ms
            return group
        }
        let first = try row("First measured", 1, [measured(450125)])
        var report = try comparison(first)
        XCTAssertEqual(report.benchmark?.leader.id, estimate.persistentModelID)
        XCTAssertNil(report.benchmark?.difference)
        report = try comparison(row("Second measured", 2, [measured(449875)]))
        XCTAssertEqual(report.benchmark?.leader.id, first.persistentModelID)
        XCTAssertEqual(report.benchmark?.difference, "0.25 seconds faster")
        XCTAssertEqual(try comparison(row("New estimate", 3, [piece()])).benchmark?.leader.id, estimate.persistentModelID)
        report = try comparison(row("No score", 4, [piece(1, 2000, nil, nil)]))
        XCTAssertNotNil(report.benchmark)
        XCTAssertNil(report.benchmark?.difference)
    }

    func testDifferencesUseRecordedMetersOrPacePer500() throws {
        func timed(_ meters: Int) -> ErgPiece {
            let group = piece(2, 0, 60, nil)
            group.targetDurationMsPerRep = 300000
            group.achievedGroupMeters = meters
            return group
        }
        try row("Earlier", 1, [timed(2500)])
        XCTAssertEqual(try comparison(row("Farther", 2, [timed(2620)])).benchmark?.difference, "120 meters farther")
        XCTAssertEqual(try comparison(row("Shorter", 3, [timed(2400)])).benchmark?.difference, "220 meters shorter")
        let pace = ComparisonScore(metric: .workPace, value: 120125, estimated: false)
        XCTAssertEqual(pace.difference(from: .init(metric: .workPace, value: 120250, estimated: false)),
                       "0.125 seconds faster per 500 meters")
        XCTAssertNil(pace.difference(from: .init(metric: .workTime, value: 120250, estimated: false)))
    }

    func testEditingDeletingAndReinsertingPriorBestRefreshesTheReport() throws {
        let old = try row("First", 0, [piece(1, 2000, nil, 111)])
        let second = try row("Second", 1, [piece(1, 2000, nil, 115)])
        let anchor = try row("Selected", 2, [piece()])
        XCTAssertEqual(try comparison(anchor).bestEstimate.first?.session.title, "First")
        let writer = ModelContext(store!)
        writer.autosaveEnabled = false
        let changed = try XCTUnwrap(writer.model(for: old.persistentModelID) as? ErgWorkout)
        changed.pieces[0].avgSplitSecPer500 = 118
        try writer.save()
        XCTAssertEqual(try comparison(anchor).bestEstimate.first?.session.title, "Second")
        let winning = try XCTUnwrap(writer.model(for: second.persistentModelID) as? ErgWorkout)
        let restoredID = winning.id
        writer.delete(winning)
        try writer.save()
        XCTAssertEqual(try comparison(anchor).earlierCount, 1)
        XCTAssertEqual(try comparison(anchor).bestEstimate.first?.session.title, "First")
        let restored = ErgWorkout(startDate: origin, title: "Second", totalMeters: 6000, pieces: [piece(1, 2000, nil, 110)])
        restored.id = restoredID
        writer.insert(restored)
        try writer.save()
        XCTAssertEqual(try comparison(anchor).bestEstimate.first?.session.id, restored.persistentModelID)
    }

    func testStoredDurationResultsMeasuredBestUndoAndRestore() throws {
        func timed(_ total: Int?, _ reps: [Int]? = nil) throws -> ErgPiece {
            let p = piece(4, 0, 150, nil)
            p.targetDurationMsPerRep = 300000
            p.achievedGroupMeters = total
            p.achievedMetersByRepData = try reps.map { try JSONEncoder().encode($0) }
            return p
        }
        let fast = try row("Group total", 0, [timed(4803)])
        try row("Unequal reps", 1, [timed(nil, [1199, 1200, 1201, 1203])])
        try row("Missing result", 2, [timed(nil)])
        let anchor = try row("Today", 3, [timed(5000)])
        var report = try comparison(anchor)
        XCTAssertEqual(report.best.map(\.score?.value), [4803, 4803])
        XCTAssertEqual(report.earlierCount, 3)
        XCTAssertEqual(report.last.first?.session.title, "Unequal reps")
        let deletion = WorkoutDeletions()
        XCTAssertTrue(try deletion.delete(WorkoutRowID(fast), visible: [fast], in: store.mainContext))
        XCTAssertEqual(try comparison(anchor).best.count, 1)
        XCTAssertTrue(try deletion.undo(try XCTUnwrap(deletion.stack.first?.id), in: store.mainContext))
        XCTAssertEqual(try comparison(anchor).best.count, 2)
        let original = try BackupStore.snapshot(for: store.mainContext)
        let input = try ImportBackup(data: original.json())
        let fresh = ModelContext(store!)
        fresh.autosaveEnabled = false
        let restored = try XCTUnwrap(try fresh.fetch(FetchDescriptor<ErgWorkout>()).first { $0.title == "Group total" })
        fresh.delete(restored)
        try fresh.save()
        XCTAssertEqual(try comparison(anchor).best.count, 1)
        let plan = try BackupStore.preview(input, for: store.mainContext)
        guard case .completed = try BackupStore.confirm(input, plan: plan, for: store.mainContext) else { return XCTFail() }
        XCTAssertEqual(try comparison(anchor).best.count, 2)

        let measured = piece()
        measured.measuredGroupWorkMs = 450700
        try row("Exact", 0, [measured])
        try row("Estimated", 1, [piece(1, 2000, nil, 110)])
        report = try comparison(row("Single 2k", 2, [piece()]))
        XCTAssertEqual(report.best.first?.score?.text, "7:30.7")
        XCTAssertEqual(report.bestEstimate.first?.score?.text, "≈ 7:20")
    }
}
