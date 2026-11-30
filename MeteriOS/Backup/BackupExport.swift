import Foundation

extension WorkoutBackup {
    nonisolated func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(WorkoutBackup(workouts: workouts, pieces: pieces))
    }

    nonisolated func csv() -> Data {
        let columnsPerGroup = 11
        let groups = max(1, workouts.map(\.pieces.count).max() ?? 0)
        var header = ["Start date (UTC)", "Workout ID", "Title", "Session total (m)", "Notes",
                      "Session elapsed including rest (ms)", "Session elapsed (m:ss.fff)"]
        for index in 0..<groups {
            let group = "Group \(index + 1)"
            header += ["\(group) order index", "\(group) reps", "\(group) meters per rep (m)",
                       "\(group) rest (s)", "\(group) recorded average split (s/500 m)",
                       "\(group) target per rep (ms)", "\(group) measured work excluding rest (ms)",
                       "\(group) achieved total (m)", "\(group) achieved meters by rep (ordered)",
                       "\(group) target per rep (m:ss.fff)", "\(group) measured work (m:ss.fff)"]
        }
        func row(_ cells: [String]) -> String {
            cells.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
                .joined(separator: ",") + "\r\n"
        }
        var result = Data(row(header).utf8)
        for workout in workouts.sorted(by: { $0.startDate.value > $1.startDate.value }) {
            var cells = [workout.startDate.displayDate, workout.id.uuidString, workout.title,
                         String(workout.totalMeters), workout.notes, workout.sessionElapsedMs.value.map(String.init) ?? ""]
            cells.append(workout.sessionElapsedMs.value.map(WorkoutClock.string) ?? "")
            let links = workout.pieces.sorted { a, b in
                let lhs = pieces[a], rhs = pieces[b]
                if lhs.orderIndex != rhs.orderIndex { return lhs.orderIndex < rhs.orderIndex }
                if lhs.id != rhs.id { return lhs.id.uuidString < rhs.id.uuidString }
                return a < b
            }
            for link in links {
                let p = pieces[link]
                cells += [String(p.orderIndex), String(p.reps), p.targetDurationMsPerRep.value == nil ? String(p.metersPerRep) : "",
                          p.restSeconds.value.map(String.init) ?? "",
                          p.avgSplitSecPer500.value.map { String($0.value) } ?? ""]
                cells.append(p.targetDurationMsPerRep.value.map { String($0) } ?? "")
                cells.append(p.measuredGroupWorkMs.value.map { String($0) } ?? "")
                cells.append(p.achievedGroupMeters.value.map { String($0) } ?? "")
                cells.append(p.outcome.repMeters?.map { String($0) }.joined(separator: ", ") ?? "")
                cells.append(p.targetDurationMsPerRep.value.map(WorkoutClock.string) ?? "")
                cells.append(p.measuredGroupWorkMs.value.map(WorkoutClock.string) ?? "")
            }
            cells += Array(repeating: "", count: columnsPerGroup * (groups - links.count))
            result.append(contentsOf: row(cells).utf8)
        }
        return result
    }
}

extension WorkoutBackup.Binary64 {
    nonisolated var displayDate: String {
        // Date formatters have a bounded calendar range. The backup itself has no such limit.
        guard value.isFinite, date >= .distantPast, date <= .distantFuture else {
            return "\(value) s since 2001-01-01 UTC"
        }
        return date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon))
    }
}

/// UIKit's completion handler also retains this lease while the activity reads the URLs.
nonisolated final class BackupFiles: Identifiable, Sendable {
    let id = UUID()
    let csvURL: URL
    let jsonURL: URL
    private let directory: URL

    init(_ snapshot: WorkoutBackup, now: Date = .now) throws {
        let day = now.formatted(.iso8601.year().month().day())
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("MeterShare-\(id)")
        csvURL = directory.appendingPathComponent("Meter-Workouts-\(day).csv")
        jsonURL = directory.appendingPathComponent("Meter-Backup-\(day).json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            try snapshot.csv().write(to: csvURL, options: .atomic)
            try snapshot.json().write(to: jsonURL, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}
