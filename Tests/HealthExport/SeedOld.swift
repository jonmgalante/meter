import Foundation
import SwiftData

// Compile this executable with the app model from the pinned old Release.
@main struct SeedOld {
    @MainActor static func main() throws {
        guard ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Meter-Disposable-Health-Export" else {
            throw CocoaError(.userCancelled)
        }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let store = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
        let writer = store.mainContext
        writer.autosaveEnabled = false
        guard try writer.fetchCount(FetchDescriptor<ErgWorkout>()) == 0,
              try writer.fetchCount(FetchDescriptor<ErgPiece>()) == 0 else { throw CocoaError(.fileWriteFileExists) }
        let day = Calendar.current.date(from: DateComponents(year: 2025, month: 6, day: 12))!
        let p = ErgPiece(orderIndex: -4, reps: 4, metersPerRep: 1000, restSeconds: 150, avgSplitSecPer500: 111.234567890123)
        let a = ErgWorkout(startDate: day, title: "Synthetic intervals", totalMeters: 5000, notes: "Warmup, 1,000 m\n雪", pieces: [p])
        let b = ErgWorkout(startDate: day, title: "Synthetic six", totalMeters: 6000, pieces: [])
        a.id = UUID(uuidString: "10000000-0000-4000-8000-000000000001")!
        b.id = UUID(uuidString: "10000000-0000-4000-8000-000000000002")!
        let orphan = ErgPiece(orderIndex: 8, reps: 1, metersPerRep: 0, restSeconds: 0)
        orphan.reps = -2
        writer.insert(a); writer.insert(b); writer.insert(orphan)
        try writer.save()
        withExtendedLifetime(store) {}
    }
}
