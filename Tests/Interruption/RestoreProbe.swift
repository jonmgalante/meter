import Darwin
import Foundation
import SwiftData

@main
struct RestoreProbe {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        let mode = args[1]
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let configuration = ModelConfiguration(schema: schema, url: URL(fileURLWithPath: args[2]))
        let store = try ModelContainer(for: schema, configurations: [configuration])
        try withExtendedLifetime(store) {
            let writer = store.mainContext
            let file = URL(fileURLWithPath: args[3])
            switch mode {
            case "export":
                try BackupStore.snapshot(for: writer).json().write(to: file)
            case "seed":
                let keep = ErgWorkout(startDate: Date(timeIntervalSinceReferenceDate: 150),
                                      title: "Pre-existing", totalMeters: 41)
                keep.id = UUID(uuidString: "10000000-0000-0000-0000-000000000099")!
                writer.insert(keep)
                try writer.save()
            case "interrupt", "committed", "repeat":
                let backup = try ImportBackup.read(file)
                let plan = try BackupStore.preview(backup, for: writer)
                if mode == "interrupt" { watchForUncommittedPages(at: args[2] + "-wal") }
                guard case .completed = try BackupStore.confirm(backup, plan: plan, for: writer) else {
                    fatalError("Unexpected stale plan")
                }
                if mode == "committed" {
                    FileHandle.standardError.write(Data("interrupting after commit\n".utf8))
                    kill(getpid(), SIGKILL)
                }
            default:
                fatalError("Unknown probe mode")
            }
        }
    }

    // The fixture's AFTER INSERT trigger spills a large blob to the WAL, then
    // stays inside that same SQL statement. No production hooks are needed.
    private static func watchForUncommittedPages(at path: String) {
        DispatchQueue.global().async {
            let deadline = ProcessInfo.processInfo.systemUptime + 30
            while ProcessInfo.processInfo.systemUptime < deadline {
                let attributes = try? FileManager.default.attributesOfItem(atPath: path)
                if let bytes = attributes?[.size] as? NSNumber, bytes.intValue > 1_048_576 {
                    FileHandle.standardError.write(Data("interrupting inside SQLite insert\n".utf8))
                    kill(getpid(), SIGKILL)
                }
                Thread.sleep(forTimeInterval: 0.005)
            }
            FileHandle.standardError.write(Data("Timed out waiting for uncommitted WAL pages\n".utf8))
            _exit(2)
        }
    }
}
