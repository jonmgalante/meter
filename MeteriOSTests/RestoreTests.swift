import Foundation
import SwiftData
import XCTest
@testable import MeteriOS

final class RestoreTests: XCTestCase {
    @MainActor private func fixtureBackup() throws -> ImportBackup {
        try withStore(disposableStore(prior: true)) { writer in
            let files = try BackupFiles(BackupStore.snapshot(for: writer))
            return try withExtendedLifetime(files) { try ImportBackup.read(files.jsonURL) }
        }
    }

    @MainActor private func confirm(_ backup: ImportBackup, _ plan: RestorePlan, _ writer: ModelContext,
                                    file: StaticString = #filePath, line: UInt = #line) throws {
        guard case .completed = try BackupStore.confirm(backup, plan: plan, for: writer) else {
            return XCTFail("Unexpected plan change", file: file, line: line)
        }
    }

    @MainActor private func assertInserts(_ transaction: DefaultHistoryTransaction?, ids: Set<PersistentIdentifier>,
                                          file: StaticString = #filePath, line: UInt = #line) throws {
        let changes = try XCTUnwrap(transaction, file: file, line: line).changes
        XCTAssertEqual(changes.count, ids.count, file: file, line: line)
        for change in changes {
            guard case .insert = change else { return XCTFail("Unexpected change \(change)", file: file, line: line) }
        }
        XCTAssertEqual(Set(changes.map(\.changedPersistentIdentifier)), ids, file: file, line: line)
    }

    @MainActor func testPreviewCancelCleanRestoreReopenAndRepeat() throws {
        let backup = try fixtureBackup(), url = try disposableStore()
        let preview = try withStore(url) { writer in
            try BackupStore.preview(backup, for: writer)
        } // Cancel the first preview, dropping all presentation state.
        XCTAssertEqual(preview.counts(.new), .init(workouts: 3, pieces: 3))
        try withStore(url) { writer in
            XCTAssertTrue(try history(writer).isEmpty)
            XCTAssertEqual(try writer.fetchCount(FetchDescriptor<ErgPiece>()), 0)
            XCTAssertEqual(try writer.fetchCount(FetchDescriptor<ErgWorkout>()), 0)
            let second = try BackupStore.preview(backup, for: writer)
            try confirm(backup, second, writer)
            XCTAssertFalse(writer.hasChanges)
        }
        try withStore(url) { writer in
            try assertReviewedGraph(writer)
            let ids = try writer.fetchIdentifiers(FetchDescriptor<ErgWorkout>()) + writer.fetchIdentifiers(FetchDescriptor<ErgPiece>())
            let transactions = try history(writer)
            XCTAssertEqual(transactions.count, 1)
            try assertInserts(transactions.first, ids: Set(ids))
            let duplicate = try BackupStore.preview(backup, for: writer)
            XCTAssertEqual(duplicate.counts(.identical), .init(workouts: 3, pieces: 3))
            XCTAssertEqual(duplicate.counts(.new), .init())
            try confirm(backup, duplicate, writer)
            XCTAssertEqual(try history(writer).map(\.token), transactions.map(\.token))
        }
    }

    @MainActor func testPartialOverlapKeepsOwnerAndSkipsWholeGroup() throws {
        let backup = try fixtureBackup(), url = try disposableStore()
        try withStore(url) { writer in
            let otherPiece = ErgPiece(orderIndex: 7, reps: 4, metersPerRep: 1000, restSeconds: 150,
                                      avgSplitSecPer500: 119.12345678901234)
            otherPiece.id = fixtureID(11)
            let owner = ErgWorkout(startDate: .now, title: "Existing owner", totalMeters: 4350, pieces: [otherPiece])
            owner.id = fixtureID(99)
            let orphan = ErgPiece(orderIndex: 9, metersPerRep: -17)
            orphan.id = fixtureID(13)
            orphan.reps = -4
            writer.insert(owner)
            writer.insert(orphan)
            let old = ErgWorkout(startDate: .init(timeIntervalSinceReferenceDate: 757598400.875),
                                 title: "Older row", totalMeters: 17, notes: "snow ❄")
            old.id = fixtureID(3)
            old.dayKey = .init(timeIntervalSinceReferenceDate: 757555200)
            writer.insert(old)
            try writer.save()
            let plan = try BackupStore.preview(backup, for: writer)
            XCTAssertEqual(plan.counts(.new), .init(workouts: 1, pieces: 0))
            XCTAssertEqual(plan.counts(.identical), .init(workouts: 1, pieces: 0))
            XCTAssertEqual(plan.counts(.conflict), .init(workouts: 1, pieces: 3))
            try confirm(backup, plan, writer)
        }
        try withStore(url) { writer in
            let workouts = try writer.fetch(FetchDescriptor<ErgWorkout>())
            XCTAssertEqual(workouts.map(\.id).sorted(), [2, 3, 99].map(fixtureID))
            XCTAssertEqual(workouts.first { $0.id == fixtureID(99) }?.pieces.map(\.id), [fixtureID(11)])
            let pieces = try writer.fetch(FetchDescriptor<ErgPiece>())
            XCTAssertEqual(pieces.map(\.id).sorted(), [11, 13].map(fixtureID))
            XCTAssertEqual(pieces.first { $0.id == fixtureID(13) }?.reps, -4)
            let imported = try XCTUnwrap(workouts.first { $0.id == fixtureID(2) })
            let transactions = try history(writer)
            XCTAssertEqual(transactions.count, 2)
            try assertInserts(transactions.last, ids: [imported.persistentModelID])
        }
    }

