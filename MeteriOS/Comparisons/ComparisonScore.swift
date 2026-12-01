import Foundation

struct ComparisonScore: Equatable {
    enum Metric {
        case workTime, workPace, achievedMeters

        var label: String {
            switch self {
            case .workTime: "Total work time (excludes rest)"
            case .workPace: "Distance-weighted work pace"
            case .achievedMeters: "Achieved distance"
            }
        }

        var axis: String {
            switch self {
            case .workTime: "Work time (s)"
            case .workPace: "Work pace (s/500 m)"
            case .achievedMeters: "Achieved distance (m)"
            }
        }
    }

    let metric: Metric
    let value: Int64    // Integer meters, milliseconds, or milliseconds per 500 m.
    let estimated: Bool

    var text: String {
        switch metric {
        case .achievedMeters: return "\(value.formatted()) m"
        case .workTime, .workPace:
            return (estimated ? "≈ " : "") + Self.clock(value) + (metric == .workPace ? " /500 m" : "")
        }
    }

    var chartValue: Double { metric == .achievedMeters ? Double(value) : Double(value) / 1000 }

    var sourceDescription: String {
        switch metric {
        case .workTime: estimated ? "Work time estimated from splits" : "Measured work time"
        case .workPace: estimated ? "Work pace estimated from splits" : "Measured work pace"
        case .achievedMeters: "Recorded distance"
        }
    }

    private func quantity(_ amount: Int64) -> String {
        if metric == .achievedMeters {
            return amount.formatted() + (amount == 1 ? " meter" : " meters")
        }
        return Duration.milliseconds(amount).formatted(
            .units(allowed: [.minutes, .seconds], width: .wide, fractionalPart: .init(lengthLimits: 0...3))
        )
    }

    private var paceUnit: String { metric == .workPace ? " per 500 meters" : "" }

    var spokenValue: String { quantity(value) + paceUnit }

    func difference(from prior: Self) -> String? {
        guard metric == prior.metric, estimated == prior.estimated, value >= 0, prior.value >= 0 else { return nil }
        let amount = quantity(max(value, prior.value) - min(value, prior.value))
        if value == prior.value { return "Tied · " + amount + paceUnit }
        let direction: String
        switch metric {
        case .workTime, .workPace: direction = value < prior.value ? "faster" : "slower"
        case .achievedMeters: direction = value > prior.value ? "farther" : "shorter"
        }
        return amount + " " + direction + paceUnit
    }

    static func clock(_ ms: Int64) -> String {
        guard ms >= 0 else { return String(ms) }
        let whole = "\(ms / 60_000):" + String(format: "%02d", Int(ms / 1000 % 60))
        var fraction = String(format: "%03d", Int(ms % 1000))
        while fraction.last == "0" { fraction.removeLast() }
        return fraction.isEmpty ? whole : whole + "." + fraction
    }

    static func metric(for pieces: [ComparisonSession.Piece]) -> Metric? {
        guard !pieces.isEmpty else { return nil }
        let distanceCount = pieces.filter { if case .distance = $0.group.target { true } else { false } }.count
        if distanceCount == 0 { return .achievedMeters }
        return distanceCount == pieces.count ? .workTime : .workPace
    }

    static func result(for pieces: [ComparisonSession.Piece]) -> Self? {
        guard let metric = metric(for: pieces) else { return nil }
        var meters = Decimal.zero
        var workMs = Decimal.zero
        var estimated = false
        for piece in pieces {
            let group = piece.group
            guard group.reps > 0, group.rest.map({ $0 >= 0 }) ?? true else { return nil }
            let distance: Decimal
            switch group.target {
            case .distance(let target):
                guard target > 0 else { return nil }
                let (work, overflow) = target.multipliedReportingOverflow(by: group.reps)
                guard !overflow else { return nil }
                distance = Decimal(work)
            case .duration(let target):
                guard target > 0, let achieved = piece.achievedMeters, achieved >= 0 else { return nil }
                distance = Decimal(achieved)
            }
            meters += distance
            guard metric != .achievedMeters else { continue }
            if let measured = piece.measuredMs {
                guard measured > 0 else { return nil }
                workMs += Decimal(measured)
            } else {
                // Splits are displayed in tenths per 500 m in the log. Avoid
                // ranking differences finer than that source precision.
                guard distance > 0, let split = piece.split, split.isFinite, split > 0,
                      let tenths = Int64(exactly: (split * 10).rounded()), tenths > 0 else { return nil }
                workMs += Decimal(tenths) * distance / 5
                estimated = true
            }
        }

        let raw: Decimal
        switch metric {
        case .achievedMeters: raw = meters
        case .workTime: raw = workMs
        case .workPace:
            guard meters > 0 else { return nil }
            raw = workMs * 500 / meters
        }
        let quantum = Decimal(estimated ? 100 : 1)
        var units = raw / quantum
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &units, 0, .plain)
        let value = rounded * quantum
        guard value >= 0, value <= Decimal(Int64.max) else { return nil }
        return Self(metric: metric, value: NSDecimalNumber(decimal: value).int64Value, estimated: estimated)
    }
}
