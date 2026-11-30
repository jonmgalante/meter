import Foundation
import SwiftData

/// Supplemental fixture for a checkout that already stores monitor times and distances.
@main struct SeedTiming {
    @MainActor static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let store = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
        let context = store.mainContext
        context.autosaveEnabled = false
        let existing = try context.fetch(FetchDescriptor<ErgWorkout>())
        guard existing.count == 16, let single = existing.first(where: { $0.title == "Single 2k" }),
              let two = single.pieces.first else { throw CocoaError(.fileReadCorruptFile) }
        two.measuredGroupWorkMs = 450700
        single.sessionElapsedMs = 480030
        for i in 0..<3 {
            let group = ErgPiece(orderIndex: -8, reps: 4, metersPerRep: 0, restSeconds: 150)
            group.targetDurationMsPerRep = 300000
            group.measuredGroupWorkMs = 1_200_007
            if i == 0 { group.achievedGroupMeters = 4803 }
            if i == 1 { group.achievedMetersByRepData = Data("[1199, 1200,1201, 1203]".utf8) }
            let date = single.startDate.addingTimeInterval(Double(i - 4) * 86400)
            let session = ErgWorkout(startDate: date, title: "Timed fixture \(i)", totalMeters: 5000, pieces: [group])
            context.insert(session)
        }
        try context.save()
        withExtendedLifetime(store) {}
    }
}
