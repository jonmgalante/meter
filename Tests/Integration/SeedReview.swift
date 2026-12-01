import Foundation
import SwiftData

/// Compile with the frozen, unversioned models. The candidate opens the resulting store in place.
@main struct SeedReview {
    @MainActor static func main() throws {
        let env = ProcessInfo.processInfo.environment
        let url = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        guard let device = env["SIMULATOR_UDID"], !device.isEmpty,
              env["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Meter-main-updated-Review-") == true,
              url.path.contains("/CoreSimulator/Devices/\(device)/data/Containers/Data/Application/"),
              url.lastPathComponent == "default.store", !FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileWriteFileExists)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let store = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
        let writer = store.mainContext
        writer.autosaveEnabled = false
        let calendar = Calendar.current
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
            calendar.date(from: DateComponents(year: y, month: m, day: d))!
        }
        func piece(_ reps: Int, _ meters: Int, _ rest: Int?, _ pace: Double?, order: Int = 0) -> ErgPiece {
            ErgPiece(orderIndex: order, reps: reps, metersPerRep: meters, restSeconds: rest, avgSplitSecPer500: pace)
        }
        var count = 0
        func row(_ date: Date, _ title: String, _ meters: Int, _ pieces: [ErgPiece], _ notes: String = "") {
            count += 1
            let workout = ErgWorkout(startDate: date, title: title, totalMeters: meters, notes: notes, pieces: pieces)
            workout.id = UUID(uuidString: String(format: "20000000-aaaa-4000-8000-%012d", count))!
            writer.insert(workout)
        }

        var date = day(2024, 11, 30)
        var week = 0
        while date <= day(2026, 11, 30) {
            let month = calendar.component(.month, from: date)
            let meters = month == 8 || month == 11 ? 1500 : 7200
            if week > 0 && week.isMultiple(of: 13) && date < day(2026, 6, 1) {
                row(date, "Club intervals · winter plan", 5000, [piece(4, 1000, 150, 121)])
            } else {
                row(date, "Easy row", meters, week.isMultiple(of: 3) ? [] : [piece(1, meters, nil, nil)])
            }
            week += 1
            date = calendar.date(byAdding: .day, value: 7, to: date)!
        }
        row(day(2026, 7, 30), "Club intervals · summer", 5000, [piece(4, 1000, 150, 118.5)])
        row(day(2026, 8, 30), "Harbor intervl", 5000, [piece(4, 1000, 150, 116.5)], "Wind at the dock")
        row(day(2026, 9, 28), "Club intervals · September", 5000, [piece(4, 1000, 150, 119.5)])
        row(day(2026, 10, 26), "Club intervals · October", 5000, [piece(4, 1000, 150, 119)])
        row(day(2026, 11, 23), "Club intervals · November", 5000, [piece(4, 1000, 150, 117.5)], "Last result only; warmup 1000")
        row(day(2026, 11, 29), "Long-rest intervals", 5000, [piece(4, 1000, 180, 112)])
        row(day(2026, 11, 22), "Continuous six", 6000, [piece(1, 6000, nil, 120)])
        row(day(2026, 11, 21), "Quarter sprints", 2500, [piece(10, 250, 45, 108)])
        row(day(2026, 11, 20), "Mixed ladder", 3250, [
            piece(1, 1000, nil, 119), piece(2, 500, 75, 114, order: 1), piece(5, 250, 45, 111, order: 2)
        ])
        row(day(2026, 11, 30), "Recovery log", 1100, [])
        try writer.save()
        print("Seeded \(count) synthetic workouts.")
        withExtendedLifetime(store) {}
    }
}
