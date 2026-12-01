import Foundation
import SwiftData

// Compile with the reviewed revision's ErgWorkout.swift, independently of the app under test.
@main
struct MakePriorStore {
    @MainActor static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let config = ModelConfiguration(schema: schema, url: url)
        let store = try ModelContainer(for: schema, configurations: [config])
        let context = store.mainContext

        func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "10000000-0000-0000-0000-%012d", n))! }
        let intervals = ErgPiece(orderIndex: 7, reps: 4, metersPerRep: 1000, restSeconds: 150,
                                 avgSplitSecPer500: 119.12345678901234)
        intervals.id = id(11)
        let warmup = ErgPiece(orderIndex: -2, metersPerRep: 350, restSeconds: 0, avgSplitSecPer500: 0)
        warmup.id = id(12)
        warmup.reps = 0
        let orphan = ErgPiece(orderIndex: 9, metersPerRep: -17)
        orphan.id = id(13)
        orphan.reps = -3
        context.insert(orphan)

        let morning = ErgWorkout(startDate: Date(timeIntervalSinceReferenceDate: 817300800.1234567),
                                 title: "Café, \"火\"", totalMeters: 4800, notes: "line 1,\r\n\"line 2\" 🚣",
                                 pieces: [intervals, warmup])
        morning.id = id(1)
        morning.dayKey = Date(timeIntervalSinceReferenceDate: 817257601.125)
        let evening = ErgWorkout(startDate: Date(timeIntervalSinceReferenceDate: 817314500.625),
                                 totalMeters: 2300)
        evening.id = id(2)
        evening.dayKey = morning.dayKey
        let old = ErgWorkout(startDate: Date(timeIntervalSinceReferenceDate: 757598400.875),
                             title: "Older row", totalMeters: 17, notes: "snow ❄")
        old.id = id(3)
        old.dayKey = Date(timeIntervalSinceReferenceDate: 757555200)
        for workout in [morning, evening, old] { context.insert(workout) }
        try context.save()
    }
}
