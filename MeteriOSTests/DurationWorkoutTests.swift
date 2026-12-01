import SwiftData
import XCTest
@testable import MeteriOS

@MainActor
final class DurationWorkoutTests: XCTestCase {
    private var directory: URL!
    private var url: URL { directory.appending(path: "work.store") }
    private enum Injected: Error { case fail }

    override func setUpWithError() throws {
        continueAfterFailure = false
        directory = FileManager.default.temporaryDirectory.appending(path: "Synthetic-Duration-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        print("Retain on failure: \(directory.path)")
    }

    override func tearDownWithError() throws {
        if testRun?.totalFailureCount == 0 { try FileManager.default.removeItem(at: directory) }
    }

    private func open(_ path: URL? = nil) throws -> ModelContainer {
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let config = ModelConfiguration(schema: schema, url: path ?? url)
        let store = try ModelContainer(for: schema, configurations: [config])
        store.mainContext.autosaveEnabled = false
        return store
    }

    private func timed(_ time: String, reps: Int, meters: String? = nil, byRep: Bool = false) -> PieceDraft {
        var p = PieceDraft(repsText: String(reps))
        p.targetKind = .duration
        p.durationText = time
        if let meters {
            p.distanceEntry = byRep ? .byRep : .total
            if byRep { p.repMetersText = meters } else { p.achievedText = meters }
        }
        return p
    }

    private func history(_ store: ModelContainer) throws -> [Int64] {
        try ModelContext(store).fetchHistory(HistoryDescriptor<DefaultHistoryTransaction>()).map(\.id).sorted()
    }

    private func workout(_ store: ModelContainer) throws -> ErgWorkout {
        let rows = try store.mainContext.fetch(FetchDescriptor<ErgWorkout>())
        XCTAssertEqual(rows.count, 1)
        return try XCTUnwrap(rows.first)
    }

    func testClockUsesIntegerMillisecondsAndRejectsAmbiguousOrOverflowingInput() {
        for (input, result) in [("7:30.7", 450700), ("7:30.007", 450007), ("30:00", 1800000),
                                ("1:02:03.040", 3723040), ("0", 0), ("112.600", 112600)] {
            XCTAssertEqual(WorkoutClock.parse(input), Int64(result))
            XCTAssertEqual(WorkoutClock.parse(WorkoutClock.string(Int64(result))), Int64(result))
        }
        XCTAssertEqual(WorkoutClock.parse(WorkoutClock.string(.max)), .max)
        for text in ["1:60", "2:", ":12", "1.0000", "-0.1", "nan", "∞", "1e2", "9223372036854776", "1:00:60", ""] {
            XCTAssertNil(WorkoutClock.parse(text), text)
        }
    }

    func testExact2kCleanArchiveRestoreAndSplitOnlyHighlight() throws {
        let store = try open()
        var draft = WorkoutDraft()
        draft.pieces[0].splitText = "1:52.6"
        draft.pieces[0].measuredText = "7:30.7"
        draft.totalText = "2400"
        draft.elapsedText = "12:03.001"
        XCTAssertTrue(try NewWorkoutWriter().save(draft, in: store))
        let reopened = try open()
        let source = try workout(reopened)
        let piece = try XCTUnwrap(source.pieces.first)
        XCTAssertEqual(piece.avgSplitSecPer500?.bitPattern, Double(112.6).bitPattern)
        XCTAssertEqual(piece.measuredGroupWorkMs, 450700)
        XCTAssertEqual(source.sessionElapsedMs, 723001)
        let backup = try BackupStore.snapshot(for: reopened.mainContext)
        let incoming = try ImportBackup(data: backup.json())
        XCTAssertEqual(incoming.archive.version, 2)
        let csv = String(decoding: backup.csv(), as: UTF8.self)
        for text in ["450700", "7:30.7", "723001", "12:03.001", "112.6"] { XCTAssertTrue(csv.contains(text)) }
        let destination = directory.appending(path: "clean.store")
        let clean = try open(destination)
        let plan = try BackupStore.preview(incoming, for: clean.mainContext)
        guard case .completed = try BackupStore.confirm(incoming, plan: plan, for: clean.mainContext) else { return XCTFail() }
        let after = try open(destination)
        let restored = try workout(after)
        XCTAssertEqual(StoredWorkout(restored).record, StoredWorkout(source).record)
        XCTAssertEqual(try BackupStore.preview(incoming, for: after.mainContext).counts(.identical).workouts, 1)
        func best(_ workouts: [ErgWorkout]) -> Highlight? {
            HighlightEngine.computeHighlights(workouts: workouts).first { $0.kind == .best2kEver }
        }
        XCTAssertEqual(best([restored])?.body, "Measured 7:30.7 for 2k")
        let old = ErgPiece(orderIndex: 0, reps: 1, metersPerRep: 2000, avgSplitSecPer500: 112.6)
        let historical = ErgWorkout(startDate: .now, totalMeters: 2000, pieces: [old])
        XCTAssertEqual(best([historical])?.body, "≈ 7:30.4 for 2k")
        old.reps = 4
        old.measuredGroupWorkMs = 1_800_000
        XCTAssertEqual(best([historical])?.body, "≈ 7:30.4 for 2k")
        old.targetDurationMsPerRep = 300000
        XCTAssertEqual(best([historical])?.primaryValue, "—")
    }

    func testMixedPlansUnknownDistanceAndIndependentSessionTotal() throws {
        var draft = WorkoutDraft()
        let six = PieceDraft(repsText: "1", metersText: "6k")
        let thousands = PieceDraft(repsText: "4", metersText: "1k", restText: "2:30")
        let short = PieceDraft(repsText: "10", metersText: "250", restText: "0:45")
        draft.pieces = [six, timed("30:00", reps: 1), thousands, short]
        XCTAssertEqual(draft.knownWorkMeters, 12500)
        XCTAssertNil(draft.workMeters)
        XCTAssertNil(draft.values)
        draft.totalText = "12499"
        XCTAssertNil(draft.values)
        draft.totalText = "12500"
        XCTAssertEqual(draft.values?.total, 12500)
        draft.totalText = "19000"
        let store = try open()
        XCTAssertTrue(try NewWorkoutWriter().save(draft, in: store))
        let reopened = try open()
        let row = try workout(reopened)
        let ordered = StoredWorkout(row).record.pieces
        XCTAssertEqual(ordered.map(\.meters), [6000, 0, 1000, 250])
        XCTAssertEqual(ordered.map(\.rest), [nil, nil, 150, 45])
        XCTAssertEqual(ordered[1].outcome.targetDurationMsPerRep, 1_800_000)
        XCTAssertNil(ordered[1].outcome.measuredGroupWorkMs)
        XCTAssertNil(row.piecesMeters)
        XCTAssertNil(row.extraMeters)
        XCTAssertEqual(Aggregation.buildStats(workouts: [row], range: .day, anchorDate: row.startDate).headlineValue, Formatters.meters(19000))
        var criteria = HistoryCriteria()
        criteria.meters = 0
        XCTAssertFalse(criteria.predicate()(row))
        criteria.meters = nil
        criteria.search = "1x30:00"
        XCTAssertTrue(criteria.predicate()(row))
        criteria.duration = 300000
        XCTAssertFalse(criteria.predicate()(row))
    }

    func testUnknownTimedDistanceAndMeasuredZeroHaveDifferentWorkTotals() {
        var draft = WorkoutDraft()
        draft.pieces = [timed("5:00", reps: 2)]
        XCTAssertNil(draft.values)
        XCTAssertEqual(draft.knownWorkMeters, 0)
        XCTAssertNil(draft.workMeters)
        draft.totalText = "1800"
        XCTAssertEqual(draft.values?.total, 1800)
        XCTAssertNil(draft.values?.groups.first?.outcome.achievedGroupMeters)

        draft.pieces[0].distanceEntry = .total
        draft.pieces[0].achievedText = "0"
        XCTAssertEqual(draft.workMeters, 0)
        XCTAssertEqual(draft.values?.groups.first?.outcome.achievedGroupMeters, 0)
    }

    func testRepeatRequiresAnExplicitTotalUntilEveryTimedGroupHasADistance() {
        let intervals = ErgPiece(orderIndex: 0, reps: 4, metersPerRep: 1000)
        let timedGroup = ErgPiece(orderIndex: 1, reps: 2, metersPerRep: 0)
        timedGroup.targetDurationMsPerRep = 300000
        timedGroup.achievedGroupMeters = 1900
        let source = ErgWorkout(startDate: .now, totalMeters: 6400, pieces: [intervals, timedGroup])
        var draft = WorkoutDraft(repeating: StoredWorkout(source).record)
        XCTAssertEqual(draft.knownWorkMeters, 4000)
        XCTAssertNil(draft.workMeters)
        XCTAssertEqual(draft.totalText, "")
        XCTAssertNil(draft.values)

        draft.pieces[1].distanceEntry = .byRep
        draft.pieces[1].repMetersText = "950, 1025"
        XCTAssertEqual(draft.totalText, "5975")
        draft.pieces[1].distanceEntry = .unknown
        XCTAssertEqual(draft.totalText, "")
        draft.totalText = "3999"
        XCTAssertNil(draft.values)
        draft.totalText = "4100"
        XCTAssertEqual(draft.values?.total, 4100)
        draft.pieces[1].distanceEntry = .total
        draft.pieces[1].achievedText = "100"
        XCTAssertEqual(draft.workMeters, 4100)
        XCTAssertEqual(draft.values?.total, 4100)
        draft.pieces[1].achievedText = "101"
        XCTAssertEqual(draft.totalText, "4100")
        XCTAssertNil(draft.values)
    }

    func testTimedTotalAndUnequalRepsRepeatEditUndoPreserveRawOutcomes() throws {
        for byRep in [false, true] {
            let path = directory.appending(path: "\(byRep).store")
            let store = try open(path)
            var draft = WorkoutDraft()
            let raw = byRep ? "1199, 1200, 1201, 1203" : "4803"
            var piece = timed("5:00", reps: 4, meters: raw, byRep: byRep)
            piece.measuredText = "20:00.001"
            piece.splitText = "124.123456789123"
            draft.pieces = [piece]
            draft.totalText = "4903"
            draft.elapsedText = "24:30"
            XCTAssertTrue(try NewWorkoutWriter().save(draft, in: store))
            let reopened = try open(path)
            let row = try workout(reopened)
            let p = try XCTUnwrap(row.pieces.first)
            XCTAssertEqual(p.totalMeters, 4803)
            XCTAssertEqual(row.extraMeters, 100)
            XCTAssertEqual(p.achievedGroupMeters, byRep ? nil : 4803)
            XCTAssertEqual(p.outcome.repMeters, byRep ? [1199,1200,1201,1203] : nil)
            if byRep {
                // This is valid JSON with different bytes than JSONEncoder's output.
                p.achievedMetersByRepData = Data("[1199, 1200,1201, 1203]".utf8)
                try reopened.mainContext.save()
            }
            let original = StoredWorkout(row).record
            let repeatDraft = WorkoutDraft(repeating: original)
            XCTAssertEqual(repeatDraft.totalText, "")
            XCTAssertNil(repeatDraft.values)
            XCTAssertEqual(repeatDraft.pieces[0].durationText, "5:00")
            XCTAssertEqual(repeatDraft.pieces[0].distanceEntry, .unknown)
            XCTAssertEqual(repeatDraft.pieces[0].measuredText, "")
            XCTAssertEqual(repeatDraft.pieces[0].splitText, "")
            XCTAssertEqual(repeatDraft.elapsedText, "")
            let ops = WorkoutDeletions()
            let edit = try WorkoutEditSession(selecting: WorkoutRowID(row), in: reopened.mainContext)
            var form = WorkoutDraft(edit.original.record)
            form.notes = "Edited notes"
            XCTAssertTrue(try edit.save(form, in: reopened.mainContext))
            let modifiedStore = try open(path)
            let modified = try workout(modifiedStore)
            var expected = original
            expected.notes = "Edited notes"
            XCTAssertEqual(StoredWorkout(modified).record, expected)
            XCTAssertTrue(HistoryCriteria.like(row).predicate()(modified))
            XCTAssertTrue(try ops.delete(WorkoutRowID(modified), visible: [modified], in: modifiedStore.mainContext))
            XCTAssertTrue(try ops.undo(try XCTUnwrap(ops.stack.first?.id), in: modifiedStore.mainContext))
            let restoredStore = try open(path)
            try withExtendedLifetime(restoredStore) {
                XCTAssertEqual(try StoredWorkout(workout(restoredStore)).record, expected)
            }
        }
    }

    func testExplicitConversionsInvalidVersusClearedAndFailedSaveRetry() throws {
        let store = try open()
        var draft = WorkoutDraft()
        draft.pieces = [timed("5:00", reps: 4, meters: "1,2,3", byRep: true)]
        draft.totalText = "300"
        XCTAssertNil(draft.values)
        for invalid in ["1,2,3,true", "1,2.0,3,4", "-1,2,3,4", "1,2,3,4,"] {
            draft.pieces[0].repMetersText = invalid
            XCTAssertNil(draft.values)
        }
        draft.pieces[0].repMetersText = "0,1,2,3"
        let writer = NewWorkoutWriter()
        XCTAssertThrowsError(try writer.save(draft, in: store) { _ in throw Injected.fail })
        XCTAssertTrue(try history(store).isEmpty)
        XCTAssertTrue(try writer.save(draft, in: store))
        let reopened = try open()
        let row = try workout(reopened)
        let edit = try WorkoutEditSession(selecting: WorkoutRowID(row), in: reopened.mainContext)
        var form = WorkoutDraft(edit.original.record)
        let unchanged = try history(reopened)
        form.elapsedText = "2:xx"
        XCTAssertThrowsError(try edit.save(form, in: reopened.mainContext))
        XCTAssertEqual(try history(reopened), unchanged)
        form.elapsedText = "0:00"
        form.pieces[0].targetKind = .distance
        form.pieces[0].metersText = "6000"
        XCTAssertThrowsError(try edit.save(form, in: reopened.mainContext) { _ in throw Injected.fail })
        XCTAssertEqual(try history(reopened), unchanged)
        XCTAssertTrue(try edit.save(form, in: reopened.mainContext))
        let next = try open()
        let converted = try workout(next)
        XCTAssertEqual(converted.sessionElapsedMs, 0)
        XCTAssertNil(converted.pieces.first?.achievedMetersByRepData)
        XCTAssertEqual(converted.pieces.first?.metersPerRep, 6000)
        let last = try WorkoutEditSession(selecting: WorkoutRowID(converted), in: next.mainContext)
        var timedAgain = WorkoutDraft(last.original.record)
        timedAgain.elapsedText = ""
        timedAgain.pieces[0].targetKind = .duration
        timedAgain.pieces[0].durationText = "30:00"
        XCTAssertTrue(try last.save(timedAgain, in: next.mainContext))
        let finalStore = try open()
        defer { withExtendedLifetime(finalStore) {} }
        let final = try workout(finalStore)
        XCTAssertNil(final.sessionElapsedMs)
        XCTAssertEqual(final.pieces.first?.metersPerRep, 0)
        XCTAssertNil(final.pieces.first?.measuredGroupWorkMs)

        let uncertainStore = try open(directory.appending(path: "uncertain.store"))
        let uncertain = NewWorkoutWriter()
        draft.pieces[0].measuredText = "20:00.001"
        XCTAssertThrowsError(try uncertain.save(draft, in: uncertainStore) { ctx in
            try ctx.save()
            throw Injected.fail
        })
        let committed = try history(uncertainStore)
        XCTAssertEqual(committed.count, 1)
        draft.pieces[0].measuredText = "20:00.002"
        XCTAssertThrowsError(try uncertain.save(draft, in: uncertainStore))
        draft.pieces[0].measuredText = "20:00.001"
        XCTAssertTrue(try uncertain.save(draft, in: uncertainStore))
        XCTAssertEqual(try history(uncertainStore), committed)
    }

    func testArchiveValidatesEveryGroupBeforeWritingAndReadsV1() throws {
        let old = """
            {"format":"com.jongalante.meter.workouts","version":1,"workouts":[{
             "id":"51000000-0000-0000-0000-000000000001","startDate":"4090018000000000","dayKey":"4070010000000000",
             "title":"Old session","totalMeters":300,"notes":"Old notes","pieces":[0]}],"pieces":[{
             "id":"51000000-0000-0000-0000-000000000011","orderIndex":-4,"reps":-2,
             "metersPerRep":250,"restSeconds":0,"avgSplitSecPer500":null}]}
            """
        let store = try open()
        let v1 = try ImportBackup(data: Data(old.utf8))
        let plan = try BackupStore.preview(v1, for: store.mainContext)
        guard case .completed = try BackupStore.confirm(v1, plan: plan, for: store.mainContext) else { return XCTFail() }
        let current = try BackupStore.snapshot(for: store.mainContext)
        XCTAssertEqual(current.version, 2)
        XCTAssertEqual(current.workouts.first?.sessionElapsedMs.value, nil)
        XCTAssertEqual(current.workouts.first?.dayKey.bits, 0x4070010000000000)
        XCTAssertEqual(current.workouts.first?.startDate.bits, 0x4090018000000000)
        XCTAssertEqual(current.workouts.first?.pieces, [0])
        XCTAssertEqual(try ImportBackup(data: v1.archive.json()).archive.version, 2)
        XCTAssertEqual(current.pieces[0].outcome, GroupOutcome())
        XCTAssertEqual(current.pieces[0].reps, -2)
        let first = try history(store)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: current.json()) as? [String:Any])
        for change in ["missing", "type", "version", "both", "count", "link", "nullElement", "negative", "invalidData"] {
            var archive = json
            var p = try XCTUnwrap((json["pieces"] as? [[String:Any]])?.first)
            p["reps"] = 4
            p["targetDurationMsPerRep"] = 300000
            switch change {
            case "missing": p.removeValue(forKey: "measuredGroupWorkMs")
            case "type": p["measuredGroupWorkMs"] = "450700"
            case "version": archive["version"] = 3
            case "negative": p["measuredGroupWorkMs"] = -1
            case "count": p["achievedMetersByRepData"] = Data("[1,2]".utf8).base64EncodedString()
            case "nullElement": p["achievedMetersByRepData"] = Data("[1,2,null,4]".utf8).base64EncodedString()
            case "invalidData": p["achievedMetersByRepData"] = "!"
            case "both":
                p["achievedGroupMeters"] = 4803
                p["achievedMetersByRepData"] = Data("[1,2,3,4]".utf8).base64EncodedString()
            default:
                archive["workouts"] = [["id":UUID().uuidString,"title":"","notes":"","startDate":"0000000000000000",
                                        "dayKey":"0000000000000000","totalMeters":4,"sessionElapsedMs":NSNull(),"pieces":[7]]]
            }
            archive["pieces"] = [p]
            XCTAssertThrowsError(try ImportBackup(data: JSONSerialization.data(withJSONObject: archive)), change)
        }
        XCTAssertEqual(try history(store), first)
    }
}
