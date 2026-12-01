import Foundation
import SwiftData
import XCTest
@testable import MeteriOS

extension XCTestCase {
    func disposableStore(prior: Bool = false) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MeterBackupTest-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { [weak self] in
            if self?.testRun?.totalFailureCount == 0 { try FileManager.default.removeItem(at: directory) }
            else { print("Retained disposable store at \(directory.path)") }
        }
        let url = directory.appendingPathComponent("default.store")
        if prior {
            let fixture = try XCTUnwrap(Bundle(for: ExportTests.self).url(forResource: "ReviewedFixture", withExtension: "sqlite"))
            try FileManager.default.copyItem(at: fixture, to: url)
        }
        return url
    }

    @MainActor func withStore<T>(_ url: URL, allowsSave: Bool = true, _ work: (ModelContext) throws -> T) throws -> T {
        try autoreleasepool {
            let schema = Schema([ErgWorkout.self, ErgPiece.self])
            let config = ModelConfiguration(schema: schema, url: url, allowsSave: allowsSave)
            let store = try ModelContainer(for: schema, configurations: [config])
            return try withExtendedLifetime(store) { try work(store.mainContext) }
        }
    }

    @MainActor func history(_ context: ModelContext) throws -> [DefaultHistoryTransaction] {
        try context.fetchHistory(HistoryDescriptor<DefaultHistoryTransaction>())
    }

    func fixtureID(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "10000000-0000-0000-0000-%012d", n))!
    }

    /// Independent oracle for the prior schema fixture. No backup or restore code is used here.
    @MainActor func assertReviewedGraph(_ context: ModelContext, file: StaticString = #filePath, line: UInt = #line) throws {
        let workouts = try context.fetch(FetchDescriptor<ErgWorkout>(sortBy: [SortDescriptor(\.startDate, order: .reverse)]))
        XCTAssertEqual(workouts.map(\.id), [2, 1, 3].map(fixtureID), file: file, line: line)
        let expected: [(Int, Double, Double, String, Int, String, [Int])] = [
            (1, 817300800.1234567, 817257601.125, "Café, \"火\"", 4800, "line 1,\r\n\"line 2\" 🚣", [11, 12]),
            (2, 817314500.625, 817257601.125, "", 2300, "", []),
            (3, 757598400.875, 757555200, "Older row", 17, "snow ❄", [])
        ]
        for (id, start, day, title, total, notes, links) in expected {
            let w = try XCTUnwrap(workouts.first { $0.id == fixtureID(id) }, file: file, line: line)
            XCTAssertEqual(w.startDate.timeIntervalSinceReferenceDate.bitPattern, start.bitPattern, file: file, line: line)
            XCTAssertEqual(w.dayKey.timeIntervalSinceReferenceDate.bitPattern, day.bitPattern, file: file, line: line)
            XCTAssertEqual(Data(w.title.utf8), Data(title.utf8), file: file, line: line)
            XCTAssertEqual(w.totalMeters, total, file: file, line: line)
            XCTAssertEqual(Data(w.notes.utf8), Data(notes.utf8), file: file, line: line)
            XCTAssertEqual(w.pieces.map(\.id).sorted(), links.map(fixtureID), file: file, line: line)
        }

        let pieces = try context.fetch(FetchDescriptor<ErgPiece>())
        XCTAssertEqual(pieces.map(\.id).sorted(), [11, 12, 13].map(fixtureID), file: file, line: line)
        let values: [(Int, Int, Int, Int, Int?, Double?)] = [
            (11, 7, 4, 1000, 150, 119.12345678901234),
            (12, -2, 0, 350, 0, 0),
            (13, 9, -3, -17, nil, nil)
        ]
        for (id, order, reps, meters, rest, split) in values {
            let p = try XCTUnwrap(pieces.first { $0.id == fixtureID(id) }, file: file, line: line)
            XCTAssertEqual(p.orderIndex, order, file: file, line: line)
            XCTAssertEqual(p.reps, reps, file: file, line: line)
            XCTAssertEqual(p.metersPerRep, meters, file: file, line: line)
            XCTAssertEqual(p.restSeconds, rest, file: file, line: line)
            XCTAssertEqual(p.avgSplitSecPer500?.bitPattern, split?.bitPattern, file: file, line: line)
        }

        XCTAssertEqual(workouts.map(\.totalMeters), [2300, 4800, 17], file: file, line: line)
        let anchor = Date(timeIntervalSinceReferenceDate: 817300800)
        for range in [SummaryRange.day, .month, .year] {
            let stats = Aggregation.buildStats(workouts: workouts, range: range, anchorDate: anchor)
            XCTAssertEqual(stats.headlineValue, Formatters.meters(7100), file: file, line: line)
        }
    }
}
