import Foundation
import SwiftData

// A timing-enabled checkout supplies this stored value. On the public schema the user enters it.
private protocol RecordedSessionTiming { var sessionElapsedMs: Int64? { get } }
private extension RecordedSessionTiming { var sessionElapsedMs: Int64? { nil } }
extension ErgWorkout: RecordedSessionTiming {}

struct ExportRow: Equatable {
    let key: PersistentIdentifier
    let id: UUID
    let day: Date
    let start: Date
    let meters: Int
    let title: String
    let elapsed: Int64?

    init(_ row: ErgWorkout) {
        key = row.persistentModelID
        id = row.id
        day = row.dayKey
        start = row.startDate
        meters = row.totalMeters
        title = row.title
        elapsed = row.sessionElapsedMs
    }

    static func all(_ container: ModelContainer) throws -> [Self] {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return try context.fetch(FetchDescriptor<ErgWorkout>()).map { Self($0) }
    }
}

struct ExportFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct HealthSpan: Codable, Equatable {
    enum Kind: String, Codable { case noon, actualDistance, workout }
    let kind: Kind
    let zone: String
    let start: Date
    let end: Date

    static func calendar(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    static func noon(on day: Date, in zone: TimeZone) throws -> Self {
        guard (Date.distantPast...Date.distantFuture).contains(day) else { throw ExportFailure("Confirm the actual day and time.") }
        let c = calendar(zone)
        guard day == c.startOfDay(for: day) else { throw ExportFailure("Confirm the original log time zone or enter the actual time.") }
        var parts = c.dateComponents([.year, .month, .day], from: day)
        parts.hour = 12
        parts.minute = 0
        parts.second = 0
        guard let date = c.date(from: parts), c.dateComponents([.year,.month,.day,.hour,.minute,.second], from: date) == parts else {
            throw ExportFailure("No local noon exists on this day. Enter the actual time or skip this row.")
        }
        return Self(kind: .noon, zone: zone.identifier, start: date, end: date)
    }

    static func workout(finish: Date, elapsed: Int64, zone: TimeZone) throws -> Self {
        guard elapsed > 0 else { throw ExportFailure("Enter positive whole-session elapsed time.") }
        let start = finish.addingTimeInterval(-Double(elapsed) / 1000)
        return Self(kind: .workout, zone: zone.identifier, start: start, end: finish)
    }

    static func milliseconds(_ text: String) -> Int64? {
        let fields = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ":")
        guard (1...3).contains(fields.count) else { return nil }
        var total: Int64 = 0
        for (i, field) in fields.enumerated() {
            let parts = field.components(separatedBy: ".")
            guard parts.count == 1 || (parts.count == 2 && i == fields.count - 1),
                  parts[0].utf8.allSatisfy({ (48...57).contains($0) }), let whole = Int64(parts[0]),
                  i == 0 || whole < 60, total <= (Int64.max - whole) / 60 else { return nil }
            total = total * 60 + whole
            if i == fields.count - 1 {
                let fraction = parts.count == 2 ? parts[1] : "0"
                guard (1...3).contains(fraction.utf8.count), fraction.utf8.allSatisfy({ (48...57).contains($0) }),
                      let ms = Int64(fraction + String(repeating: "0", count: 3 - fraction.count)),
                      total <= (Int64.max - ms) / 1000 else { return nil }
                total = total * 1000 + ms
            }
        }
        return total > 0 ? total : nil
    }
}

struct HealthPayload: Equatable, Codable {
    let meters: Int
    let span: HealthSpan
}

struct SampleLimits {
    let earliest: Date
    let minimum: TimeInterval
    let maximum: TimeInterval
    func validate(_ span: HealthSpan, now: Date) throws {
        let duration = span.end.timeIntervalSince(span.start)
        guard span.start >= earliest, span.end <= now, duration.isFinite, duration >= 0,
              duration >= minimum, duration <= maximum, span.kind != .workout || duration > 0 else {
            throw ExportFailure("This interval is outside Health’s allowed dates or durations. Enter the actual interval or skip.")
        }
    }
}

enum ExportAction: String, Codable { case save, remove }
struct ExportIntent: Codable, Equatable {
    let action: ExportAction
    let payload: HealthPayload
    let revision: Int
    let automatic: Bool
}

struct ExportEntry: Codable, Equatable {
    var revision = 0
    var receipt: HealthPayload?
    var receiptRevision: Int?
    var logDay: Date?
    var pending: ExportIntent?
    var attemptedRevision: Int?
    var removalSnapshot: OwnHealth?
    var removed = false
}

struct OwnDistance: Equatable, Codable {
    let id: UUID
    let revision: Int
    let payload: HealthPayload
}

struct OwnWorkout: Equatable, Codable {
    let id: UUID
    let revision: Int
    let span: HealthSpan
    let linked: [UUID]
    let meters: Double?
}

struct OwnHealth: Equatable, Codable {
    var distance: OwnDistance?
    var workout: OwnWorkout?
    var highest: Int { max(distance?.revision ?? 0, workout?.revision ?? 0) }
    func matches(_ value: HealthPayload, revision: Int? = nil) -> Bool {
        guard let d = distance, d.payload == value, revision == nil || d.revision == revision else { return false }
        if value.span.kind != .workout { return workout == nil }
        guard let w = workout else { return false }
        return w.span == value.span && w.revision == d.revision && w.linked == [d.id] && w.meters == Double(value.meters)
    }
}

enum ExportGrant { case ask, allowed, denied }

@MainActor protocol RowHealthStore {
    var available: Bool { get }
    var distanceGrant: ExportGrant { get }
    var workoutGrant: ExportGrant { get }
    func authorize(workout: Bool) async throws
    func validate(_ value: HealthPayload, now: Date) throws
    func own(_ id: UUID, includeWorkout: Bool) async throws -> OwnHealth
    func write(_ id: UUID, intent: ExportIntent) async throws
    func remove(_ id: UUID, workout: Bool) async throws
}
