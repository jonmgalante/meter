import Foundation
import SwiftData

@main
struct ExportV1 {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let config = ModelConfiguration(schema: schema, url: URL(fileURLWithPath: args[1]), allowsSave: false)
        let container = try ModelContainer(for: schema, configurations: [config])
        defer { withExtendedLifetime(container) {} }
        let snapshot = try BackupStore.snapshot(for: container.mainContext)
        precondition(snapshot.version == 1)
        try snapshot.json().write(to: URL(fileURLWithPath: args[2]), options: .withoutOverwriting)
    }
}
