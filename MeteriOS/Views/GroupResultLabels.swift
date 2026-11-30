import SwiftUI

extension PieceRecord {
    var targetLabel: String {
        let target = outcome.targetDurationMsPerRep.map(WorkoutClock.string) ?? "\(meters.formatted()) m"
        return "\(reps) × \(target)"
    }
}

struct GroupResultLabels: View {
    let group: PieceRecord
    var body: some View {
        let outcome = group.outcome
        VStack(alignment: .leading, spacing: 3) {
            if let time = outcome.measuredGroupWorkMs {
                if group.reps == 1, group.meters == 2000, outcome.targetDurationMsPerRep == nil {
                    Text("Exact 2k finish \(WorkoutClock.string(time))")
                } else {
                    Text("Measured group work (excludes rest) \(WorkoutClock.string(time))")
                }
            } else if let pace = group.split, pace.isFinite, pace >= 0,
                      let distance = outcome.workMeters(reps: group.reps, metersPerRep: group.meters),
                      let ms = Int64(exactly: (pace * Double(distance) * 2).rounded()) {
                Text("Estimated group work ≈ \(WorkoutClock.string(ms))")
            }
            if let split = group.split {
                Text("Recorded average \(TimeFormat.formatSplit(split)) /500 m")
            } else if let time = outcome.measuredGroupWorkMs,
                      let meters = outcome.workMeters(reps: group.reps, metersPerRep: group.meters), meters > 0 {
                Text("Calculated average \(TimeFormat.formatSplit(Double(time) / 2 / Double(meters))) /500 m")
            }
            if let meters = outcome.achievedGroupMeters { Text("Achieved \(meters.formatted()) m total") }
            if let reps = outcome.repMeters { Text("Meters by rep: " + reps.map(String.init).joined(separator: ", ")) }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