    @MainActor func testPendingWriterAndStalePreviewWithUnchangedCounts() throws {
        let backup = try fixtureBackup(), url = try disposableStore()
        try withStore(url) { writer in
            let evening = ErgWorkout(startDate: .init(timeIntervalSinceReferenceDate: 817314500.625), totalMeters: 2300)
            evening.id = fixtureID(2)
            evening.dayKey = .init(timeIntervalSinceReferenceDate: 817257601.125)
            writer.insert(evening)
            try writer.save()
            let initial = try BackupStore.preview(backup, for: writer)
            evening.notes = "Edit in progress"
            XCTAssertThrowsError(try BackupStore.confirm(backup, plan: initial, for: writer)) { XCTAssertTrue($0 is BackupError) }
            let otherContext = ModelContext(writer.container)
            XCTAssertThrowsError(try BackupStore.snapshot(for: otherContext)) { XCTAssertTrue($0 is BackupError) }
            XCTAssertThrowsError(try BackupStore.confirm(backup, plan: initial, for: otherContext)) { XCTAssertTrue($0 is BackupError) }
            XCTAssertEqual(evening.notes, "Edit in progress")
            XCTAssertTrue(writer.hasChanges)
            XCTAssertEqual(try history(writer).count, 1)
            writer.rollback()

            writer.delete(evening)
            let old = ErgWorkout(startDate: .init(timeIntervalSinceReferenceDate: 757598400.875),
                                 title: "Older row", totalMeters: 17, notes: "snow ❄")
            old.id = fixtureID(3)
            old.dayKey = .init(timeIntervalSinceReferenceDate: 757555200)
            writer.insert(old)
            try writer.save()
            let before = try history(writer).map(\.token)
            guard case .reviewAgain(let updated) = try BackupStore.confirm(backup, plan: initial, for: writer) else {
                return XCTFail("A different set of inserts needs fresh confirmation")
            }
            XCTAssertEqual(updated.counts(.new), initial.counts(.new))
            XCTAssertNotEqual(updated, initial)
            XCTAssertEqual(try history(writer).map(\.token), before)
            try confirm(backup, updated, writer)
        }
        try withStore(url) { try assertReviewedGraph($0) }
    }

    @MainActor func testOnlyMissingUnattachedPieceIsInserted() throws {
        let backup = try fixtureBackup(), url = try disposableStore(prior: true)
        try withStore(url) { writer in
            let pieces = try writer.fetch(FetchDescriptor<ErgPiece>())
            writer.delete(try XCTUnwrap(pieces.first { $0.id == fixtureID(13) }))
            try writer.save()
            let plan = try BackupStore.preview(backup, for: writer)
            XCTAssertEqual(plan.counts(.identical), .init(workouts: 3, pieces: 2))
            XCTAssertEqual(plan.counts(.new), .init(workouts: 0, pieces: 1))
            try confirm(backup, plan, writer)
        }
        try withStore(url) { writer in
            try assertReviewedGraph(writer)
            let orphan = try XCTUnwrap(writer.fetch(FetchDescriptor<ErgPiece>()).first { $0.id == fixtureID(13) })
            try assertInserts(history(writer).last, ids: [orphan.persistentModelID])
        }
    }

    @MainActor func testSaveFailureDiscardsBatchAndAllowsRetry() throws {
        let backup = try fixtureBackup(), url = try disposableStore()
        let plan = try withStore(url) { writer in
            writer.insert(ErgWorkout(startDate: .now, title: "Keep me", totalMeters: 41))
            try writer.save()
            return try BackupStore.preview(backup, for: writer)
        }
        try withStore(url, allowsSave: false) { writer in
            XCTAssertEqual(try BackupStore.preview(backup, for: writer), plan)
            XCTAssertThrowsError(try BackupStore.confirm(backup, plan: plan, for: writer))
            XCTAssertFalse(writer.hasChanges)
        }
        try withStore(url) { reopened in
            XCTAssertEqual(try reopened.fetch(FetchDescriptor<ErgWorkout>()).map(\.title), ["Keep me"])
            XCTAssertEqual(try reopened.fetchCount(FetchDescriptor<ErgPiece>()), 0)
            XCTAssertEqual(try history(reopened).count, 1)
        }
        try withStore(url) { writer in
            try confirm(backup, plan, writer)
            XCTAssertEqual(try history(writer).count, 2)
        }
    }
}
