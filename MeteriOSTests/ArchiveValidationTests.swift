import Foundation
import SwiftData
import XCTest
@testable import MeteriOS

final class ArchiveValidationTests: XCTestCase {
    private typealias Object = [String: Any]

    private func json(_ object: Object) throws -> Data { try JSONSerialization.data(withJSONObject: object) }

    @MainActor func testDamagedOrUnsupportedFilesCannotReachConfirmation() throws {
        let url = try disposableStore(prior: true)
        try withStore(url) { writer in
            let before = try history(writer).map(\.token)
            let data = try BackupStore.snapshot(for: writer).json()
            let document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Object)
            let workouts = try XCTUnwrap(document["workouts"] as? [Object])
            let pieces = try XCTUnwrap(document["pieces"] as? [Object])

            func reject(_ change: (inout Object) -> Void, line: UInt = #line) throws {
                var damaged = document
                change(&damaged)
                let bytes = try json(damaged)
                XCTAssertThrowsError(try ImportBackup(data: bytes), line: line)
            }
            XCTAssertThrowsError(try ImportBackup(data: data.prefix(40)))
            try reject { $0["version"] = 3 }
            try reject { $0["format"] = "another app" }
            try reject { $0["version"] = "1" }
            try reject { $0.removeValue(forKey: "pieces") }
            for field in ["id", "startDate", "dayKey", "title", "totalMeters", "notes", "pieces", "sessionElapsedMs"] {
                var records = workouts
                records[0].removeValue(forKey: field)
                try reject { $0["workouts"] = records }
            }
            for field in ["id", "orderIndex", "reps", "metersPerRep", "restSeconds", "avgSplitSecPer500",
                          "targetDurationMsPerRep", "measuredGroupWorkMs", "achievedGroupMeters", "achievedMetersByRepData"] {
                var records = pieces
                records[0].removeValue(forKey: field)
                try reject { $0["pieces"] = records }
            }
            for (field, invalid) in [("id", "bad UUID"), ("startDate", "nan"), ("dayKey", "x000000000000000")] {
                var records = workouts
                records[0][field] = invalid
                try reject { $0["workouts"] = records }
            }
            for links in [[pieces.count], [-1], [0, 0]] {
                var records = workouts
                records[0]["pieces"] = links
                try reject { $0["workouts"] = records }
            }
            var invalidNumber = pieces
            invalidNumber[0]["avgSplitSecPer500"] = "7ff8000000000000"
            try reject { $0["pieces"] = invalidNumber }
            var shared = workouts
            shared[0]["pieces"] = [0]
            shared[1]["pieces"] = [0]
            try reject { $0["workouts"] = shared }
            XCTAssertFalse(writer.hasChanges)
            XCTAssertEqual(try history(writer).map(\.token), before)
        }
        try withStore(url) { try assertReviewedGraph($0) }
    }

    @MainActor func testEveryRawFieldAndOwnershipAffectIdentity() throws {
        try withStore(disposableStore(prior: true)) { writer in
            let data = try BackupStore.snapshot(for: writer).json()
            let original = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Object)
            @MainActor func check(_ collection: String, id: Int, key: String, value: Any, line: UInt = #line) throws {
                var object = original
                var records = try XCTUnwrap(object[collection] as? [Object])
                let target = try XCTUnwrap(records.firstIndex { $0["id"] as? String == fixtureID(id).uuidString })
                records[target][key] = value
                object[collection] = records
                let plan = try BackupStore.preview(ImportBackup(data: json(object)), for: writer)
                XCTAssertGreaterThan(plan.counts(.conflict).pieces, 0, line: line)
                XCTAssertGreaterThan(plan.counts(.conflict).workouts, 0, line: line)
            }
            try check("workouts", id: 1, key: "id", value: UUID().uuidString)
            try check("workouts", id: 1, key: "startDate", value: String(Double(817300800.1234567).nextUp.bitPattern, radix: 16))
            try check("workouts", id: 1, key: "dayKey", value: String(Double(817257601.125).nextDown.bitPattern, radix: 16))
            try check("workouts", id: 1, key: "title", value: "Cafe\u{301}, \"火\"")
            try check("workouts", id: 1, key: "totalMeters", value: 4799)
            try check("workouts", id: 1, key: "notes", value: "line 1,\n\"line 2\" 🚣")
            try check("workouts", id: 1, key: "pieces", value: [Int]())
            try check("pieces", id: 11, key: "id", value: UUID().uuidString)
            try check("pieces", id: 11, key: "orderIndex", value: -1)
            try check("pieces", id: 11, key: "reps", value: 3)
            try check("pieces", id: 11, key: "metersPerRep", value: 999)
            try check("pieces", id: 12, key: "restSeconds", value: NSNull())
            try check("pieces", id: 12, key: "avgSplitSecPer500", value: NSNull())
            try check("pieces", id: 11, key: "avgSplitSecPer500", value: String(Double(119.12345678901234).nextUp.bitPattern, radix: 16))
            XCTAssertEqual(try history(writer).flatMap(\.changes).count, 6)
        }
    }

    @MainActor func testArchiveLocalLinksKeepSeparateRowsWithRepeatedUUIDs() throws {
        let backup = try withStore(disposableStore()) { writer in
            for meters in [1000, 2000] {
                let piece = ErgPiece(orderIndex: 0, metersPerRep: meters)
                piece.id = fixtureID(11)
                let workout = ErgWorkout(startDate: .init(timeIntervalSinceReferenceDate: 0), totalMeters: meters, pieces: [piece])
                workout.id = fixtureID(1)
                writer.insert(workout)
            }
            let orphan = ErgPiece(orderIndex: 0, metersPerRep: 3000)
            orphan.id = fixtureID(11)
            writer.insert(orphan)
            try writer.save()
            return try ImportBackup(data: BackupStore.snapshot(for: writer).json())
        }
        let url = try disposableStore()
        try withStore(url) { writer in
            let plan = try BackupStore.preview(backup, for: writer)
            XCTAssertEqual(plan.counts(.new), .init(workouts: 2, pieces: 3))
            _ = try BackupStore.confirm(backup, plan: plan, for: writer)
        }
        try withStore(url) { writer in
            let workouts = try writer.fetch(FetchDescriptor<ErgWorkout>())
            XCTAssertEqual(workouts.map(\.id), [fixtureID(1), fixtureID(1)])
            XCTAssertEqual(workouts.map(\.totalMeters).sorted(), [1000, 2000])
            for workout in workouts {
                XCTAssertEqual(workout.pieces.map(\.metersPerRep), [workout.totalMeters])
            }
            let allPieces = try writer.fetch(FetchDescriptor<ErgPiece>())
            XCTAssertEqual(allPieces.map(\.id), Array(repeating: fixtureID(11), count: 3))
            XCTAssertEqual(allPieces.map(\.metersPerRep).sorted(), [1000, 2000, 3000])
            let duplicate = try BackupStore.preview(backup, for: writer)
            XCTAssertEqual(duplicate.counts(.identical), .init(workouts: 2, pieces: 3))
            let first = try XCTUnwrap(workouts.first)
            first.notes = "Changed"
            try writer.save()
            let ambiguous = try BackupStore.preview(backup, for: writer)
            XCTAssertEqual(ambiguous.counts(.conflict), .init(workouts: 2, pieces: 3))
            XCTAssertEqual(ambiguous.counts(.new), .init())
        }
    }

    @MainActor func testFailedStoreOpenRetainsOriginalBytes() throws {
        let url = try disposableStore()
        let bytes = Data("synthetic unreadable SQLite file".utf8)
        try bytes.write(to: url)
        XCTAssertThrowsError(try withStore(url) { _ in XCTFail("Unexpected replacement store") })
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }
}
