import Foundation

nonisolated struct RestorePlan: Equatable, Sendable {
    enum Status { case new, identical, conflict }
    struct Item: Equatable, Sendable {
        let group: BackupGroup
        let status: Status
    }
    struct Counts: Equatable {
        var workouts = 0
        var pieces = 0
    }
    let items: [Item]

    func counts(_ status: Status) -> Counts {
        items.reduce(into: Counts()) { result, item in
            guard item.status == status else { return }
            if item.group.workout != nil { result.workouts += 1 }
            result.pieces += item.group.pieces.count
        }
    }

    init(backup: ImportBackup, existing: WorkoutBackup) throws {
        let localGroups = try BackupGroup.groups(in: existing)
        let incoming = backup.groups.map { GroupValue($0, in: backup.archive) }
        let all = incoming + localGroups.map { GroupValue($0, in: existing) }
        // Combine groups that share a typed UUID on either side. This includes a
        // piece now owned by a different workout and ambiguous duplicate UUIDs.
        var byID = [RecordID: [Int]]()
        for (index, value) in all.enumerated() {
            for id in value.ids { byID[id, default: []].append(index) }
        }

        var visited = Set<Int>()
        var statuses = Array(repeating: Status.new, count: incoming.count)
        for start in incoming.indices where visited.insert(start).inserted {
            var pending = [start], source = [Int](), local = [Int]()
            while let index = pending.popLast() {
                if index < incoming.count { source.append(index) } else { local.append(index) }
                for id in all[index].ids {
                    for other in byID.removeValue(forKey: id) ?? [] where visited.insert(other).inserted {
                        pending.append(other)
                    }
                }
            }
            guard !local.isEmpty else { continue }
            // Compare multisets of complete groups. Record multiplicity, ownership,
            // every stored scalar and the orderIndex of each piece are significant.
            func frequencies(_ indices: [Int]) -> [GroupValue: Int] {
                indices.reduce(into: [:]) { $0[all[$1], default: 0] += 1 }
            }
            let status: Status = frequencies(source) == frequencies(local) ? .identical : .conflict
            for index in source { statuses[index] = status }
        }
        items = zip(backup.groups, statuses).map { Item(group: $0, status: $1) }
    }
}

private nonisolated enum RecordID: Hashable {
    case workout(UUID), piece(UUID)
}

nonisolated struct GroupValue: Hashable {
    struct WorkoutValue: Hashable {
        let id: UUID
        let startDate, dayKey: WorkoutBackup.Binary64
        let totalMeters: Int
        let sessionElapsedMs: Int64?
        // Swift String equality folds canonically equivalent Unicode spellings.
        let title, notes: Data
    }

    let workout: WorkoutValue?
    let pieces: [WorkoutBackup.Piece: Int]

    init(_ group: BackupGroup, in archive: WorkoutBackup) {
        workout = group.workout.map {
            let w = archive.workouts[$0]
            return WorkoutValue(id: w.id, startDate: w.startDate, dayKey: w.dayKey,
                                totalMeters: w.totalMeters, sessionElapsedMs: w.sessionElapsedMs.value,
                                title: Data(w.title.utf8), notes: Data(w.notes.utf8))
        }
        pieces = group.pieces.reduce(into: [:]) { $0[archive.pieces[$1], default: 0] += 1 }
    }

    fileprivate var ids: [RecordID] {
        var ids = pieces.keys.map { RecordID.piece($0.id) }
        if let workout { ids.append(.workout(workout.id)) }
        return ids
    }
}
