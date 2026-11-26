import Foundation
import SwiftData

// Build against the reviewed model, outside the candidate target. Refuse to replace an existing store.
@main
struct MakeHistoryFixture {
    @MainActor static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let store = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
        let writer = store.mainContext
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "72000000-0000-0000-0000-%012d", n))! }
        func piece(_ n: Int, _ order: Int, _ reps: Int, _ meters: Int, _ rest: Int?, _ split: Double?) -> ErgPiece {
            let p = ErgPiece(orderIndex: order, reps: reps, metersPerRep: meters, restSeconds: rest, avgSplitSecPer500: split)
            p.id = id(n)
            p.reps = reps
            return p
        }
        func session(_ n: Int, _ daysAgo: Int, _ hour: Int, _ title: String, _ notes: String,
                     _ total: Int, _ pieces: [ErgPiece]) {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: today)!
            let workout = ErgWorkout(startDate: day.addingTimeInterval(Double(hour * 3600) + 0.375),
                                     title: title, totalMeters: total, notes: notes, pieces: pieces)
            workout.id = id(n)
            workout.dayKey = day.addingTimeInterval(0.125)
            writer.insert(workout)
        }
        // A and B intentionally share both their business UUID and their first group's business UUID.
        session(1, 0, 18, "Evening session A", "A detail", 4700,
                [piece(11, 0, 4, 1000, 60, 123.4), piece(12, 1, 1, 250, 150, 98)])
        session(1, 0, 9, "Race rehearsal B", "Orchid finish · B detail", 4950,
                [piece(13, 1, 1, 500, nil, nil), piece(11, 0, 4, 1000, 150, 113.712345678)])
        session(3, 2, 12, "Earlier intervals C", "Different result", 5700,
                [piece(31, 7, 4, 1000, 150, 126.25), piece(32, 9, 1, 500, nil, 119)])
        session(4, 3, 12, "Zero-rest finish", "", 4500,
                [piece(41, 0, 4, 1000, 150, 115), piece(42, 1, 1, 500, 0, 0)])
        session(5, 4, 12, "Reversed groups", "", 4500,
                [piece(51, 0, 1, 500, nil, nil), piece(52, 1, 4, 1000, 150, 117)])
        session(6, 1, 10, "Harbor easy", "Total only, 雪", 6000, [])
        session(7, 5, 10, "", "Incomplete", 250, [piece(71, -2, 0, 250, nil, nil)])
        writer.insert(piece(90, -1, -2, 17, nil, nil))
        for i in 0..<360 {
            let n = 1000 + i
            let groups: [ErgPiece]
            if i.isMultiple(of: 20) { groups = [piece(2000+i, 0, 4, 1000, 150, 121.5)] }
            else if i.isMultiple(of: 4) { groups = [] }
            else { groups = [piece(2000+i, 0, 1, 6000, nil, nil)] }
            session(n, 6 + 2*i, 12, "", "", 6000, groups)
        }
        try writer.save()
        withExtendedLifetime(store) {}
    }
}
