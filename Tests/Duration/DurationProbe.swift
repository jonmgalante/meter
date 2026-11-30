import Darwin
import Foundation
import SwiftData

@main
struct DurationProbe {
    enum Failure: Error { case unexpectedStore, stalePlan }

    @MainActor static func main() throws {
        let args = CommandLine.arguments
        let mode = args[1]
        if mode == "reconcile" {
            let files = args.dropFirst(2).map { URL(fileURLWithPath: $0) }
            guard files.count == 4 else { throw Failure.unexpectedStore }
            try RecoveryReconcile.write(base: files[0], newer: files[1], recovered: files[2], output: files[3])
            return
        }
        let url = URL(fileURLWithPath: args[2])
        let archiveURL = URL(fileURLWithPath: args[3])
        let schema = Schema([ErgWorkout.self, ErgPiece.self])
        let store = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
        defer { withExtendedLifetime(store) {} }
        let context = store.mainContext
        context.autosaveEnabled = false
        switch mode {
        case "open": _ = try context.fetch(FetchDescriptor<ErgWorkout>())
        case "export":
            let snapshot = try BackupStore.snapshot(for: context)
            try snapshot.json().write(to: archiveURL, options: .withoutOverwriting)
            try snapshot.csv().write(to: archiveURL.deletingPathExtension().appendingPathExtension("csv"), options: .withoutOverwriting)
        case "local-edit":
            let rows = try context.fetch(FetchDescriptor<ErgWorkout>()).filter { $0.title == "River six" }
            guard rows.count == 1 else { throw Failure.unexpectedStore }
            let edit = try WorkoutEditSession(selecting: WorkoutRowID(rows[0]), in: context)
            var draft = WorkoutDraft(edit.original.record)
            draft.notes = "Recovered-side revision"
            try edit.save(draft, in: context)
        case "new-results":
            let old = try context.fetch(FetchDescriptor<ErgWorkout>()).filter { $0.title == "Historical 2k" }
            guard old.count == 1 else { throw Failure.unexpectedStore }
            let edit = try WorkoutEditSession(selecting: WorkoutRowID(old[0]), in: context)
            var changed = WorkoutDraft(edit.original.record)
            changed.notes = "Newer notes, 雪\nRecorded later"
            changed.elapsedText = "9:21.007"
            try edit.save(changed, in: context)
            for byRep in [false, true] {
                var draft = WorkoutDraft()
                var group = PieceDraft(repsText: "4", restText: "0:45")
                group.targetKind = .duration
                group.durationText = "5:00"
                group.measuredText = "20:00.007"
                group.distanceEntry = byRep ? .byRep : .total
                if byRep { group.repMetersText = "1199, 1200, 1201, 1203" } else { group.achievedText = "4803" }
                draft.pieces = [group]
                draft.totalText = "4903"
                draft.notes = byRep ? "Four unequal reps" : "Group distance only"
                try NewWorkoutWriter().save(draft, in: store)
            }
        case "import", "interrupt", "after-commit":
            let backup = try ImportBackup(data: Data(contentsOf: archiveURL))
            let plan = try BackupStore.preview(backup, for: context)
            guard plan.counts(.conflict) == .init() else { throw Failure.stalePlan }
            if mode == "interrupt" { watchWAL(url.path + "-wal") }
            guard case .completed = try BackupStore.confirm(backup, plan: plan, for: context) else { throw Failure.stalePlan }
            if mode == "after-commit" { terminate("after commit") }
        default: throw Failure.unexpectedStore
        }
    }

    nonisolated private static func terminate(_ message: String) {
        FileHandle.standardError.write(Data(("interrupted " + message + "\n").utf8))
        kill(getpid(), SIGKILL)
    }

    // A disposable SQLite trigger creates uncommitted WAL pages while the insert is executing.
    nonisolated private static func watchWAL(_ path: String) {
        DispatchQueue.global().async {
            let until = ProcessInfo.processInfo.systemUptime + 30
            while ProcessInfo.processInfo.systemUptime < until {
                let attributes = try? FileManager.default.attributesOfItem(atPath: path)
                if let size = attributes?[.size] as? NSNumber, size.intValue > 1_048_576 { terminate("inside insert") }
                Thread.sleep(forTimeInterval: 0.005)
            }
            _exit(2)
        }
    }
}
