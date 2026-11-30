import Foundation
import SwiftData

/// In both versions each link is a zero-based index into the archive's pieces array.
/// Original UUIDs are data, not relationship keys (the schema permits duplicates).
nonisolated struct WorkoutBackup: Codable, Sendable {
    static let formatName = "com.jongalante.meter.workouts"
    let format: String
    let version: Int
    let workouts: [Workout]
    let pieces: [Piece]

    init(workouts: [Workout], pieces: [Piece]) {
        format = Self.formatName
        version = 2
        self.workouts = workouts
        self.pieces = pieces
    }

    struct Workout: Codable, Sendable {
        let id: UUID
        let startDate: Binary64
        let dayKey: Binary64
        let title: String
        let totalMeters: Int
        let notes: String
        let pieces: [Int]
        var sessionElapsedMs = Nullable<Int64>(nil)
    }

    struct Piece: Codable, Hashable, Sendable {
        let id: UUID
        let orderIndex: Int
        let reps: Int
        let metersPerRep: Int
        let restSeconds: Nullable<Int>
        let avgSplitSecPer500: Nullable<Binary64>
        var targetDurationMsPerRep = Nullable<Int64>(nil)
        var measuredGroupWorkMs = Nullable<Int64>(nil)
        var achievedGroupMeters = Nullable<Int>(nil)
        var achievedMetersByRepData = Nullable<Data>(nil)

        var outcome: GroupOutcome {
            GroupOutcome(targetDurationMsPerRep: targetDurationMsPerRep.value, measuredGroupWorkMs: measuredGroupWorkMs.value,
                         achievedGroupMeters: achievedGroupMeters.value, achievedMetersByRepData: achievedMetersByRepData.value)
        }
    }

    // V1 has no outcomes. V2 requires each additional key, including explicit nulls.
    private struct OldWorkout: Decodable {
        let id: UUID
        let startDate, dayKey: Binary64
        let title, notes: String
        let totalMeters: Int
        let pieces: [Int]
    }
    private struct OldPiece: Decodable {
        let id: UUID
        let orderIndex, reps, metersPerRep: Int
        let restSeconds: Nullable<Int>
        let avgSplitSecPer500: Nullable<Binary64>
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        format = try fields.decode(String.self, forKey: .format)
        guard format == Self.formatName else { throw ImportError.wrongFormat }
        version = try fields.decode(Int.self, forKey: .version)
        switch version {
        case 1:
            workouts = try fields.decode([OldWorkout].self, forKey: .workouts).map {
                Workout(id: $0.id, startDate: $0.startDate, dayKey: $0.dayKey, title: $0.title, totalMeters: $0.totalMeters,
                        notes: $0.notes, pieces: $0.pieces)
            }
            pieces = try fields.decode([OldPiece].self, forKey: .pieces).map {
                Piece(id: $0.id, orderIndex: $0.orderIndex, reps: $0.reps, metersPerRep: $0.metersPerRep,
                      restSeconds: $0.restSeconds, avgSplitSecPer500: $0.avgSplitSecPer500)
            }
        case 2:
            workouts = try fields.decode([Workout].self, forKey: .workouts)
            pieces = try fields.decode([Piece].self, forKey: .pieces)
            guard workouts.allSatisfy({ ($0.sessionElapsedMs.value ?? 0) >= 0 }),
                  pieces.allSatisfy({ $0.outcome.valid(reps: $0.reps) }) else { throw ImportError.invalidOutcome }
        default: throw ImportError.unsupportedVersion(version)
        }
    }

    /// Exactly 16 hexadecimal digits. Dates use seconds since Foundation's
    /// reference date (2001-01-01 00:00:00 UTC). No decimal or calendar rounding.
    struct Binary64: Codable, Hashable, Sendable {
        let bits: UInt64
        var value: Double { Double(bitPattern: bits) }
        var date: Date { Date(timeIntervalSinceReferenceDate: value) }

        init(_ value: Double) { bits = value.bitPattern }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let hex = try container.decode(String.self)
            guard hex.utf8.count == 16, hex.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  let bits = UInt64(hex, radix: 16) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a 64-bit hexadecimal value.")
            }
            // SQLite converts NaN to NULL. Accepting it would silently change the archive.
            guard !Double(bitPattern: bits).isNaN else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "NaN cannot be stored as a number.")
            }
            self.bits = bits
        }

        func encode(to encoder: Encoder) throws {
            let hex = String(bits, radix: 16)
            var container = encoder.singleValueContainer()
            try container.encode(String(repeating: "0", count: 16 - hex.count) + hex)
        }
    }

    /// A required JSON key whose value may be null. A missing key is a damaged backup.
    struct Nullable<Value: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
        let value: Value?

        init(_ value: Value?) { self.value = value }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            value = container.decodeNil() ? nil : try container.decode(Value.self)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(value)
        }
    }
}

nonisolated enum BackupError: LocalizedError {
    case pendingChanges, missingPiece

    var errorDescription: String? {
        switch self {
        case .pendingChanges: "Workouts has changes waiting to save. Give it a moment, then retry."
        case .missingPiece: "A workout links to a piece that could not be read."
        }
    }
}

@MainActor
enum BackupStore {
    // Add, delete and restore all write on the main actor. No suspension between
    // checking the writer and finishing the two fetches and relationship reads.
    static func freshContext(for writer: ModelContext) throws -> ModelContext {
        guard !writer.hasChanges, !writer.container.mainContext.hasChanges else { throw BackupError.pendingChanges }
        let context = ModelContext(writer.container)
        context.autosaveEnabled = false
        return context
    }

    static func snapshot(for writer: ModelContext) throws -> WorkoutBackup {
        try read(from: freshContext(for: writer))
    }

    static func read(from context: ModelContext) throws -> WorkoutBackup {
        let pieces = try context.fetch(FetchDescriptor<ErgPiece>())
        let references = Dictionary(uniqueKeysWithValues: pieces.enumerated().map { ($1.persistentModelID, $0) })
        let workouts = try context.fetch(FetchDescriptor<ErgWorkout>())
        return try WorkoutBackup(workouts: workouts.map { workout in
            let links = try workout.pieces.map { piece in
                guard let ref = references[piece.persistentModelID] else { throw BackupError.missingPiece }
                return ref
            }
            return .init(id: workout.id, startDate: .init(workout.startDate.timeIntervalSinceReferenceDate),
                         dayKey: .init(workout.dayKey.timeIntervalSinceReferenceDate), title: workout.title,
                         totalMeters: workout.totalMeters, notes: workout.notes, pieces: links,
                         sessionElapsedMs: .init(workout.sessionElapsedMs))
        }, pieces: pieces.map {
            .init(id: $0.id, orderIndex: $0.orderIndex, reps: $0.reps, metersPerRep: $0.metersPerRep,
                  restSeconds: .init($0.restSeconds), avgSplitSecPer500: .init($0.avgSplitSecPer500.map(WorkoutBackup.Binary64.init)),
                  targetDurationMsPerRep: .init($0.targetDurationMsPerRep), measuredGroupWorkMs: .init($0.measuredGroupWorkMs),
                  achievedGroupMeters: .init($0.achievedGroupMeters), achievedMetersByRepData: .init($0.achievedMetersByRepData))
        })
    }
}
