import Foundation
import SwiftData

// The shipped model only records a split. When compiled with the timing model,
// its stored properties satisfy these requirements directly.
private protocol ComparisonTiming {
    var targetDurationMsPerRep: Int64? { get }
    var measuredGroupWorkMs: Int64? { get }
}

private extension ComparisonTiming {
    var targetDurationMsPerRep: Int64? { nil }
    var measuredGroupWorkMs: Int64? { nil }
}

extension ErgPiece: ComparisonTiming {}

struct ComparisonSession: Identifiable {
    enum Target: Hashable {
        case distance(Int), duration(Int64)
    }

    struct Group: Hashable {
        let target: Target
        let reps: Int
        let rest: Int?

        var label: String {
            let targetText = switch target {
            case .distance(let meters): "\(meters.formatted()) m"
            case .duration(let ms): ComparisonScore.clock(ms)
            }
            let restText = rest.map { "\(TimeFormat.formatRest($0)) rest" } ?? "rest unknown"
            return "\(reps) × \(targetText) · \(restText)"
        }
    }

    struct Piece {
        let order: Int
        let group: Group
        let measuredMs: Int64?
        let split: Double?
        let achievedMeters: Int?
    }

    // SwiftData relationships have no array order. Equal stored positions
    // describe an unordered set of groups at that position.
    enum Plan: Equatable {
        case groups([[Group: Int]])
        case totalOnly(Int)
    }

    let id: PersistentIdentifier
    let title: String
    let day: Date?
    let time: Date?
    let pieces: [Piece]
    let plan: Plan

    init(_ workout: ErgWorkout, calendar: Calendar = .current) {
        id = workout.persistentModelID
        title = workout.title
        let bucket = workout.dayKey
        day = (.distantPast ... .distantFuture).contains(bucket) ? calendar.startOfDay(for: bucket) : nil
        let start = workout.startDate
        // Both Add flows store a date-only selection at the start of its day.
        // Preserve that uncertainty even when viewing it in another time zone.
        time = (.distantPast ... .distantFuture).contains(start) && start != bucket && start != day && day != nil
            && calendar.isDate(start, inSameDayAs: bucket) ? start : nil
        let ordered = workout.pieces.sorted {
            if $0.orderIndex != $1.orderIndex { return $0.orderIndex < $1.orderIndex }
            return $0.persistentModelID < $1.persistentModelID
        }
        pieces = ordered.map { piece in
            let duration = piece.targetDurationMsPerRep
            let group = Group(target: duration.map(Target.duration) ?? .distance(piece.metersPerRep),
                              reps: piece.reps, rest: piece.restSeconds)
            // The timing model already validates and sums ordered rep results.
            // A distance target's legacy meter field is never an achieved result.
            return Piece(order: piece.orderIndex, group: group, measuredMs: piece.measuredGroupWorkMs,
                         split: piece.avgSplitSecPer500, achievedMeters: duration == nil ? nil : piece.totalMeters)
        }
        if pieces.isEmpty {
            plan = .totalOnly(workout.totalMeters)
        } else {
            var positions = [[Group: Int]]()
            var previous: Int?
            for piece in pieces {
                if piece.order != previous { positions.append([:]) }
                positions[positions.count - 1][piece.group, default: 0] += 1
                previous = piece.order
            }
            plan = .groups(positions)
        }
    }

    var planLabel: String {
        if case .totalOnly(let meters) = plan { return "\(meters.formatted()) m session total only" }
        return pieces.map(\.group.label).joined(separator: " + ")
    }

    var rankingNote: String? {
        guard case .groups(let positions) = plan else { return "Only a session total was recorded." }
        if positions.contains(where: { $0.count > 1 }) { return "The order of some groups is unknown." }
        if (pieces.count > 1 || pieces.first?.group.reps != 1) && pieces.contains(where: { $0.group.rest == nil }) {
            return "Rest is unknown. A rest-specific best is unavailable."
        }
        return nil
    }

    func isEarlier(than other: Self) -> Bool {
        guard let day, let otherDay = other.day else { return false }
        if day != otherDay { return day < otherDay }
        guard let time, let otherTime = other.time else { return false }
        return time < otherTime
    }

    static func read(in container: ModelContainer) throws -> [Self] {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var request = FetchDescriptor<ErgWorkout>()
        request.relationshipKeyPathsForPrefetching = [\ErgWorkout.pieces]
        return try withExtendedLifetime(context) {
            try context.fetch(request).map { Self($0) }
        }
    }
}
