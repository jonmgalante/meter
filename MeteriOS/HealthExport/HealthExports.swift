import Foundation
import Observation
import SwiftData

enum ExportStatus: String, CaseIterable {
    case add = "To add", update = "To update", same = "Already exported", removed = "Removed in Health"
    case pending = "Pending", blocked = "Blocked", ambiguous = "Ambiguous"
}

struct ExportPreview: Identifiable {
    let row: ExportRow
    let status: ExportStatus
    let detail: String
    let value: HealthPayload?
    let remote: OwnHealth?
    var needsReceipt = false
    var id: PersistentIdentifier { row.key }
    var canExport: Bool { value != nil && (needsReceipt || [.add, .update, .removed, .pending].contains(status)) }
}

@MainActor @Observable final class HealthExports {
    static let shared = HealthExports(health: AppleRowStore(), journal: ExportJournal())
    let health: RowHealthStore
    let journal: ExportJournal
    private(set) var busy: Set<UUID> = []
    private(set) var automatic = false
    var message: String?

    init(health: RowHealthStore, journal: ExportJournal) {
        self.health = health
        self.journal = journal
        do { automatic = try journal.read().automatic } catch { message = error.localizedDescription }
    }

    func setAutomatic(_ enabled: Bool) async throws {
        if enabled { try await health.authorize(workout: false) }
        try journal.update { $0.automatic = enabled }
        automatic = enabled
    }

    func preview(_ rows: [ExportRow], from first: Date, through last: Date, zone: TimeZone,
                 overrides: [UUID: HealthSpan] = [:], now: Date = Date()) async throws -> [ExportPreview] {
        let saved = try journal.read()
        let groups = Dictionary(grouping: rows, by: \.id)
        let cal = HealthSpan.calendar(zone)
        var result: [ExportPreview] = []
        for row in rows.sorted(by: { $0.day == $1.day ? $0.key < $1.key : $0.day > $1.day }) {
            // Use the original confirmed log zone for a previously exported row.
            // The pickers express civil days. Compare Y/M/D, independent of offsets.
            let entry = saved.entries[row.id] ?? ExportEntry()
            let recordedZone = (entry.pending?.payload ?? entry.receipt).flatMap { TimeZone(identifier: $0.span.zone) }
            let day = HealthSpan.calendar(recordedZone ?? zone).dateComponents([.year, .month, .day], from: row.day)
            guard let rangeDay = cal.date(from: day), rangeDay >= cal.startOfDay(for: first),
                  rangeDay <= cal.startOfDay(for: last) else { continue }
            if groups[row.id]?.count != 1 {
                result.append(.init(row: row, status: .ambiguous, detail: "More than one local row owns this UUID.", value: nil, remote: nil))
            } else {
                result.append(await inspect(row, entry: entry, zone: zone, override: overrides[row.id], now: now))
            }
        }
        return result
    }

    func inspect(_ row: ExportRow, entry: ExportEntry, zone: TimeZone, override: HealthSpan?, now: Date) async -> ExportPreview {
        func item(_ status: ExportStatus, _ detail: String, _ value: HealthPayload? = nil, _ state: OwnHealth? = nil) -> ExportPreview {
            .init(row: row, status: status, detail: detail, value: value, remote: state)
        }
        do {
            guard health.available else { return item(.blocked, "Apple Health export requires an iPhone with Health available.") }
            guard health.distanceGrant != .denied else { return item(.blocked, "Allow Meter to write Rowing Distance on this iPhone.") }
            if entry.pending?.action == .remove { return item(.blocked, "An explicit removal is pending. Review the deletion first.") }
            let remote = health.distanceGrant == .allowed ? try await health.own(row.id, includeWorkout: health.workoutGrant == .allowed) : nil
            let previous = entry.pending?.payload ?? entry.receipt ?? remote?.distance?.payload
            let span: HealthSpan
            if override == nil, row.start != row.day, previous == nil || previous?.span.kind == .noon {
                return item(.blocked, "This row includes a stored time. Confirm the actual time or interval.")
            }
            if let override { span = override }
            else if let old = previous {
                let originalZone = TimeZone(identifier: old.span.zone) ?? zone
                let sameDay = entry.logDay.map { $0 == row.day } ?? HealthSpan.calendar(originalZone).isDate(row.day, inSameDayAs: old.span.end)
                if sameDay { span = old.span }
                else if old.span.kind == .noon { span = try .noon(on: row.day, in: originalZone) }
                else { return item(.blocked, "The local log date changed. Confirm the actual time again.") }
            } else { span = try .noon(on: row.day, in: zone) }
            let value = HealthPayload(meters: row.meters, span: span)
            try health.validate(value, now: now)
            if span.kind == .workout && health.workoutGrant == .denied { return item(.blocked, "Workouts sharing is off. You can choose distance alone for a new export.") }
            if previous?.span.kind == .workout && span.kind != .workout { return item(.blocked, "This export includes a workout. Confirm its whole-session time to update it.") }
            if entry.pending != nil { return item(.pending, "Verify or retry the saved intent.", value, remote) }
            if let remote, remote.matches(value) {
                let needsReceipt = entry.receipt != value || entry.receiptRevision != remote.distance?.revision
                    || entry.logDay != row.day || entry.removed
                let detail = needsReceipt ? "Already in Health. Confirm to keep its receipt on this device." : "Verified in Health."
                return ExportPreview(row: row, status: .same, detail: detail, value: value, remote: remote, needsReceipt: needsReceipt)
            }
            if let remote, entry.receipt != nil, remote.distance == nil || (entry.receipt?.span.kind == .workout && remote.workout == nil && health.workoutGrant == .allowed) {
                return item(.removed, "Restore only if you want Meter to replace the missing Health entry.", value, remote)
            }
            if entry.removed { return item(.removed, "Explicit export will restore this row in Health.", value, remote) }
            if remote?.distance != nil || remote?.workout != nil || entry.receipt != nil {
                let previousMeters = remote?.distance?.payload.meters ?? entry.receipt?.meters
                let detail = previousMeters.map { "Previously \($0) m. Updated session total \(value.meters) m." } ?? "Replace Meter’s previous export."
                return item(.update, detail, value, remote)
            }
            return item(.add, health.distanceGrant == .ask ? "Sharing permission required at export." : "Ready to add.", value, remote)
        } catch { return item(.blocked, error.localizedDescription) }
    }

