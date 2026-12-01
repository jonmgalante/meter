import Foundation
import SwiftData
import XCTest
@testable import MeteriOS

final class ExportTests: XCTestCase {
    @MainActor func testReviewedStoreSurvivesLaunchFilteredReadShareAndReopen() throws {
        let url = try disposableStore(prior: true)
        let before = try withStore(url) { context in
            try assertReviewedGraph(context)
            let transactions = try history(context)
            XCTAssertEqual(transactions.filter { !$0.changes.isEmpty }.count, 1)
            XCTAssertEqual(transactions.flatMap(\.changes).count, 6)
            return transactions.map(\.token)
        }
        try withStore(url) { writer in
            let filtered = try writer.fetch(FetchDescriptor<ErgWorkout>(predicate: #Predicate { $0.totalMeters < 100 }))
            XCTAssertEqual(filtered.count, 1)
            let snapshot = try BackupStore.snapshot(for: writer)
            XCTAssertEqual(snapshot.workouts.count, 3)
            XCTAssertEqual(snapshot.pieces.count, 3)
            let morning = try XCTUnwrap(snapshot.workouts.first { $0.id == fixtureID(1) })
            XCTAssertEqual(morning.pieces.map { snapshot.pieces[$0].id }.sorted(), [11, 12].map(fixtureID))
            XCTAssertEqual(morning.startDate.bits, Double(817300800.1234567).bitPattern)
            XCTAssertEqual(morning.dayKey.bits, Double(817257601.125).bitPattern)

            var files: BackupFiles? = try BackupFiles(snapshot, now: Date(timeIntervalSinceReferenceDate: 817300800))
            let csvURL = try XCTUnwrap(files?.csvURL), jsonURL = try XCTUnwrap(files?.jsonURL)
            XCTAssertEqual(csvURL.lastPathComponent, "Meter-Workouts-2026-11-25.csv")
            XCTAssertEqual(jsonURL.lastPathComponent, "Meter-Backup-2026-11-25.json")
            let csv = try String(contentsOf: csvURL, encoding: .utf8)
            XCTAssertTrue(csv.contains("\"2026-11-25T12:00:00.123Z\""))
            // Full quoted logical records, including CRLF inside the notes field.
            let blank = ",\"\""
            let early = "\"Café, \"\"火\"\"\",\"4800\",\"line 1,\r\n\"\"line 2\"\" 🚣\"" + String(repeating: blank, count: 2)
            let firstGroup = ",\"-2\",\"0\",\"350\",\"0\",\"0.0\"" + String(repeating: blank, count: 6)
            let secondGroup = ",\"7\",\"4\",\"1000\",\"150\",\"119.12345678901234\"" + String(repeating: blank, count: 6)
            XCTAssertTrue(csv.contains(early + firstGroup + secondGroup + "\r\n"))
            XCTAssertTrue(csv.contains("\"\(fixtureID(2))\",\"\",\"2300\",\"\"" + String(repeating: blank, count: 24) + "\r\n"))
            XCTAssertTrue(csv.contains("\"Older row\",\"17\",\"snow ❄\""))
            let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: jsonURL)) as? [String: Any])
            XCTAssertEqual(raw["version"] as? Int, 2)
            let pieces = try XCTUnwrap(raw["pieces"] as? [[String: Any]])
            let orphan = try XCTUnwrap(pieces.first { $0["id"] as? String == fixtureID(13).uuidString })
            XCTAssertTrue(orphan["restSeconds"] is NSNull)
            XCTAssertTrue(orphan["avgSplitSecPer500"] is NSNull)
            XCTAssertFalse(writer.hasChanges)
            files = nil
            XCTAssertFalse(FileManager.default.fileExists(atPath: csvURL.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL.path))
        }
        try withStore(url) { reopened in
            try assertReviewedGraph(reopened)
            XCTAssertEqual(try history(reopened).map(\.token), before)
        }
    }

    @MainActor func testTotalOnlyLogAndUnknownGroupMetricsKeepBlankColumns() throws {
        try withStore(disposableStore()) { writer in
            let workout = ErgWorkout(startDate: .now, totalMeters: 825)
            writer.insert(workout)
            try writer.save()
            let totalOnly = String(decoding: try BackupStore.snapshot(for: writer).csv(), as: UTF8.self)
            XCTAssertTrue(totalOnly.contains("Group 1 recorded average split (s/500 m)"))
            XCTAssertTrue(totalOnly.hasSuffix("\"825\",\"\"" + String(repeating: ",\"\"", count: 13) + "\r\n"))
            workout.pieces = [ErgPiece(orderIndex: 0, metersPerRep: 400),
                              ErgPiece(orderIndex: 1, metersPerRep: 425, restSeconds: 0, avgSplitSecPer500: 0)]
            try writer.save()
            let mixed = String(decoding: try BackupStore.snapshot(for: writer).csv(), as: UTF8.self)
            let timing = String(repeating: ",\"\"", count: 6)
            XCTAssertTrue(mixed.hasSuffix("\"0\",\"1\",\"400\",\"\",\"\"" + timing + ",\"1\",\"1\",\"425\",\"0\",\"0.0\"" + timing + "\r\n"))
            XCTAssertEqual(try history(writer).count, 2)
        }
    }

    @MainActor func testImmediateExportAfterAddDefersToNormalSaveAndKeepsItsSnapshot() throws {
        try withStore(disposableStore()) { writer in
            let workout = ErgWorkout(startDate: .now, totalMeters: 1000, pieces: [ErgPiece(orderIndex: 0, metersPerRep: 1000)])
            writer.insert(workout) // The same insertion and unsaved state as AddWorkoutStructuredView.save().
            XCTAssertThrowsError(try BackupStore.snapshot(for: writer)) { XCTAssertTrue($0 is BackupError) }
            XCTAssertTrue(writer.hasChanges)
            XCTAssertTrue(try history(writer).isEmpty)
            try writer.save() // The normal writer completes its save. Export never saves it.
            let snapshot = try BackupStore.snapshot(for: writer)
            XCTAssertEqual(snapshot.workouts.map(\.id), [workout.id])
            XCTAssertEqual(snapshot.pieces.map(\.id), workout.pieces.map(\.id))
            workout.totalMeters = 2222
            XCTAssertEqual(snapshot.workouts.first?.totalMeters, 1000)
            XCTAssertEqual(try history(writer).count, 1)
            writer.rollback()
        }
    }
}
