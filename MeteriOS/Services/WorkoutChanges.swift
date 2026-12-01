import Foundation
import Observation
import SwiftData

@MainActor
final class WorkoutEditSession: Identifiable {
    let id = UUID()
    let original: StoredWorkout
    private var baseline: StoredWorkout
    private var saving = false
    private var finished = false
    private var attempt: (author: String, result: WorkoutRecord)?
    nonisolated deinit {}

    init(selecting target: WorkoutRowID, in main: ModelContext) throws {
        original = StoredWorkout(try WorkoutChangeStore(main).selected(target))
        baseline = original
    }

    @discardableResult
    func save(_ draft: WorkoutDraft, in main: ModelContext,
              commit: (ModelContext) throws -> Void = { try $0.save() }) throws -> Bool {
        guard !saving, !finished else { return false }
        saving = true
        defer { saving = false }
        let desired = try draft.edited(original.record)
        let store = try WorkoutChangeStore(main)
        let workout = try store.selected(original.target)
        let current = StoredWorkout(workout)

        if let attempt, try store.committed(attempt.author) {
            // A throwing save may already have committed. Verify that exact operation
            // and physical identities before acknowledging it or applying later edits.
            let rows = Dictionary(uniqueKeysWithValues: zip(current.record.pieces.map(\.id), current.pieceRows))
            guard current.record == attempt.result else { throw WorkoutChangeError.alreadyCommitted }
            for (piece, row) in zip(baseline.record.pieces, baseline.pieceRows) {
                if let retained = rows[piece.id] {
                    guard retained == row else { throw WorkoutChangeError.stale }
                } else {
                    try store.requireMissingPieces([piece.id])
                }
            }
            baseline = current
        } else {
            guard current == baseline else { throw WorkoutChangeError.stale }
        }
        if current.record != desired {
            let before = Dictionary(uniqueKeysWithValues: workout.pieces.map { ($0.id, $0) })
            try store.requireMissingPieces(desired.pieces.map(\.id).filter { before[$0] == nil })

            if !WorkoutRecord.equalDate(workout.startDate, desired.startDate) { workout.startDate = desired.startDate }
            if !WorkoutRecord.equalDate(workout.dayKey, desired.dayKey) { workout.dayKey = desired.dayKey }
            if !workout.title.utf8.elementsEqual(desired.title.utf8) { workout.title = desired.title }
            if workout.totalMeters != desired.total { workout.totalMeters = desired.total }
            if workout.sessionElapsedMs != desired.sessionElapsedMs { workout.sessionElapsedMs = desired.sessionElapsedMs }
            if !workout.notes.utf8.elementsEqual(desired.notes.utf8) { workout.notes = desired.notes }

            let keep = Set(desired.pieces.map(\.id))
            let removed = before.values.filter { !keep.contains($0.id) }
            if !removed.isEmpty {
                workout.pieces.removeAll { !keep.contains($0.id) }
                for piece in removed { store.context.delete(piece) }
            }
            for piece in desired.pieces {
                if let retained = before[piece.id] {
                    piece.patch(retained)
                } else {
                    workout.pieces.append(piece.makePiece())
                }
            }

            let author = "Meter.Edit.\(UUID())"
            attempt = (author, desired)
            try store.save(author: author, using: commit)
        }
        finished = true
        return true
    }
}

struct WorkoutDeletion: Identifiable {
    let id = UUID()
    let source: StoredWorkout
    var health: DeletionExport? = nil
    fileprivate var sequence = 0

