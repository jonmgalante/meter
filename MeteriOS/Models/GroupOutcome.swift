import Foundation

/// Values taken from the monitor. The duration target describes the plan, never a measured result.
nonisolated struct GroupOutcome: Equatable, Sendable {
    var targetDurationMsPerRep: Int64?
    var measuredGroupWorkMs: Int64?
    var achievedGroupMeters: Int?
    var achievedMetersByRepData: Data?

    var repMeters: [Int]? {
        guard let data = achievedMetersByRepData, let text = String(data: data, encoding: .utf8),
              text.wholeMatch(of: #/[ \t\r\n]*\[[ \t\r\n]*(?:0|[1-9][0-9]*)(?:[ \t\r\n]*,[ \t\r\n]*(?:0|[1-9][0-9]*))*[ \t\r\n]*\][ \t\r\n]*/#) != nil else { return nil }
        return try? JSONDecoder().decode([Int].self, from: data)
    }

    static func sum(_ meters: [Int?]) -> Int? {
        var total = 0
        for item in meters {
            guard let item, item >= 0, total <= Int.max - item else { return nil }
            total += item
        }
        return total
    }

    func workMeters(reps: Int, metersPerRep: Int) -> Int? {
        if targetDurationMsPerRep != nil {
            if achievedMetersByRepData != nil {
                guard achievedGroupMeters == nil, let values = repMeters, values.count == reps else { return nil }
                return Self.sum(values)
            }
            return achievedGroupMeters.flatMap { $0 >= 0 ? $0 : nil }
        }
        guard reps > 0, metersPerRep > 0, reps <= Int.max / metersPerRep else { return nil }
        return reps * metersPerRep
    }

    func valid(reps: Int) -> Bool {
        if let measuredGroupWorkMs, measuredGroupWorkMs < 0 { return false }
        guard let targetDurationMsPerRep else { return achievedGroupMeters == nil && achievedMetersByRepData == nil }
        guard targetDurationMsPerRep > 0, reps > 0 else { return false }
        if achievedGroupMeters == nil && achievedMetersByRepData == nil { return true }
        return workMeters(reps: reps, metersPerRep: 0) != nil
    }
}

extension ErgPiece {
    var outcome: GroupOutcome {
        GroupOutcome(targetDurationMsPerRep: targetDurationMsPerRep, measuredGroupWorkMs: measuredGroupWorkMs,
                     achievedGroupMeters: achievedGroupMeters, achievedMetersByRepData: achievedMetersByRepData)
    }

    func apply(_ value: GroupOutcome) {
        if targetDurationMsPerRep != value.targetDurationMsPerRep { targetDurationMsPerRep = value.targetDurationMsPerRep }
        if measuredGroupWorkMs != value.measuredGroupWorkMs { measuredGroupWorkMs = value.measuredGroupWorkMs }
        if achievedGroupMeters != value.achievedGroupMeters { achievedGroupMeters = value.achievedGroupMeters }
        if achievedMetersByRepData != value.achievedMetersByRepData { achievedMetersByRepData = value.achievedMetersByRepData }
    }
}
