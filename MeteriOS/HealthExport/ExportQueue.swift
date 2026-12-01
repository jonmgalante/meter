import Foundation
import SwiftData

extension HealthExports {
    // Persist the agreed intent before local Save. Delivery always re-fetches a
    // unique, committed row in a fresh context before making a Health write.
    func stageNew(id: UUID, day: Date, meters: Int, span: HealthSpan) throws {
        guard automatic else { return }
        var entry = try journal.read().entries[id] ?? ExportEntry()
        let value = HealthPayload(meters: meters, span: span)
        if entry.pending?.action == .save, entry.pending?.automatic == true, entry.pending?.payload == value, entry.logDay == day { return }
        guard entry.receipt == nil, !entry.removed, entry.pending == nil else { throw ExportFailure("This UUID already has an export history. Review it in Workouts.") }
        let revision = try nextRevision(entry.revision, 0)
        entry.pending = ExportIntent(action: .save, payload: value, revision: revision, automatic: true)
        entry.revision = revision
        entry.logDay = day
        try journal.set(entry, for: id)
    }

    func resume(_ id: UUID, in container: ModelContainer, ask: Bool = false, explicit: Bool = false) async throws {
        try acquire(id)
        defer { release(id) }
        guard let entry = try journal.read().entries[id], let intent = entry.pending else { return }
        guard !intent.automatic || automatic || explicit else { return }
        let local: ExportRow?
        if intent.action == .save {
            let row = try live(id, in: container)
            guard row.meters == intent.payload.meters, row.day == entry.logDay else {
                throw ExportFailure("The local row changed. Review the export before retrying.")
            }
            local = row
        } else {
            guard !(try ExportRow.all(container)).contains(where: { $0.id == id }) else {
                throw ExportFailure("The row exists in Meter. Review the deletion before removing Health data.")
            }
            local = nil
        }
        let workout = intent.payload.span.kind == .workout
        if ask { try await health.authorize(workout: workout) }
        guard health.distanceGrant == .allowed, !workout || health.workoutGrant == .allowed else {
            throw ExportFailure("Export pending. Check Meter’s sharing permissions in Health.")
        }
        let remote = try await health.own(id, includeWorkout: health.workoutGrant == .allowed)
        if intent.action == .remove {
            guard !(try ExportRow.all(container)).contains(where: { $0.id == id }),
                  remote.highest <= intent.revision,
                  remote.workout == nil || workout, remote.distance?.payload.span.kind != .workout || workout else {
                throw ExportFailure("Removal pending. The local row or Health export changed.")
            }
            if let distance = remote.distance {
                if let seen = entry.removalSnapshot?.distance {
                    guard seen == distance else { throw ExportFailure("The Health distance changed. Review the removal again.") }
                } else if distance.payload != intent.payload {
                    throw ExportFailure("The Health distance differs from the receipt. Removal is pending.")
                }
            }
            if let w = remote.workout {
                guard w.span == intent.payload.span,
                      w.linked.allSatisfy({ $0 == remote.distance?.id || $0 == entry.removalSnapshot?.distance?.id }),
                      entry.removalSnapshot?.workout.map({ $0.id == w.id && $0.revision == w.revision }) ?? true else {
                    throw ExportFailure("The workout or its linked distance changed. Removal is pending.")
                }
            }
            if remote.distance != nil || remote.workout != nil { try await health.remove(id, workout: workout) }
            let check = try await health.own(id, includeWorkout: workout)
            guard check.distance == nil && check.workout == nil else { throw ExportFailure("Health removal is pending verification.") }
            var done = entry
            done.pending = nil
            done.removed = true
            done.removalSnapshot = nil
            try journal.set(done, for: id)
        } else if let row = local {
            try await perform(row: row, intent: intent, remote: remote, in: container, explicitly: explicit)
        }
    }

    func resumePending(in container: ModelContainer, explicit: Bool = false) async {
        do {
            let entries = try journal.read().entries
            var failures: [String] = []
            for (id, entry) in entries where entry.pending != nil && !busy.contains(id) {
                // A historical Save is retried on explicit confirmation. A
                // previously confirmed removal can finish after interruption.
                if !explicit, entry.pending?.automatic == false, entry.pending?.action == .save { continue }
                do { try await resume(id, in: container, ask: explicit, explicit: explicit) }
                catch { failures.append("\(id.uuidString.prefix(8)): \(error.localizedDescription)") }
            }
            if !failures.isEmpty { message = failures.joined(separator: "\n") }
        } catch { message = error.localizedDescription }
    }

    func prepareNew(_ row: NewWorkout, timing: HealthSpan?) -> ExportIntent? {
        guard automatic else { return nil }
        do {
            let span = try timing ?? .noon(on: row.day, in: .current)
            try stageNew(id: row.id, day: row.day, meters: row.total, span: span)
            return try journal.read().entries[row.id]?.pending
        } catch {
            message = "Apple Health needs review. \(error.localizedDescription)"
            return nil
        }
    }

    func cancelNew(_ id: UUID, intent: ExportIntent) {
        do {
            if var entry = try journal.read().entries[id], entry.pending == intent {
                entry.pending = nil
                try journal.set(entry, for: id)
            }
        } catch { message = error.localizedDescription }
    }

    func deliverNew(_ id: UUID, in container: ModelContainer) {
        guard automatic else { return }
        Task {
            do { try await resume(id, in: container, ask: true) }
            catch { message = "Workout saved in Meter. \(error.localizedDescription)" }
        }
    }
}
