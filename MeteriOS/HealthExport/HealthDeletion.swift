import Foundation
import SwiftData

struct DeletedRow {
    struct Piece: Equatable {
        let id: UUID
        let order, reps, meters: Int
        let rest: Int?
        let splitBits: UInt64?
        init(_ p: ErgPiece) {
            id = p.id; order = p.orderIndex; reps = p.reps; meters = p.metersPerRep
            rest = p.restSeconds; splitBits = p.avgSplitSecPer500?.bitPattern
        }
        func model() -> ErgPiece {
            let p = ErgPiece(orderIndex: order, reps: reps, metersPerRep: meters, restSeconds: rest,
                             avgSplitSecPer500: splitBits.map(Double.init(bitPattern:)))
            p.id = id
            p.reps = reps
            return p
        }
    }
    let id: UUID
    let start, day: Date
    let title, notes: String
    let meters: Int
    let pieces: [Piece]
    init(_ row: ErgWorkout) {
        id = row.id; start = row.startDate; day = row.dayKey; title = row.title
        notes = row.notes; meters = row.totalMeters
        pieces = row.pieces.map { Piece($0) }.sorted { $0.id < $1.id }
    }
    func matches(_ row: ErgWorkout) -> Bool {
        let other = DeletedRow(row)
        return id == other.id && start == other.start && day == other.day && title.utf8.elementsEqual(other.title.utf8)
            && notes.utf8.elementsEqual(other.notes.utf8) && meters == other.meters && pieces == other.pieces
    }
    func model() -> ErgWorkout {
        let row = ErgWorkout(startDate: start, title: title, totalMeters: meters, notes: notes, pieces: pieces.map { $0.model() })
        row.id = id
        row.dayKey = day
        return row
    }
}

struct ExportDeletion: Identifiable {
    let id = UUID()
    let row: DeletedRow
    let restoreHealth: HealthPayload?
}

extension HealthExports {
    private func localWriter(_ container: ModelContainer) -> ModelContext {
        let writer = ModelContext(container)
        writer.autosaveEnabled = false
        return writer
    }

    func delete(_ visible: ExportRow, both: Bool, in container: ModelContainer) async throws -> ExportDeletion {
        try acquire(visible.id)
        defer { release(visible.id) }
        var entry = try journal.read().entries[visible.id] ?? ExportEntry()
        let old = entry
        var exported = entry.removed ? nil : entry.pending?.payload ?? entry.receipt
        var remoteRevision = 0
        var removalSnapshot: OwnHealth?
        if both {
            // Recover a receipt from our own source after a local restore. A
            // previously removed Health sample must stay removed through Undo.
            if exported == nil || health.distanceGrant == .allowed {
                try await health.authorize(workout: false)
                let own = try await health.own(visible.id, includeWorkout: health.workoutGrant == .allowed)
                removalSnapshot = own
                remoteRevision = own.highest
                if let actual = own.distance?.payload { exported = actual }
                else if let workout = own.workout {
                    exported = HealthPayload(meters: visible.meters, span: workout.span)
                } else if entry.pending == nil, exported?.span.kind != .workout || health.workoutGrant == .allowed {
                    exported = nil
                }
            }
        }
        let writer = localWriter(container)
        let all = try writer.fetch(FetchDescriptor<ErgWorkout>())
        let matches = all.filter { $0.id == visible.id }
        guard matches.count == 1, let target = matches.first, ExportRow(target) == visible else { throw ExportFailure("The visible row changed or its UUID is ambiguous.") }
        let keys = Set(target.pieces.map(\.persistentModelID))
        guard !all.contains(where: { $0.persistentModelID != target.persistentModelID && $0.pieces.contains { keys.contains($0.persistentModelID) } }) else {
            throw ExportFailure("A piece also belongs to another workout.")
        }
        let captured = DeletedRow(target)
        guard Set(captured.pieces.map(\.id)).count == captured.pieces.count else { throw ExportFailure("The row contains ambiguous piece IDs.") }
        if both, let exported {
            let rev = try nextRevision(entry.revision, remoteRevision)
            entry.pending = ExportIntent(action: .remove, payload: exported, revision: rev, automatic: false)
            entry.revision = rev
            entry.removalSnapshot = removalSnapshot
        } else { entry.pending = nil; entry.removalSnapshot = nil }
        if old != entry { try journal.set(entry, for: visible.id) }
        writer.delete(target)
        do { try writer.save() }
        catch {
            if try ExportRow.all(container).contains(where: { $0.key == visible.key }) {
                if old != entry {
                    var recovered = old
                    recovered.revision = entry.revision
                    try journal.set(recovered, for: visible.id)
                }
                throw error
            }
        }
        if both, entry.pending != nil { scheduleRemovalOrRestore(visible.id, in: container) }
        return ExportDeletion(row: captured, restoreHealth: both ? exported : nil)
    }

    func undo(_ token: ExportDeletion, in container: ModelContainer) throws {
        let row = token.row
        try acquire(row.id)
        defer { release(row.id) }
        let writer = localWriter(container)
        let matches = try writer.fetch(FetchDescriptor<ErgWorkout>()).filter { $0.id == row.id }
        let pieceIDs = Set(row.pieces.map(\.id))
        let occupied = try writer.fetch(FetchDescriptor<ErgPiece>()).filter { pieceIDs.contains($0.id) }
        if !matches.isEmpty {
            guard matches.count == 1, row.matches(matches[0]), occupied.count == row.pieces.count else { throw ExportFailure("A restored row conflicts with this Undo.") }
        } else if !occupied.isEmpty { throw ExportFailure("Some piece IDs already exist. Undo is pending.") }

        if let value = token.restoreHealth {
            var e = try journal.read().entries[row.id] ?? ExportEntry()
            if e.pending?.action != .save || e.pending?.payload != value {
                let rev = try nextRevision(e.revision, 0)
                e.revision = rev; e.logDay = row.day
                e.removalSnapshot = nil
                e.pending = ExportIntent(action: .save, payload: value, revision: rev, automatic: false)
                try journal.set(e, for: row.id)
            }
        }
        if matches.isEmpty {
            writer.insert(row.model())
            try writer.save()
        }
        if token.restoreHealth != nil { scheduleRemovalOrRestore(row.id, in: container) }
    }

    private func scheduleRemovalOrRestore(_ id: UUID, in container: ModelContainer) {
        Task {
            do { try await resume(id, in: container, ask: true, explicit: true) }
            catch { message = "Meter’s local change is saved. \(error.localizedDescription)" }
        }
    }
}
