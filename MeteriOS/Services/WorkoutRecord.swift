import Foundation
import SwiftData

/// App UUIDs survive Undo. Store identifiers distinguish a live row from a later replacement.
struct WorkoutRowID: Hashable {
    let row: PersistentIdentifier
    let uuid: UUID

    init(_ workout: ErgWorkout) {
        row = workout.persistentModelID
        uuid = workout.id
    }
}

struct PieceRecord: Equatable {
    let id: UUID
    var order: Int
    var reps: Int
    var meters: Int
    var rest: Int?
    var split: Double?
    var outcome = GroupOutcome()

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.order == rhs.order && lhs.reps == rhs.reps && lhs.meters == rhs.meters &&
        lhs.rest == rhs.rest && lhs.split?.bitPattern == rhs.split?.bitPattern && lhs.outcome == rhs.outcome
    }

    init(_ piece: ErgPiece) {
        self.init(id: piece.id, order: piece.orderIndex, reps: piece.reps, meters: piece.metersPerRep,
                  rest: piece.restSeconds, split: piece.avgSplitSecPer500)
        outcome = piece.outcome
    }

    init(id: UUID, order: Int, reps: Int, meters: Int, rest: Int?, split: Double?) {
        self.id = id
        self.order = order
        self.reps = reps
        self.meters = meters
        self.rest = rest
        self.split = split
    }

    func makePiece() -> ErgPiece {
        let piece = ErgPiece(orderIndex: order, reps: reps, metersPerRep: meters,
                             restSeconds: rest, avgSplitSecPer500: split)
        piece.id = id
        piece.reps = reps // The new-workout initializer clamps legacy values.
        piece.apply(outcome)
        return piece
    }

    func patch(_ piece: ErgPiece) {
        piece.apply(outcome)
        if order != piece.orderIndex { piece.orderIndex = order }
        if reps != piece.reps { piece.reps = reps }
        if meters != piece.metersPerRep { piece.metersPerRep = meters }
        if rest != piece.restSeconds { piece.restSeconds = rest }
        if split?.bitPattern != piece.avgSplitSecPer500?.bitPattern { piece.avgSplitSecPer500 = split }
    }
}

struct WorkoutRecord: Equatable {
    let id: UUID
    var startDate: Date
    var dayKey: Date
    var title: String
    var total: Int
    var notes: String
    var pieces: [PieceRecord]
    var sessionElapsedMs: Int64?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && equalDate(lhs.startDate, rhs.startDate) && equalDate(lhs.dayKey, rhs.dayKey) &&
        lhs.title.utf8.elementsEqual(rhs.title.utf8) && lhs.total == rhs.total &&
        lhs.notes.utf8.elementsEqual(rhs.notes.utf8) && lhs.pieces == rhs.pieces && lhs.sessionElapsedMs == rhs.sessionElapsedMs
    }

    static func equalDate(_ a: Date, _ b: Date) -> Bool {
        a.timeIntervalSinceReferenceDate.bitPattern == b.timeIntervalSinceReferenceDate.bitPattern
    }

    func makeWorkout() -> ErgWorkout {
        let workout = ErgWorkout(startDate: startDate, title: title, totalMeters: total,
                                 notes: notes, pieces: pieces.map { $0.makePiece() })
        workout.id = id
        workout.dayKey = dayKey
        workout.sessionElapsedMs = sessionElapsedMs
        return workout
    }
}

/// Only values leave the context. Rows are in recorded order, with stable ties.
struct StoredWorkout: Equatable {
    let target: WorkoutRowID
    let record: WorkoutRecord
    let pieceRows: [PersistentIdentifier]

    static func orderedPieces(_ workout: ErgWorkout) -> [ErgPiece] {
        workout.pieces.sorted {
            if $0.orderIndex != $1.orderIndex { return $0.orderIndex < $1.orderIndex }
            if $0.id != $1.id { return $0.id < $1.id }
            return $0.persistentModelID < $1.persistentModelID
        }
    }

    init(_ workout: ErgWorkout) {
        let pieces = Self.orderedPieces(workout)
        target = WorkoutRowID(workout)
        record = WorkoutRecord(id: workout.id, startDate: workout.startDate, dayKey: workout.dayKey,
                               title: workout.title, total: workout.totalMeters, notes: workout.notes,
                               pieces: pieces.map { PieceRecord($0) }, sessionElapsedMs: workout.sessionElapsedMs)
        pieceRows = pieces.map(\.persistentModelID)
    }
}

enum WorkoutChangeError: LocalizedError {
    case pending, stale, conflict, alreadyCommitted, invalid(String)

    var errorDescription: String? {
        switch self {
        case .pending: "Workouts is finishing another save. Try again in a moment."
        case .stale: "This workout has changed or is no longer available. Reopen its detail to see the latest version."
        case .conflict: "A workout or piece identifier has conflicting records or ownership."
        case .alreadyCommitted: "The earlier save completed and the workout has since changed."
        case .invalid(let field): "Check \(field) before saving."
        }
    }
}

/// All app mutations run synchronously on the main actor. Build a fresh index for each
/// operation, including unattached pieces and links from workouts outside the visible list.
@MainActor
struct WorkoutChangeStore {
    let context: ModelContext
    let workouts: [UUID: [ErgWorkout]]
    let pieces: [UUID: [ErgPiece]]
    private let owners: [PersistentIdentifier: [PersistentIdentifier]]

    init(_ main: ModelContext) throws {
        guard !main.hasChanges else { throw WorkoutChangeError.pending }
        let context = ModelContext(main.container)
        context.autosaveEnabled = false
        self.context = context
        let list = try context.fetch(FetchDescriptor<ErgWorkout>())
        workouts = Dictionary(grouping: list, by: \.id)
        pieces = Dictionary(grouping: try context.fetch(FetchDescriptor<ErgPiece>()), by: \.id)
        var owners: [PersistentIdentifier: [PersistentIdentifier]] = [:]
        for workout in list {
            for piece in workout.pieces { owners[piece.persistentModelID, default: []].append(workout.persistentModelID) }
        }
        self.owners = owners
    }

    func exclusiveWorkout(_ uuid: UUID) throws -> ErgWorkout? {
        guard pieces[uuid] == nil else { throw WorkoutChangeError.conflict }
        guard let matches = workouts[uuid] else { return nil }
        guard matches.count == 1, let workout = matches.first else { throw WorkoutChangeError.conflict }
        for piece in workout.pieces {
            guard workouts[piece.id] == nil, pieces[piece.id]?.count == 1,
                  owners[piece.persistentModelID] == [workout.persistentModelID] else { throw WorkoutChangeError.conflict }
        }
        return workout
    }

    func selected(_ target: WorkoutRowID) throws -> ErgWorkout {
        guard let workout = try exclusiveWorkout(target.uuid), workout.persistentModelID == target.row else {
            throw WorkoutChangeError.stale
        }
        return workout
    }

    func requireMissingPieces(_ ids: [UUID]) throws {
        guard Set(ids).count == ids.count, ids.allSatisfy({ pieces[$0] == nil && workouts[$0] == nil }) else {
            throw WorkoutChangeError.conflict
        }
    }

    func committed(_ author: String) throws -> Bool {
        var query = HistoryDescriptor<DefaultHistoryTransaction>(predicate: #Predicate { $0.author == author })
        query.fetchLimit = 1
        return try !context.fetchHistory(query).isEmpty
    }

    func save(author: String, using commit: (ModelContext) throws -> Void) throws {
        context.author = author
        do { try commit(context) }
        catch { context.rollback(); throw error }
    }
}
