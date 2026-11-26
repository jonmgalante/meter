import Foundation
import SwiftData

@main
struct MakePriorStore {
    @MainActor static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let config = ModelConfiguration(schema: schema, url: url)
        let container = try ModelContainer(for: schema, configurations: [config])
        try EditUndoFixture.seed(container.mainContext)
        withExtendedLifetime(container) {}
    }
}