    func acquire(_ id: UUID) throws {
        guard busy.insert(id).inserted else { throw ExportFailure("This row has an export in progress.") }
    }
    func release(_ id: UUID) { busy.remove(id) }

    func nextRevision(_ local: Int, _ remote: Int) throws -> Int {
        let n = max(local, remote)
        guard n < Int.max else { throw ExportFailure("No further sync revision is representable.") }
        return n + 1
    }

    func live(_ id: UUID, in container: ModelContainer) throws -> ExportRow {
        let matches = try ExportRow.all(container).filter { $0.id == id }
        guard matches.count == 1 else { throw ExportFailure("The row is missing or its UUID is ambiguous. Refresh the preview.") }
        return matches[0]
    }

    func export(_ preview: ExportPreview, in container: ModelContainer) async throws {
        let row = preview.row
        guard preview.canExport, let value = preview.value else { throw ExportFailure("Refresh the export preview.") }
        try acquire(row.id)
        defer { release(row.id) }
        try await health.authorize(workout: value.span.kind == .workout)
        let remote = try await health.own(row.id, includeWorkout: health.workoutGrant == .allowed)
        guard try live(row.id, in: container) == row else { throw ExportFailure("This row changed. Review it again.") }
        if let expected = preview.remote, remote != expected { throw ExportFailure("Health changed since preview. Review the row again.") }
        if preview.remote == nil, remote.distance != nil || remote.workout != nil {
            throw ExportFailure("An earlier export was found. Review its values before updating.")
        }
        var entry = try journal.read().entries[row.id] ?? ExportEntry()
        if preview.needsReceipt, remote.matches(value), let distance = remote.distance {
            entry.revision = max(entry.revision, remote.highest)
            entry.receiptRevision = distance.revision
            entry.receipt = value
            entry.logDay = row.day
            entry.removed = false
            try journal.set(entry, for: row.id)
            return
        }
        if let pending = entry.pending, pending.payload == value, pending.action == .save, remote.highest <= pending.revision {
            // Explicit Retry can resume an automatic operation while the setting is off.
            try await perform(row: row, intent: pending, remote: remote, in: container, explicitly: true)
            return
        }
        guard remote.distance?.payload.span.kind != .workout || value.span.kind == .workout else {
            throw ExportFailure("This distance belongs to a workout. Review the original interval.")
        }
        let version = try nextRevision(entry.revision, remote.highest)
        let intent = ExportIntent(action: .save, payload: value, revision: version, automatic: false)
        entry.revision = version
        entry.logDay = row.day
        entry.pending = intent
        try journal.set(entry, for: row.id)
        try await perform(row: row, intent: intent, remote: remote, in: container, explicitly: true)
    }

    func perform(row: ExportRow, intent: ExportIntent, remote: OwnHealth, in container: ModelContainer, explicitly: Bool) async throws {
        guard intent.action == .save, (explicitly || !intent.automatic || automatic),
              let current = try journal.read().entries[row.id], current.pending == intent,
              try live(row.id, in: container) == row, current.logDay == row.day, row.meters == intent.payload.meters else {
            throw ExportFailure("The local row or export setting changed. Review the pending export.")
        }
        let value = intent.payload
        try health.validate(value, now: Date())
        guard health.distanceGrant == .allowed, value.span.kind != .workout || health.workoutGrant == .allowed else {
            throw ExportFailure("Required Health sharing is off. The local row is saved.")
        }
        if !remote.matches(value, revision: intent.revision) {
            if !explicitly, current.attemptedRevision == intent.revision {
                throw ExportFailure("A previous Health write has an uncertain result. Review and retry it explicitly.")
            }
            guard remote.highest <= intent.revision,
                  remote.workout?.revision != intent.revision,
                  remote.distance?.revision != intent.revision || remote.distance?.payload == value else {
                throw ExportFailure("Health has a different result for this revision. Verification is pending.")
            }
            var sending = current
            sending.attemptedRevision = intent.revision
            try journal.set(sending, for: row.id)
            try await health.write(row.id, intent: intent)
        }
        let check = try await health.own(row.id, includeWorkout: health.workoutGrant == .allowed)
        guard check.matches(value, revision: intent.revision) else {
            throw ExportFailure("Health hasn’t confirmed the exact meters, revision and association. The export remains pending.")
        }
        var done = current
        done.receipt = value
        done.receiptRevision = intent.revision
        done.removed = false
        done.pending = nil
        done.attemptedRevision = nil
        try journal.set(done, for: row.id)
    }
}
