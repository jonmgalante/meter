import Foundation
import SwiftData

/// Compiled with the old checkout's unmodified ErgWorkout.swift, outside the app.
@main struct Seed {
    @MainActor static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        precondition(FileManager.default.fileExists(atPath: url.path))
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let store = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
        let context = store.mainContext
        context.autosaveEnabled = false
        guard try context.fetchCount(FetchDescriptor<ErgWorkout>()) == 0,
              try context.fetchCount(FetchDescriptor<ErgPiece>()) == 0 else { throw CocoaError(.fileWriteFileExists) }
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_749_081_600))
        func group(_ reps: Int, _ meters: Int, _ rest: Int?, _ split: Double?, order: Int = 0) -> ErgPiece {
            ErgPiece(orderIndex: order, reps: reps, metersPerRep: meters, restSeconds: rest, avgSplitSecPer500: split)
        }
        func add(_ title: String, _ offset: Int, _ total: Int, _ pieces: [ErgPiece], rawDate: Bool = false) {
            let date = calendar.date(byAdding: .day, value: offset, to: day)!
            let row = ErgWorkout(startDate: date, title: title, totalMeters: total,
                                 notes: "Boat, “\(title)”\n雪 e\u{301}", pieces: pieces)
            if rawDate {
                row.startDate = date.addingTimeInterval(3600.125)
                row.dayKey = date.addingTimeInterval(0.375)
            }
            context.insert(row)
        }
        add("Compare anchor", 8, 4450, [group(4, 1000, 150, 111)])
        add("Same day peer", 8, 4000, [group(4, 1000, 150, 90)])
        add("Incomplete match", 7, 4300, [group(4, 1000, 150, nil)])
        add("Earlier tie A", 6, 4400, [group(4, 1000, 150, 120)])
        add("Earlier tie B", 6, 4500, [group(4, 1000, 150, 120.04)])
        add("Previous set", 5, 4000, [group(4, 1000, 150, 121.3123456789)], rawDate: true)
        add("Three minute rest", 4, 4000, [group(4, 1000, 180, 99)])
        add("Zero rest", 3, 4000, [group(4, 1000, 0, nil)])
        add("Unknown rest", 2, 4000, [group(4, 1000, nil, 99)])
        add("Ten short", 1, 2500, [group(10, 250, 45, 100)])
        add("Continuous 6k", 0, 6200, [group(1, 6000, nil, 125)])
        add("Warmup to 6k", 0, 6000, [group(1, 5000, nil, 115)])
        add("Total 6k", 0, 6000, [])
        add("Single 2k", -1, 2000, [group(1, 2000, nil, 112.6)])
        add("Four 2k", -2, 8000, [group(4, 2000, 150, 105)])
        add("Mixed distances", -3, 3000, [group(1, 1000, 0, nil, order: -8), group(4, 500, 45, 123, order: 11)])
        let orphan = group(1, -17, 0, 121.1234567890123, order: -9)
        orphan.reps = -2
        context.insert(orphan)
        try context.save()
        withExtendedLifetime(store) {}
    }
}
