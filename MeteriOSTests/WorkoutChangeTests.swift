import SwiftData
import XCTest
@testable import MeteriOS

/// Independent readback, including orphan ownership, raw floating-point bits and both identities.
private struct Readback: Equatable {
    struct W: Equatable {
        let id: UUID
        var start, day: UInt64
        var title, notes: [UInt8]
        var total: Int
        var links: [UUID]
    }
    struct P: Equatable {
        let id: UUID
        var order, reps, meters: Int
        var rest: Int?
        var split: UInt64?
        var owners: [UUID]
    }
    var workouts: [UUID: W] = [:]
    var pieces: [UUID: P] = [:]
    var rows: [UUID: Data] = [:]
    var transactions: [Int64]
    var changes: [Int]

    init(_ c: ModelContext) throws {
        // A managed-object ID instance belongs to its coordinator. Its Codable
        // representation identifies the same on-disk row after opening a new container.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let all = try c.fetch(FetchDescriptor<ErgWorkout>())
        for w in all {
            workouts[w.id] = W(id: w.id, start: w.startDate.timeIntervalSinceReferenceDate.bitPattern,
                               day: w.dayKey.timeIntervalSinceReferenceDate.bitPattern, title: Array(w.title.utf8),
                               notes: Array(w.notes.utf8), total: w.totalMeters, links: w.pieces.map(\.id).sorted())
            rows[w.id] = try encoder.encode(w.persistentModelID)
        }
        for p in try c.fetch(FetchDescriptor<ErgPiece>()) {
            let owners = all.filter { $0.pieces.contains { $0.persistentModelID == p.persistentModelID } }
            pieces[p.id] = P(id: p.id, order: p.orderIndex, reps: p.reps, meters: p.metersPerRep,
                             rest: p.restSeconds, split: p.avgSplitSecPer500?.bitPattern, owners: owners.map(\.id).sorted())
            rows[p.id] = try encoder.encode(p.persistentModelID)
        }
        let history = try c.fetchHistory(HistoryDescriptor<DefaultHistoryTransaction>()).sorted { $0.id < $1.id }
        transactions = history.map(\.id)
        changes = history.map { $0.changes.count }
    }
}

@MainActor
final class WorkoutChangeTests: XCTestCase {
    private var path: URL!
    private let a = EditUndoFixture.id(1), b = EditUndoFixture.id(2), c = EditUndoFixture.id(3)
    private let p = EditUndoFixture.id(11), q = EditUndoFixture.id(12), r = EditUndoFixture.id(13)
    private enum Injected: Error { case failed }

