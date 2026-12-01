import Foundation
import SwiftData

/// Health's journal accompanies the scene's complete local deletion token.
@MainActor
struct DeletionExport {
    let exports: HealthExports
    let id: UUID
    let original: ExportEntry
    let staged: ExportEntry
    let restoreHealth: HealthPayload?

    func stageDelete() throws {
        guard original != staged else { return }
        let current = try exports.journal.read().entries[id] ?? ExportEntry()
        var rolledBack = original
        rolledBack.revision = staged.revision
        guard current == original || current == staged || current == rolledBack else {
            throw ExportFailure("This row’s Health export changed. Review the deletion again.")
        }
        if current != staged { try exports.journal.set(staged, for: id) }
    }

    func rollbackDelete() throws {
        guard original != staged, try exports.journal.read().entries[id] == staged else { return }
        var recovered = original
        recovered.revision = staged.revision
        try exports.journal.set(recovered, for: id)
    }

    @discardableResult
    func stageUndo(day: Date, retry: Bool) throws -> ExportEntry? {
        guard let value = restoreHealth else { return nil }
        let original = try exports.journal.read().entries[id] ?? ExportEntry()
        let revision = try exports.nextRevision(staged.revision, 0)
        if retry, original.revision == revision {
            if original.pending?.action == .save, original.pending?.payload == value { return nil }
            if original.pending == nil, !original.removed, original.receiptRevision == revision,
               original.receipt == value { return nil }
            // A definite local failure released the intent and reserved this revision.
            guard original.removed || original.pending == staged.pending else {
                throw ExportFailure("This row’s Health export changed. Undo needs review.")
            }
        } else if original.revision != staged.revision {
            throw ExportFailure("This row’s Health export changed. Undo needs review.")
        }
        var entry = original
        entry.revision = revision
        entry.logDay = day
        entry.removalSnapshot = nil
        entry.pending = ExportIntent(action: .save, payload: value, revision: revision, automatic: false)
        try exports.journal.set(entry, for: id)
        return original
    }

    func rollbackUndo(to original: ExportEntry) throws {
        guard let current = try exports.journal.read().entries[id], current.pending?.action == .save,
              current.pending?.payload == restoreHealth,
              current.revision == (try exports.nextRevision(staged.revision, 0)) else { return }
        var recovered = original
        recovered.revision = current.revision
        try exports.journal.set(recovered, for: id)
    }

    func deliver(in container: ModelContainer) {
        guard restoreHealth != nil else { return }
        Task {
            do { try await exports.resume(id, in: container, ask: true, explicit: true) }
            catch { exports.message = "Meter’s local change is saved. \(error.localizedDescription)" }
        }
    }
}

extension HealthExports {
    func delete(_ source: StoredWorkout, both: Bool, using scene: WorkoutDeletions, in main: ModelContext,
                visibleRows: () throws -> [ErgWorkout]) async throws -> WorkoutDeletion? {
        let visible = ExportRow(try WorkoutChangeStore(main).selected(source.target))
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
        if both, let exported {
            let rev = try nextRevision(entry.revision, remoteRevision)
            entry.pending = ExportIntent(action: .remove, payload: exported, revision: rev, automatic: false)
            entry.revision = rev
            entry.removalSnapshot = removalSnapshot
        } else { entry.pending = nil; entry.removalSnapshot = nil }
        let change = DeletionExport(exports: self, id: visible.id, original: old, staged: entry,
                                    restoreHealth: both ? exported : nil)
        let current = try visibleRows()
        guard current.contains(where: { WorkoutRowID($0) == source.target && StoredWorkout($0) == source }) else { return nil }
        guard try scene.delete(source.target, visible: current, in: main, health: change) else { return nil }
        return scene.stack.first { $0.source == source }
    }
}
