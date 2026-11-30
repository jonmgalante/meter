import Foundation

/// Offline recovery. Produce a separate archive for validation and clean restore.
/// Never mutate an input store or silently choose between two edits to the same graph.
nonisolated enum RecoveryReconcile {
    enum Failure: Error { case requiresV2, ambiguous(UUID), conflicting(UUID), missing(UUID) }

    private struct Group {
        let workout: WorkoutBackup.Workout?
        let pieces: [WorkoutBackup.Piece]
        let value: GroupValue
    }

    private static func index(_ url: URL) throws -> [UUID: Group] {
        let input = try ImportBackup(data: Data(contentsOf: url))
        let a = input.archive
        guard a.version == 2 else { throw Failure.requiresV2 }
        var seen = Set<UUID>()
        for id in a.workouts.map(\.id) + a.pieces.map(\.id) where !seen.insert(id).inserted {
            throw Failure.ambiguous(id)
        }
        var result: [UUID: Group] = [:]
        for g in input.groups {
            let workout = g.workout.map { a.workouts[$0] }
            let pieces = g.pieces.map { a.pieces[$0] }
            let id = workout?.id ?? pieces[0].id
            result[id] = Group(workout: workout, pieces: pieces, value: GroupValue(g, in: a))
        }
        return result
    }

    static func write(base: URL, newer: URL, recovered: URL, output: URL) throws {
        let start = try index(base), later = try index(newer), local = try index(recovered)
        let keys = Set(start.keys).union(later.keys).union(local.keys).sorted()
        var workouts: [WorkoutBackup.Workout] = [], pieces: [WorkoutBackup.Piece] = []
        var seen = Set<UUID>()
        for id in keys {
            let old = start[id], new = later[id], restored = local[id]
            let kinds = [old, new, restored].compactMap { $0.map { $0.workout != nil } }
            guard Set(kinds).count == 1 else { throw Failure.ambiguous(id) }
            if old != nil && (new == nil || restored == nil) { throw Failure.missing(id) }
            let group: Group?
            if new?.value == restored?.value || old?.value == restored?.value { group = new }
            else if old?.value == new?.value { group = restored }
            else { throw Failure.conflicting(id) }
            guard let group else { continue }
            let refs = Array(pieces.count..<(pieces.count + group.pieces.count))
            for entry in group.pieces {
                guard seen.insert(entry.id).inserted else { throw Failure.ambiguous(entry.id) }
                pieces.append(entry)
            }
            if let w = group.workout {
                guard seen.insert(w.id).inserted else { throw Failure.ambiguous(w.id) }
                workouts.append(.init(id: w.id, startDate: w.startDate, dayKey: w.dayKey, title: w.title,
                                      totalMeters: w.totalMeters, notes: w.notes, pieces: refs, sessionElapsedMs: w.sessionElapsedMs))
            }
        }
        let data = try WorkoutBackup(workouts: workouts, pieces: pieces).json()
        _ = try ImportBackup(data: data)
        try data.write(to: output, options: .withoutOverwriting)
    }
}
