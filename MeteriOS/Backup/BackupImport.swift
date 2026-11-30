import Foundation
import SwiftData

nonisolated enum ImportError: LocalizedError {
    case wrongFormat, unsupportedVersion(Int), invalidLink, multipleOwners, unreadableFile

    var errorDescription: String? {
        switch self {
        case .wrongFormat: "Choose a Meter workout backup JSON file."
        case .unsupportedVersion(let version): "This version of Meter cannot read backup version \(version)."
        case .invalidLink: "A workout contains an invalid piece reference."
        case .multipleOwners: "A piece is linked more than once. Each stored piece can belong to one workout."
        case .unreadableFile: "Files could not provide the selected backup."
        }
    }
}

nonisolated struct ImportBackup: Sendable {
    let archive: WorkoutBackup
    let groups: [BackupGroup]

    init(data: Data) throws {
        struct Header: Decodable { let format: String; let version: Int }
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: data)
        guard header.format == WorkoutBackup.formatName else { throw ImportError.wrongFormat }
        guard header.version == 1 else { throw ImportError.unsupportedVersion(header.version) }
        archive = try decoder.decode(WorkoutBackup.self, from: data)
        groups = try BackupGroup.groups(in: archive)
    }

    static func read(_ url: URL) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var contents: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { file in
            contents = Result { try Data(contentsOf: file) }
        }
        if let coordinationError { throw coordinationError }
        guard let contents else { throw ImportError.unreadableFile }
        return try Self(data: contents.get())
    }
}

/// The reviewed store has a single owner column on ErgPiece. An unowned piece
/// is its own group. Reject impossible ownership before considering any insert.
nonisolated struct BackupGroup: Equatable, Sendable {
    let workout: Int?
    let pieces: [Int]

    static func groups(in archive: WorkoutBackup) throws -> [Self] {
        var linked = Set<Int>()
        var groups = [Self]()
        for (index, workout) in archive.workouts.enumerated() {
            for ref in workout.pieces {
                guard archive.pieces.indices.contains(ref) else { throw ImportError.invalidLink }
                guard linked.insert(ref).inserted else { throw ImportError.multipleOwners }
            }
            groups.append(Self(workout: index, pieces: workout.pieces))
        }
        for ref in archive.pieces.indices where !linked.contains(ref) {
            groups.append(Self(workout: nil, pieces: [ref]))
        }
        return groups
    }
}

extension BackupStore {
    static func preview(_ backup: ImportBackup, for writer: ModelContext) throws -> RestorePlan {
        try RestorePlan(backup: backup, existing: snapshot(for: writer))
    }

    enum Confirmation {
        case reviewAgain(RestorePlan)
        case completed
    }

    /// All app writers run on the main actor. Recheck and save synchronously
    /// so an Add, delete or another confirmation cannot interleave with this batch.
    static func confirm(_ backup: ImportBackup, plan: RestorePlan, for writer: ModelContext) throws -> Confirmation {
        let context = try freshContext(for: writer)
        let current = try RestorePlan(backup: backup, existing: read(from: context))
        guard current == plan else { return .reviewAgain(current) }
        let insertions = current.items.filter { $0.status == .new }
        guard !insertions.isEmpty else { return .completed }

        for item in insertions {
            let pieces = item.group.pieces.map { index in
                let stored = backup.archive.pieces[index]
                let piece = ErgPiece(orderIndex: stored.orderIndex, reps: stored.reps, metersPerRep: stored.metersPerRep,
                                     restSeconds: stored.restSeconds.value, avgSplitSecPer500: stored.avgSplitSecPer500.value?.value)
                piece.id = stored.id
                piece.reps = stored.reps
                context.insert(piece)
                return piece
            }
            if let index = item.group.workout {
                let stored = backup.archive.workouts[index]
                let workout = ErgWorkout(startDate: Date(timeIntervalSinceReferenceDate: 0), title: stored.title,
                                         totalMeters: stored.totalMeters, notes: stored.notes, pieces: pieces)
                workout.id = stored.id
                workout.startDate = stored.startDate.date
                workout.dayKey = stored.dayKey.date
                context.insert(workout)
            }
        }
        // The default on-disk store commits one SQLite transaction. This private,
        // non-autosaving context falls out of scope (including on a thrown save).
        try context.save()
        return .completed
    }
}
