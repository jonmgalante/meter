import SwiftData

/// The same main-context object survives an Add's temporary-to-permanent ID change.
/// Its navigation hash must stay fixed for the lifetime of a pushed link.
struct HistoryRowTarget: Hashable {
    private let model: ErgWorkout
    private let identity: ObjectIdentifier

    init(_ model: ErgWorkout) {
        self.model = model
        identity = ObjectIdentifier(model)
    }

    var attached: ErgWorkout? { model.modelContext != nil && !model.isDeleted ? model : nil }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.identity == rhs.identity }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(identity) }
}

@MainActor
enum HistoryRowActions {
    /// Re-evaluate visibility at dispatch. Business UUIDs may repeat, and a row
    /// previously occupying this position may have moved or disappeared.
    static func resolve(_ target: HistoryRowTarget, matching criteria: HistoryCriteria,
                        in records: [ErgWorkout]) -> ErgWorkout? {
        guard let id = target.attached?.persistentModelID else { return nil }
        let candidates = records.filter { $0.modelContext != nil && !$0.isDeleted && $0.persistentModelID == id }
        guard candidates.count == 1, let workout = candidates.first, criteria.predicate()(workout) else { return nil }
        return workout
    }

    @discardableResult
    static func delete(_ target: HistoryRowTarget, matching criteria: HistoryCriteria,
                       listed records: [ErgWorkout], in context: ModelContext) throws -> Bool {
        guard resolve(target, matching: criteria, in: records) != nil else { return false }
        let all = try context.fetch(FetchDescriptor<ErgWorkout>())
        guard let workout = resolve(target, matching: criteria, in: all) else { return false }
        let owned = Set(workout.pieces.map(\.persistentModelID))
        if !owned.isEmpty && all.contains(where: { other in
            other.persistentModelID != workout.persistentModelID && other.pieces.contains { owned.contains($0.persistentModelID) }
        }) { return false }
        context.delete(workout)
        return true
    }
}
