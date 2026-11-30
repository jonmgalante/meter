import Foundation
import SwiftData

@Model
final class ErgWorkout {
    var id: UUID
    var startDate: Date
    var dayKey: Date

    /// Optional label like "3x2k" or "10x250m :45r"
    var title: String

    /// Total meters rowed for the session (can include warmup/cooldown)
    var totalMeters: Int
    var sessionElapsedMs: Int64?

    var notes: String

    /// Pieces are deleted if workout is deleted
    @Relationship(deleteRule: .cascade)
    var pieces: [ErgPiece]

    init(
        startDate: Date,
        title: String = "",
        totalMeters: Int,
        notes: String = "",
        pieces: [ErgPiece] = []
    ) {
        self.id = UUID()
        self.startDate = startDate
        self.dayKey = Calendar.current.startOfDay(for: startDate)
        self.title = title
        self.totalMeters = totalMeters
        self.notes = notes
        self.pieces = pieces
    }

    /// Total meters represented by pieces
    var piecesMeters: Int? {
        guard !pieces.isEmpty else { return nil }
        return GroupOutcome.sum(pieces.map(\.totalMeters))
    }

    /// Warmup/cooldown/extra meters beyond pieces
    var extraMeters: Int? {
        guard let work = piecesMeters, totalMeters >= work else { return nil }
        return totalMeters - work
    }
}

@Model
final class ErgPiece {
    var id: UUID
    var orderIndex: Int

    /// For intervals like 4x1k
    var reps: Int

    /// Meters per rep (e.g., 1000 for 1k)
    var metersPerRep: Int

    /// Rest between reps (seconds). nil if not intervals / unknown
    var restSeconds: Int?

    /// Average split seconds per 500m (Double allows tenths: 1:59.1)
    var avgSplitSecPer500: Double?
    var targetDurationMsPerRep: Int64?
    var measuredGroupWorkMs: Int64?
    var achievedGroupMeters: Int?
    var achievedMetersByRepData: Data?

    init(
        orderIndex: Int,
        reps: Int = 1,
        metersPerRep: Int,
        restSeconds: Int? = nil,
        avgSplitSecPer500: Double? = nil
    ) {
        self.id = UUID()
        self.orderIndex = orderIndex
        self.reps = max(1, reps)
        self.metersPerRep = metersPerRep
        self.restSeconds = restSeconds
        self.avgSplitSecPer500 = avgSplitSecPer500
    }

    var totalMeters: Int? { outcome.workMeters(reps: reps, metersPerRep: metersPerRep) }
}