    var label: String {
        let w = source.record
        let distance = Formatters.meters(w.total)
        return [w.title.isEmpty ? nil : w.title, distance, Formatters.shortDate(w.startDate)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var deleteAuthor: String { "Meter.Delete.\(id)" }
    var undoAuthor: String { "Meter.Undo.\(id)" }
}

/// Owned by one window's RootView. The only durable effects are confirmed store operations.
@MainActor @Observable
final class WorkoutDeletions {
    private(set) var stack: [WorkoutDeletion] = []
    private(set) var pending: [WorkoutDeletion] = []
    private var busy = false
    private var nextSequence = 0
    private var uncertainUndos: Set<UUID> = []
    nonisolated deinit {}

    @discardableResult
    func delete(_ target: WorkoutRowID, visible: [ErgWorkout], in main: ModelContext,
                health: DeletionExport? = nil, commit: (ModelContext) throws -> Void = { try $0.save() }) throws -> Bool {
        guard !busy, !stack.contains(where: { $0.source.target == target }) else { return false }
        let matches = visible.filter { $0.modelContext != nil && !$0.isDeleted && WorkoutRowID($0) == target }
        guard matches.count == 1, let row = matches.first else { return false }
        if let earlier = pending.first(where: { $0.source.target == target }) {
            return try performDelete(earlier, retry: true, in: main, commit: commit)
        }
        return try performDelete(WorkoutDeletion(source: StoredWorkout(row), health: health), retry: false, in: main, commit: commit)
    }

    @discardableResult
    func retryDelete(_ id: UUID, in main: ModelContext,
                     commit: (ModelContext) throws -> Void = { try $0.save() }) throws -> Bool {
        guard !busy, let token = pending.first(where: { $0.id == id }) else { return false }
        try token.health?.exports.acquire(token.source.record.id)
        defer { token.health?.exports.release(token.source.record.id) }
        return try performDelete(token, retry: true, in: main, commit: commit)
    }

    private func performDelete(_ token: WorkoutDeletion, retry: Bool, in main: ModelContext,
                               commit: (ModelContext) throws -> Void) throws -> Bool {
        busy = true
        defer { busy = false }
        var token = token
        let store = try WorkoutChangeStore(main)
        let source = token.source
        if retry, try store.committed(token.deleteAuthor) {
            guard store.workouts[source.record.id] == nil else { throw WorkoutChangeError.alreadyCommitted }
            try store.requireMissingPieces(source.record.pieces.map(\.id))
        } else {
            let workout = try store.selected(source.target)
            guard StoredWorkout(workout) == source else { throw WorkoutChangeError.stale }
            nextSequence += 1
            token.sequence = nextSequence
            try token.health?.stageDelete()
            store.context.delete(workout)
            do { try store.save(author: token.deleteAuthor, using: commit) }
            catch {
                pending.removeAll { $0.id == token.id }
                pending.insert(token, at: 0)
                if (try? WorkoutChangeStore(main).committed(token.deleteAuthor)) == false { try token.health?.rollbackDelete() }
                throw error
            }
        }
        publish(token)
        token.health?.deliver(in: main.container)
        return true
    }

    private func publish(_ token: WorkoutDeletion) {
        pending.removeAll { $0.id == token.id }
        stack.insert(token, at: stack.firstIndex { $0.sequence < token.sequence } ?? stack.endIndex)
    }

    func dismissFailedDelete(_ id: UUID, in main: ModelContext) throws {
        guard !busy, let token = pending.first(where: { $0.id == id }) else { return }
        let store = try WorkoutChangeStore(main)
        if try store.committed(token.deleteAuthor) {
            publish(token)
            token.health?.deliver(in: main.container)
        } else {
            pending.removeAll { $0.id == id }
        }
    }

    @discardableResult
    func undo(_ id: UUID, in main: ModelContext,
              commit: (ModelContext) throws -> Void = { try $0.save() }) throws -> Bool {
        guard !busy, let token = stack.first(where: { $0.id == id }) else { return false }
        busy = true
        defer { busy = false }
        let store = try WorkoutChangeStore(main)
        let expected = token.source.record
        try token.health?.exports.acquire(expected.id)
        defer { token.health?.exports.release(expected.id) }
        if let existing = try store.exclusiveWorkout(expected.id) {
            guard StoredWorkout(existing).record == expected else { throw WorkoutChangeError.conflict }
            try token.health?.stageUndo(day: expected.dayKey, retry: uncertainUndos.contains(id))
        } else {
            if uncertainUndos.contains(id), try store.committed(token.undoAuthor) {
                // Another operation deleted the restored graph after our commit.
                throw WorkoutChangeError.alreadyCommitted
            }
            try store.requireMissingPieces(expected.pieces.map(\.id))
            let previous = try token.health?.stageUndo(day: expected.dayKey, retry: uncertainUndos.contains(id))
            store.context.insert(expected.makeWorkout())
            do { try store.save(author: token.undoAuthor, using: commit) }
            catch {
                uncertainUndos.insert(id)
                if let previous, (try? WorkoutChangeStore(main).committed(token.undoAuthor)) == false {
                    try token.health?.rollbackUndo(to: previous)
                }
                throw error
            }
        }
        token.health?.deliver(in: main.container)
        uncertainUndos.remove(id)
        stack.removeAll { $0.id == id }
        return true
    }
}
