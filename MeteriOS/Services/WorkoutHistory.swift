import Foundation
import SwiftData

struct HistoryTarget: Equatable {
    let reps: Int
    let meters: Int?
    let duration: Int64?
    let rest: Int?

    init(_ piece: ErgPiece) {
        reps = piece.reps
        duration = piece.targetDurationMsPerRep
        meters = duration == nil ? piece.metersPerRep : nil
        rest = piece.restSeconds
    }

    var label: String { "\(reps) × " + (duration.map(WorkoutClock.string) ?? meters.map { "\($0.formatted()) m" } ?? "—") }
    var restLabel: String { rest.map { "\(TimeFormat.formatRest($0)) rest" } ?? "Rest unknown" }

}

enum WorkoutHistory {
    static func orderedPieces(_ workout: ErgWorkout) -> [ErgPiece] {
        workout.pieces.sorted {
            if $0.orderIndex != $1.orderIndex { return $0.orderIndex < $1.orderIndex }
            // Equal stored positions have no recorded sequence. Keep the same
            // target order across sessions even when UUIDs and results differ.
            if $0.targetDurationMsPerRep != $1.targetDurationMsPerRep {
                guard let left = $0.targetDurationMsPerRep else { return true }
                guard let right = $1.targetDurationMsPerRep else { return false }
                return left < right
            }
            if $0.targetDurationMsPerRep == nil, $0.metersPerRep != $1.metersPerRep { return $0.metersPerRep < $1.metersPerRep }
            if $0.reps != $1.reps { return $0.reps < $1.reps }
            if $0.restSeconds != $1.restSeconds {
                guard let left = $0.restSeconds else { return true }
                guard let right = $1.restSeconds else { return false }
                return left < right
            }
            if $0.id != $1.id { return $0.id < $1.id }
            return $0.persistentModelID < $1.persistentModelID
        }
    }

    static func workMeters(_ pieces: [ErgPiece]) -> Int? {
        guard !pieces.isEmpty else { return nil }
        return GroupOutcome.sum(pieces.map(\.totalMeters))
    }

    static func dateLabel(_ date: Date) -> String {
        guard date >= .distantPast, date <= .distantFuture else { return "Date unavailable" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

struct HistoryCriteria: Equatable {
    enum Rest: Hashable {
        case any, unknown, seconds(Int)

        func matches(_ value: Int?) -> Bool {
            switch self {
            case .any: true
            case .unknown: value == nil
            case .seconds(let seconds): value == seconds
            }
        }
    }

    var search = ""
    var oldestFirst = false
    var from: Date?
    var through: Date?
    var reps: Int?
    var meters: Int?
    var duration: Int64?
    var rest = Rest.any
    var sessionTotal: Int?
    var similar: [HistoryTarget]?

    static func like(_ workout: ErgWorkout) -> Self {
        var criteria = Self()
        let targets = WorkoutHistory.orderedPieces(workout).map { HistoryTarget($0) }
        if targets.isEmpty { criteria.sessionTotal = workout.totalMeters }
        else { criteria.similar = targets }
        return criteria
    }

    var descriptions: [String] {
        var parts: [String] = []
        if !search.isEmpty { parts.append("“\(search)”") }
        if let similar {
            parts.append("Similar to " + similar.map { "\($0.label) (\($0.restLabel))" }.joined(separator: " + "))
        }
        if let from { parts.append("From \(WorkoutHistory.dateLabel(from))") }
        if let through { parts.append("Through \(WorkoutHistory.dateLabel(through))") }
        if let reps { parts.append("\(reps) reps") }
        if let meters { parts.append("\(meters.formatted()) m/rep") }
        if let duration { parts.append("\(WorkoutClock.string(duration)) per rep") }
        switch rest {
        case .any: break
        case .unknown: parts.append("Rest unknown")
        case .seconds(let value): parts.append("\(TimeFormat.formatRest(value)) rest")
        }
        if let sessionTotal { parts.append("Session \(sessionTotal.formatted()) m") }
        if oldestFirst { parts.append("Oldest first") }
        return parts
    }

    /// Compile the typed interval once per list update. Explicit rep, distance and rest
    /// restrictions and a typed interval must agree on one physical group.
    func predicate(calendar: Calendar = .current) -> (ErgWorkout) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let interval = IntervalSearch(whole: query)
        let timed = query.wholeMatch(of: #/([0-9]+)\s*[xX×]\s*([0-9]+:[0-9:.]+)/#)
        let timedReps = timed.flatMap { Int($0.1) }
        let timedTarget = timed.flatMap { WorkoutClock.parse(String($0.2)) }
        let lower = from.map { calendar.startOfDay(for: $0) }
        let upper = through.flatMap { calendar.dateInterval(of: .day, for: $0)?.end }
        let groupFilter = reps != nil || meters != nil || duration != nil || rest != .any
        return { workout in
            if let sessionTotal, workout.totalMeters != sessionTotal { return false }
            if let lower, workout.dayKey < lower { return false }
            if let upper, workout.dayKey >= upper { return false }
            if let similar, WorkoutHistory.orderedPieces(workout).map({ HistoryTarget($0) }) != similar { return false }
            if query.isEmpty && !groupFilter { return true }

            let textMatches = !query.isEmpty && [workout.title, workout.notes].contains { text in
                if let interval { return interval.occurs(in: text) }
                return text.localizedStandardContains(query)
            }
            if textMatches && !groupFilter && interval?.rest == nil { return true }
            return workout.pieces.contains { piece in
                let target = HistoryTarget(piece)
                guard (reps == nil || reps == target.reps), (meters == nil || meters == target.meters),
                      duration == nil || duration == target.duration, rest.matches(target.rest) else { return false }
                if let timedReps, let timedTarget { return target.reps == timedReps && target.duration == timedTarget }
                if let interval { return interval.matches(target) }
                if query.isEmpty || textMatches { return true }
                let split = piece.avgSplitSecPer500.map { "avg \(TimeFormat.formatSplit($0)) /500 m" } ?? ""
                return "\(target.label) \(target.restLabel) \(split)".localizedStandardContains(query)
            }
        }
    }

    struct Day: Identifiable {
        let id: Date
        let workouts: [ErgWorkout]
    }

    func sections(in workouts: [ErgWorkout]) -> [Day] {
        let matches = workouts.filter(predicate())
        let days = Dictionary(grouping: matches, by: \.dayKey)
        return days.keys.sorted { oldestFirst ? $0 < $1 : $0 > $1 }.map { day in
            Day(id: day, workouts: days[day, default: []].sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate {
                    return oldestFirst ? lhs.startDate < rhs.startDate : lhs.startDate > rhs.startDate
                }
                if lhs.id != rhs.id { return lhs.id < rhs.id }
                return lhs.persistentModelID < rhs.persistentModelID
            })
        }
    }
}
