import Foundation
import SwiftData

@main
struct SeedLegacy {
    @MainActor static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
        let context = container.mainContext
        context.autosaveEnabled = false
        let saved = try context.fetch(FetchDescriptor<ErgWorkout>())
        guard saved.count == 1, saved[0].totalMeters == 3817, saved[0].pieces.count == 1 else { throw CocoaError(.fileReadCorruptFile) }
        context.author = "Meter.SyntheticPriorFixture"
        let pace = ErgPiece(orderIndex: 0, metersPerRep: 2000, avgSplitSecPer500: 112.6)
        pace.id = EditUndoFixture.id(52)
        let old2k = ErgWorkout(startDate: saved[0].startDate.addingTimeInterval(-86400.625), title: "Historical 2k",
                               totalMeters: 2000, pieces: [pace])
        old2k.id = EditUndoFixture.id(51)
        context.insert(old2k)
        try EditUndoFixture.seed(context)
        withExtendedLifetime(container) {}
    }
}
