import Foundation
import SwiftData
#if canImport(XCTest) && !PRIOR_FIXTURE
@testable import MeteriOS
#endif

enum EditUndoFixture {
    static func id(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "51000000-0000-0000-0000-%012d", n))!
    }

    @MainActor static func seed(_ context: ModelContext) throws {
        let today = Calendar.current.startOfDay(for: Date.now)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        func piece(_ n: Int, _ order: Int, _ reps: Int, _ meters: Int, _ rest: Int?, _ split: Double?) -> ErgPiece {
            let p = ErgPiece(orderIndex: order, reps: reps, metersPerRep: meters, restSeconds: rest, avgSplitSecPer500: split)
            p.id = id(n)
            p.reps = reps
            return p
        }
        func session(_ n: Int, _ date: Date, _ start: Double, _ title: String, _ total: Int, _ pieces: [ErgPiece]) {
            let w = ErgWorkout(startDate: date.addingTimeInterval(start), title: title, totalMeters: total,
                               notes: "Old, \"\(title)\"\n雪 e\u{301}", pieces: pieces)
            w.id = id(n)
            w.dayKey = date.addingTimeInterval(17.125)
            context.insert(w)
        }
        session(1, today, 43200.375, "Harbor intervals", 4400, [
            piece(13, 37, 3, 250, 45, 0), piece(11, -9, -2, 1000, nil, 117.12345678901234),
            piece(12, 11, 4, 250, 0, nil)])
        session(2, today, 28800.875, "River six", 6000, [piece(21, 8, 1, 6000, nil, 122.98765432109876)])
        session(3, yesterday, 39600.625, "Meters only", 2500, [])
        context.insert(piece(90, -12, 0, -17, nil, nil))
        try context.save()
    }
}