    override func setUpWithError() throws {
        continueAfterFailure = false
        let dir = FileManager.default.temporaryDirectory.appending(path: "EditUndo-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        path = dir.appending(path: "default.store")
        let source = URL.documentsDirectory.appending(path: "EditUndoPrior.store")
        if FileManager.default.fileExists(atPath: source.path) {
            try FileManager.default.copyItem(at: source, to: path)
        } else {
            // Standalone XCTest also runs entirely in a new disposable directory.
            try withStore { try EditUndoFixture.seed($0) }
        }
        print("Disposable operation store \(path.path)")
    }

    override func tearDownWithError() throws {
        if testRun?.totalFailureCount == 0 { try FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
    }

    private func withStore<T>(writable: Bool = true, _ body: (ModelContext) throws -> T) throws -> T {
        try autoreleasepool {
            let schema = Schema([ErgWorkout.self, ErgPiece.self])
            let config = ModelConfiguration(schema: schema, url: path, allowsSave: writable)
            let container = try ModelContainer(for: schema, configurations: [config])
            let main = container.mainContext
            main.autosaveEnabled = false
            return try withExtendedLifetime(container) { try body(main) }
        }
    }

    private func read() throws -> Readback { try withStore { try Readback($0) } }
    private func all(_ main: ModelContext) throws -> [ErgWorkout] { try main.fetch(FetchDescriptor<ErgWorkout>()) }
    private func target(_ id: UUID, in main: ModelContext) throws -> WorkoutRowID {
        WorkoutRowID(try XCTUnwrap(all(main).first { $0.id == id }))
    }
    private func edit(_ id: UUID, in main: ModelContext) throws -> WorkoutEditSession {
        try WorkoutEditSession(selecting: target(id, in: main), in: main)
    }
    private func remove(_ id: UUID, using ops: WorkoutDeletions, in main: ModelContext) throws {
        XCTAssertTrue(try ops.delete(target(id, in: main), visible: all(main), in: main))
    }

    func testCancelUnchangedAndInvalidInputLeaveZeroHistory() throws {
        let before = try read()
        try withStore { main in
            let session = try edit(a, in: main)
            var form = WorkoutDraft(session.original.record)
            XCTAssertEqual(form.pieces[0].splitText, "117.12345678901234")
            XCTAssertEqual(form.pieces[0].repsText, "-2")
            XCTAssertEqual(form.pieces.map(\.restText), ["", "0:00", "0:45"])
            for bad in ["bad:45", "2:", "1:60", "-1"] {
                form.pieces[1].restText = bad
                XCTAssertThrowsError(try session.save(form, in: main))
            }
            form.pieces[1].restText = "0:00"
            form.pieces[0].splitText = "nan"
            XCTAssertThrowsError(try session.save(form, in: main))
            form = WorkoutDraft(session.original.record)
            form.totalText = "wrong"
            XCTAssertThrowsError(try session.save(form, in: main))
            form = WorkoutDraft(session.original.record)
            form.pieces.append(PieceDraft(metersText: "200"))
            form.pieces[3].splitText = "1:xx"
            XCTAssertThrowsError(try session.save(form, in: main))
            form = WorkoutDraft(session.original.record)
            form.date = form.date.addingTimeInterval(12)
            XCTAssertTrue(try session.save(form, in: main) { _ in XCTFail("Unchanged save reached the store") })
            XCTAssertFalse(main.hasChanges)
        }
        XCTAssertEqual(try read(), before)
    }

    func testNotesOnlyPreservesEveryOtherRawFieldAndPhysicalLink() throws {
        let before = try read()
        try withStore { main in
            let session = try edit(a, in: main)
            var draft = WorkoutDraft(session.original.record)
            draft.notes = "Café\n新"
            XCTAssertTrue(try session.save(draft, in: main))
        }
        var expected = before.workouts
        expected[a]!.notes = Array("Café\n新".utf8)
        let after = try read()
        XCTAssertEqual(after.workouts, expected)
        XCTAssertEqual(after.pieces, before.pieces)
        XCTAssertEqual(after.rows, before.rows)
        XCTAssertEqual(after.changes, before.changes + [1])
    }

    func testDateChangeOnlyAndClearVersusZero() throws {
        let before = try read()
        let selected = Date(timeIntervalSinceReferenceDate: 740000000.9375)
        try withStore { main in
            let session = try edit(a, in: main)
            var draft = WorkoutDraft(session.original.record)
            draft.date = selected
            XCTAssertTrue(try session.save(draft, in: main))
        }
        var expected = before.workouts
        let day = Calendar.current.startOfDay(for: selected).timeIntervalSinceReferenceDate.bitPattern
        expected[a]!.start = day
        expected[a]!.day = day
        let dated = try read()
        XCTAssertEqual(dated.workouts, expected)
        XCTAssertEqual(dated.pieces, before.pieces)
        try withStore { main in
            let session = try edit(a, in: main)
            var form = WorkoutDraft(session.original.record)
            form.pieces[0].restText = "0"
            form.pieces[0].splitText = ""
            form.pieces[1].restText = " "
            form.pieces[1].splitText = "0"
            XCTAssertTrue(try session.save(form, in: main))
        }
        var pieces = before.pieces
        pieces[p]!.rest = 0
        pieces[p]!.split = nil
        pieces[q]!.rest = nil
        pieces[q]!.split = Double(0).bitPattern
        let cleared = try read()
        XCTAssertEqual(cleared.workouts, expected)
        XCTAssertEqual(cleared.pieces, pieces)
        XCTAssertEqual(cleared.rows, before.rows)
        XCTAssertEqual(cleared.changes, before.changes + [1, 2])
    }

    func testAddRemoveReorderPreserveOtherRowsAndSessionTotal() throws {
        let before = try read()
        let added = PieceDraft(repsText: "2", metersText: "1k", restText: "2:30", splitText: "1:55.1")
        try withStore { main in
            let session = try edit(a, in: main)
            var draft = WorkoutDraft(session.original.record)
            draft.pieces.remove(at: 1)
            draft.pieces.append(added)
            XCTAssertTrue(try session.save(draft, in: main))
        }
        var expected = before.workouts
        expected[a]!.links = [p, r, added.id].sorted()
        let modified = try read()
        XCTAssertEqual(modified.workouts, expected)
        XCTAssertNil(modified.pieces[q])
        var kept = before.pieces
        kept[q] = nil
        XCTAssertEqual(modified.pieces.filter { $0.key != added.id }, kept)
        XCTAssertEqual(modified.rows.filter { $0.key != added.id }, before.rows.filter { $0.key != q })
        XCTAssertEqual(modified.pieces[added.id]?.owners, [a])
        XCTAssertEqual(modified.pieces[added.id]?.meters, 1000)
        XCTAssertEqual(modified.pieces[added.id]?.rest, 150)
        try withStore { main in
            let session = try edit(a, in: main)
            var draft = WorkoutDraft(session.original.record)
            let last = draft.pieces.removeLast()
            draft.pieces.insert(last, at: 0)
            XCTAssertTrue(try session.save(draft, in: main))
        }
        let after = try read()
        XCTAssertEqual(after.workouts, expected)
        XCTAssertEqual(after.rows, modified.rows)
        XCTAssertEqual(after.pieces.filter { $0.key != added.id }, kept)
        let order = after.pieces.values.filter { $0.owners == [a] }.sorted {
            $0.order == $1.order ? $0.id < $1.id : $0.order < $1.order
        }
        XCTAssertEqual(order.map(\.id), [added.id, p, r])
        XCTAssertEqual(after.changes.last, 1)
    }

    func testStaleDraftReplacementAndDuplicateUUIDsAreRefused() throws {
        try withStore { main in
            let old = try edit(a, in: main)
            var stale = WorkoutDraft(old.original.record)
            stale.notes = "Obsolete"
            let other = try edit(a, in: main)
            var earlier = WorkoutDraft(other.original.record)
            earlier.notes = "Other change"
            XCTAssertTrue(try other.save(earlier, in: main))
            XCTAssertThrowsError(try old.save(stale, in: main))
        }
        try withStore { main in
            let original = try edit(a, in: main)
            let ops = WorkoutDeletions()
            try remove(a, using: ops, in: main)
            try ops.undo(try XCTUnwrap(ops.stack.first).id, in: main)
            var form = WorkoutDraft(original.original.record)
            form.title = "Wrong physical row"
            XCTAssertThrowsError(try original.save(form, in: main))
        }
        try withStore { main in
            let session = try edit(a, in: main)
            let orphan = ErgPiece(orderIndex: 0, metersPerRep: 20)
            orphan.id = p
            main.insert(orphan)
            try main.save()
            let count = try main.fetchHistory(HistoryDescriptor<DefaultHistoryTransaction>()).count
            var draft = WorkoutDraft(session.original.record)
            draft.pieces.removeFirst()
            XCTAssertThrowsError(try session.save(draft, in: main))
            XCTAssertThrowsError(try WorkoutDeletions().delete(target(a, in: main), visible: all(main), in: main))
            XCTAssertEqual(try main.fetchHistory(HistoryDescriptor<DefaultHistoryTransaction>()).count, count)
        }
    }

    func testStaleEditCannotRemoveAPieceMovedToAnotherWorkout() throws {
        let before = try read()
        XCTAssertEqual(before.pieces[p]?.owners, [a])
        let transferred = try withStore { main in
            let session = try edit(a, in: main)
            var form = WorkoutDraft(session.original.record)
            form.pieces.removeAll { $0.id == p }

            // Committing both parents' relationship changes together can persist a nil
            // owner. Model the external transfer with one dirty parent per fixture save.
            let detach = ModelContext(main.container)
            detach.autosaveEnabled = false
            let source = try XCTUnwrap(all(detach).first { $0.id == a })
            source.pieces.removeAll { $0.id == p }
            try detach.save()

            let attach = ModelContext(main.container)
            attach.autosaveEnabled = false
            let destination = try XCTUnwrap(all(attach).first { $0.id == b })
            let pieces = try attach.fetch(FetchDescriptor<ErgPiece>()).filter { $0.id == p }
            XCTAssertEqual(pieces.count, 1)
            destination.pieces.append(try XCTUnwrap(pieces.first))
            try attach.save()

            var workouts = before.workouts
            workouts[a]!.links.removeAll { $0 == p }
            workouts[b]!.links.append(p)
            workouts[b]!.links.sort()
            var expectedPieces = before.pieces
            expectedPieces[p]!.owners = [b]
            let moved = try read()
            XCTAssertEqual(moved.workouts, workouts)
            XCTAssertEqual(moved.pieces, expectedPieces)
            XCTAssertEqual(moved.rows, before.rows)
            XCTAssertEqual(Array(moved.transactions.dropLast(2)), before.transactions)
            XCTAssertEqual(moved.changes, before.changes + [2, 2])

            XCTAssertThrowsError(try session.save(form, in: main) { _ in XCTFail("Stale Edit reached save") }) { error in
                guard case WorkoutChangeError.stale = error else { return XCTFail("Unexpected error: \(error)") }
            }
            return moved
        }
        XCTAssertEqual(try read(), transferred)
    }

    func testNewGroupCannotClaimAnUnattachedPieceID() throws {
        let before = try read()
        try withStore { main in
            let session = try edit(a, in: main)
            var form = WorkoutDraft(session.original.record)
            form.pieces.append(PieceDraft(id: EditUndoFixture.id(90), metersText: "2000"))
            XCTAssertThrowsError(try session.save(form, in: main)) { error in
                guard case WorkoutChangeError.conflict = error else { return XCTFail("Unexpected error: \(error)") }
            }
        }
        XCTAssertEqual(try read(), before)
    }

    func testDuplicateWorkoutUUIDBlocksEditDeleteAndUndo() throws {
        let ops = WorkoutDeletions()
        try withStore { main in
            try remove(c, using: ops, in: main)
            let originals = try all(main)
            let existing = try XCTUnwrap(originals.first { $0.id == b })
            let duplicate = ErgWorkout(startDate: .now, title: "Second identity", totalMeters: 7)
            duplicate.id = b
            main.insert(duplicate)
            for _ in 0..<2 {
                let collision = ErgWorkout(startDate: .now, totalMeters: 3)
                collision.id = c
                main.insert(collision)
            }
            try main.save()
            let count = try main.fetchHistory(HistoryDescriptor<DefaultHistoryTransaction>()).count
            XCTAssertThrowsError(try WorkoutEditSession(selecting: WorkoutRowID(existing), in: main))
            XCTAssertThrowsError(try ops.delete(WorkoutRowID(existing), visible: all(main), in: main))
            XCTAssertThrowsError(try ops.undo(try XCTUnwrap(ops.stack.first?.id), in: main))
            XCTAssertEqual(ops.stack.count, 1)
            XCTAssertEqual(try main.fetchHistory(HistoryDescriptor<DefaultHistoryTransaction>()).count, count)
        }
    }

    func testTiedAndExtremeIndicesArePreservedUnlessOrderRequiresChange() throws {
        try withStore { main in
            let source = try XCTUnwrap(all(main).first { $0.id == a })
            for group in source.pieces { group.orderIndex = group.id == r ? Int.max : Int.min }
            try main.save()
            let session = try edit(a, in: main)
            var form = WorkoutDraft(session.original.record)
            form.title = "New label"
            let same = try form.edited(session.original.record)
            XCTAssertEqual(same.pieces.map(\.order), [Int.min, Int.min, Int.max])
            form.pieces.insert(PieceDraft(id: EditUndoFixture.id(98), metersText: "123"), at: 1)
            let proposed = try form.edited(session.original.record)
            XCTAssertEqual(proposed.pieces.map(\.id), form.pieces.map(\.id))
            XCTAssertEqual(proposed.pieces.first?.order, Int.min)
            XCTAssertEqual(proposed.pieces.last?.order, Int.max)
            XCTAssertTrue(try session.save(form, in: main))
        }
        try withStore { main in
            let session = try edit(a, in: main)
            XCTAssertEqual(session.original.record.pieces.map(\.id), [p, EditUndoFixture.id(98), q, r])
            XCTAssertEqual(session.original.record.title, "New label")
        }
    }

    func testSaveFailurePendingMainRetryAndDoubleTap() throws {
        let before = try read()
        try withStore(writable: false) { main in
            let session = try edit(b, in: main)
            var draft = WorkoutDraft(session.original.record)
            draft.totalText = "6100"
            XCTAssertThrowsError(try session.save(draft, in: main)) { XCTAssertFalse($0 is WorkoutChangeError) }
        }
        XCTAssertEqual(try read(), before)
        try withStore { main in
            let session = try edit(b, in: main)
            var draft = WorkoutDraft(session.original.record)
            draft.totalText = "6100"
            let unsaved = ErgWorkout(startDate: .now, totalMeters: 9)
            main.insert(unsaved)
            XCTAssertThrowsError(try session.save(draft, in: main))
            XCTAssertTrue(main.hasChanges)
            main.rollback()
            XCTAssertThrowsError(try session.save(draft, in: main) { _ in throw Injected.failed })
            XCTAssertTrue(try session.save(draft, in: main) { isolated in
                XCTAssertFalse(isolated === main)
                XCTAssertFalse(isolated.autosaveEnabled)
                XCTAssertFalse(try session.save(draft, in: main))
                try isolated.save()
            })
            XCTAssertFalse(try session.save(draft, in: main))
        }
        let after = try read()
        var expected = before.workouts
        expected[b]!.total = 6100
        XCTAssertEqual(after.workouts, expected)
        XCTAssertEqual(after.pieces, before.pieces)
        XCTAssertEqual(after.rows, before.rows)
        XCTAssertEqual(after.changes, before.changes + [1])
    }

    func testLostEditAcknowledgementAndChangedDraftRetry() throws {
        try withStore { main in
            let session = try edit(b, in: main)
            var form = WorkoutDraft(session.original.record)
            form.notes = "First save"
            XCTAssertThrowsError(try session.save(form, in: main) { try $0.save(); throw Injected.failed })
            form.notes = "Second save"
            XCTAssertThrowsError(try session.save(form, in: main) { _ in throw Injected.failed })
            XCTAssertTrue(try session.save(form, in: main))
        }
        let after = try read()
        XCTAssertEqual(after.workouts[b]?.notes, Array("Second save".utf8))
        XCTAssertEqual(after.changes.suffix(2), [1, 1])
    }

    func testAcknowledgedGraphRetryWritesNothingAndExternalEditWins() throws {
        try withStore { main in
            let first = try edit(a, in: main)
            var form = WorkoutDraft(first.original.record)
            form.title = "Edited title"
            XCTAssertThrowsError(try first.save(form, in: main) { try $0.save(); throw Injected.failed })
            XCTAssertTrue(try first.save(form, in: main) { _ in XCTFail("Repeated edit") })
            let second = try edit(b, in: main)
            var mine = WorkoutDraft(second.original.record)
            mine.notes = "Mine"
            XCTAssertThrowsError(try second.save(mine, in: main) { try $0.save(); throw Injected.failed })
            let later = try edit(b, in: main)
            var theirs = WorkoutDraft(later.original.record)
            theirs.notes = "Later change"
            XCTAssertTrue(try later.save(theirs, in: main))
            XCTAssertThrowsError(try second.save(mine, in: main))
        }
        let after = try read()
        XCTAssertEqual(after.workouts[a]?.title, Array("Edited title".utf8))
        XCTAssertEqual(after.workouts[b]?.notes, Array("Later change".utf8))
        XCTAssertEqual(after.changes.suffix(3), [1, 1, 1])
    }

    func testDeleteEditUndoRestoresExactGraphAndNet100() throws {
        let before = try read()
        let ops = WorkoutDeletions()
        try withStore { main in
            let captured = try target(a, in: main)
            XCTAssertFalse(try ops.delete(captured, visible: all(main).filter { $0.id != a }, in: main))
            XCTAssertTrue(try ops.delete(captured, visible: all(main).reversed(), in: main))
            XCTAssertFalse(try ops.delete(captured, visible: all(main), in: main))
        }
        let deleted = try read()
        XCTAssertNil(deleted.workouts[a])
        XCTAssertEqual(deleted.pieces, before.pieces.filter { !$0.value.owners.contains(a) })
        try withStore { main in
            let session = try edit(b, in: main)
            var form = WorkoutDraft(session.original.record)
            form.totalText = "6100"
            XCTAssertTrue(try session.save(form, in: main))
            let token = try XCTUnwrap(ops.stack.first).id
            XCTAssertTrue(try ops.undo(token, in: main))
            XCTAssertFalse(try ops.undo(token, in: main))
        }
        let after = try read()
        var expected = before.workouts
        expected[b]!.total = 6100
        XCTAssertEqual(after.workouts, expected)
        XCTAssertEqual(after.pieces, before.pieces)
        XCTAssertEqual(after.rows.filter { ![a,p,q,r].contains($0.key) }, before.rows.filter { ![a,p,q,r].contains($0.key) })
        XCTAssertEqual(after.changes, before.changes + [4, 1, 4])
        try withStore { main in
            let stats = Aggregation.buildStats(workouts: try all(main), range: .day)
            XCTAssertEqual(stats.headlineValue, Formatters.meters(10500))
        }
    }

    func testUndoStackKeepsDisplayedTokenAndUnrelatedAdd() throws {
        let ops = WorkoutDeletions()
        try withStore { try remove(a, using: ops, in: $0) }
        let displayed = try XCTUnwrap(ops.stack.first?.id)
        try withStore { try remove(c, using: ops, in: $0) }
        XCTAssertEqual(ops.stack.map(\.source.record.id), [c, a])
        try withStore { main in
            let other = ErgWorkout(startDate: .now, title: "Unrelated", totalMeters: 89)
            main.insert(other)
            try main.save()
            XCTAssertTrue(try ops.undo(displayed, in: main))
            XCTAssertFalse(try ops.undo(displayed, in: main))
        }
        XCTAssertEqual(ops.stack.map(\.source.record.id), [c])
        XCTAssertTrue(WorkoutDeletions().stack.isEmpty)
        let saved = try read()
        XCTAssertNotNil(saved.workouts[a])
        XCTAssertNil(saved.workouts[c])
        XCTAssertTrue(saved.workouts.values.contains { $0.total == 89 })
    }

    func testDeleteAndUndoFailureThenReconcileOwnTransaction() throws {
        let before = try read()
        let ops = WorkoutDeletions()
        try withStore { main in
            let key = try target(a, in: main), visible = try all(main)
            XCTAssertThrowsError(try ops.delete(key, visible: visible, in: main) { isolated in
                XCTAssertFalse(try ops.delete(key, visible: visible, in: main))
                try isolated.save()
                throw Injected.failed
            })
        }
        XCTAssertTrue(ops.stack.isEmpty)
        let pending = try XCTUnwrap(ops.pending.first?.id)
        try withStore { main in
            try remove(c, using: ops, in: main)
            XCTAssertTrue(try ops.retryDelete(pending, in: main) { _ in XCTFail("Repeated delete") })
            XCTAssertEqual(ops.stack.map(\.source.record.id), [c, a])
        }
        try withStore(writable: false) { main in XCTAssertThrowsError(try ops.undo(pending, in: main)) }
        XCTAssertEqual(ops.stack.count, 2)
        try withStore { main in
            XCTAssertThrowsError(try ops.undo(pending, in: main) { isolated in
                XCTAssertFalse(try ops.undo(pending, in: main))
                try isolated.save()
                throw Injected.failed
            })
        }
        let committed = try read()
        try withStore { main in
            XCTAssertTrue(try ops.undo(pending, in: main) { _ in XCTFail("Repeated restore") })
        }
        XCTAssertEqual(try read(), committed)
        XCTAssertEqual(committed.pieces, before.pieces)
    }

    func testFailedDeleteCannotClaimAnotherScenesDeletion() throws {
        let before = try read(), first = WorkoutDeletions(), other = WorkoutDeletions()
        try withStore(writable: false) { main in
            XCTAssertThrowsError(try first.delete(target(a, in: main), visible: all(main), in: main))
        }
        XCTAssertEqual(try read(), before)
        try withStore { main in
            try remove(a, using: other, in: main)
            XCTAssertThrowsError(try first.retryDelete(try XCTUnwrap(first.pending.first?.id), in: main))
            XCTAssertTrue(first.stack.isEmpty)
            XCTAssertEqual(other.stack.count, 1)
        }
    }

    func testRetryFailedDeleteAndDismissUncertainDelete() throws {
        let ops = WorkoutDeletions()
        try withStore { main in
            XCTAssertThrowsError(try ops.delete(target(a, in: main), visible: all(main), in: main) { _ in throw Injected.failed })
            let first = try XCTUnwrap(ops.pending.first?.id)
            XCTAssertTrue(try ops.retryDelete(first, in: main))
            XCTAssertFalse(try ops.retryDelete(first, in: main))
            XCTAssertThrowsError(try ops.delete(target(c, in: main), visible: all(main), in: main) {
                try $0.save()
                throw Injected.failed
            })
            try ops.dismissFailedDelete(try XCTUnwrap(ops.pending.first?.id), in: main)
            XCTAssertEqual(ops.stack.map(\.source.record.id), [c, a])
        }
        XCTAssertEqual(try read().changes.suffix(2), [4, 1])
    }

    func testLostUndoAcknowledgementCannotResurrectALaterDeletion() throws {
        let first = WorkoutDeletions(), later = WorkoutDeletions()
        try withStore { main in
            try remove(a, using: first, in: main)
            let token = try XCTUnwrap(first.stack.first?.id)
            XCTAssertThrowsError(try first.undo(token, in: main) { try $0.save(); throw Injected.failed })
            // Resolve the later row from a fresh, live scene context on the same container.
            let otherScene = ModelContext(main.container)
            try remove(a, using: later, in: otherScene)
            XCTAssertThrowsError(try first.undo(token, in: main))
            XCTAssertEqual(first.stack.count, 1)
            XCTAssertEqual(later.stack.count, 1)
        }
        XCTAssertNil(try read().workouts[a])
    }

    func testPartialOrConflictingUndoNeverOverwritesAndExactUndoIsReadOnly() throws {
        let ops = WorkoutDeletions()
        try withStore { try remove(a, using: ops, in: $0) }
        let token = try XCTUnwrap(ops.stack.first)
        try withStore { main in
            let orphan = ErgPiece(orderIndex: -88, metersPerRep: 7)
            orphan.id = p
            main.insert(orphan)
            try main.save()
            XCTAssertThrowsError(try ops.undo(token.id, in: main))
            XCTAssertEqual(orphan.orderIndex, -88)
            main.delete(orphan)
            try main.save()
            let incomplete = ErgWorkout(startDate: token.source.record.startDate, title: "Collision", totalMeters: 5)
            incomplete.id = a
            main.insert(incomplete)
            try main.save()
            XCTAssertThrowsError(try ops.undo(token.id, in: main))
            XCTAssertEqual(incomplete.title, "Collision")
            main.delete(incomplete)
            try main.save()
            main.insert(token.source.record.makeWorkout())
            try main.save()
        }
        let exact = try read()
        try withStore { main in XCTAssertTrue(try ops.undo(token.id, in: main) { _ in XCTFail("Already restored") }) }
        XCTAssertEqual(try read(), exact)
        XCTAssertTrue(ops.stack.isEmpty)
    }
}
