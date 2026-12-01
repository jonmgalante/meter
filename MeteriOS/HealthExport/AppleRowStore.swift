import HealthKit
import UIKit

@MainActor final class AppleRowStore: RowHealthStore {
    private lazy var store = HKHealthStore()
    private let distance = HKQuantityType(.distanceRowing)
    private let workouts = HKObjectType.workoutType()
    private static let kindKey = "com.jongalante.meter.exportKind"

    var available: Bool { UIDevice.current.userInterfaceIdiom == .phone && HKHealthStore.isHealthDataAvailable() }
    private func grant(_ type: HKSampleType) -> ExportGrant {
        guard available else { return .denied }
        switch store.authorizationStatus(for: type) {
        case .sharingAuthorized: return .allowed
        case .notDetermined: return .ask
        default: return .denied
        }
    }
    var distanceGrant: ExportGrant { grant(distance) }
    var workoutGrant: ExportGrant { grant(workouts) }

    func authorize(workout: Bool) async throws {
        guard available else { throw ExportFailure("Apple Health is unavailable on this device.") }
        var types = Set<HKSampleType>()
        guard distanceGrant != .denied else { throw ExportFailure("Allow Meter to write Rowing Distance in Health.") }
        if distanceGrant == .ask { types.insert(distance) }
        if workout && workoutGrant == .ask { types.insert(workouts) }
        if !types.isEmpty { try await store.requestAuthorization(toShare: types, read: []) }
        guard distanceGrant == .allowed else { throw ExportFailure("Allow Meter to write Rowing Distance in Health.") }
        guard !workout || workoutGrant == .allowed else {
            throw ExportFailure("Workouts access is off. Choose distance alone or allow Workouts in Health.")
        }
    }

    func validate(_ value: HealthPayload, now: Date) throws {
        guard available else { throw ExportFailure("Apple Health is unavailable on this device.") }
        guard value.meters >= 0, Double(exactly: value.meters) != nil else { throw ExportFailure("The recorded distance must be nonnegative and exactly representable in Health.") }
        for type in value.span.kind == .workout ? [distance as HKSampleType, workouts] : [distance] {
            let limits = SampleLimits(earliest: store.earliestPermittedSampleDate(),
                                      minimum: type.isMinimumDurationRestricted ? type.minimumAllowedDuration : 0,
                                      maximum: type.isMaximumDurationRestricted ? type.maximumAllowedDuration : .infinity)
            try limits.validate(value.span, now: now)
        }
    }

    static func syncID(_ id: UUID, workout: Bool) -> String {
        "com.jongalante.meter." + (workout ? "workout." : "distance.") + id.uuidString.lowercased()
    }

    private func predicate(_ id: UUID, workout: Bool) -> NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [Self.syncID(id, workout: workout)])
        ])
    }

    private func samples(_ type: HKSampleType, where filter: NSPredicate) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: filter, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else if let samples { continuation.resume(returning: samples) }
                else { continuation.resume(throwing: ExportFailure("Health verification is pending.")) }
            }
            store.execute(query)
        }
    }

    private func single(_ type: HKSampleType, id: UUID, workout: Bool) async throws -> HKSample? {
        let rows = try await samples(type, where: predicate(id, workout: workout))
        guard rows.count <= 1 else { throw ExportFailure("Multiple Meter objects have this sync ID. Review them in Health.") }
        return rows.first
    }

    private func fields(_ sample: HKSample) throws -> (Int, HealthSpan) {
        let meta = sample.metadata ?? [:]
        guard sample.sourceRevision.source == .default(),
              let number = meta[HKMetadataKeySyncVersion] as? NSNumber,
              let version = Int(exactly: number), version > 0,
              let zone = meta[HKMetadataKeyTimeZone] as? String, TimeZone(identifier: zone) != nil,
              (meta[HKMetadataKeyWasUserEntered] as? NSNumber)?.boolValue == true,
              let kindName = meta[Self.kindKey] as? String, let kind = HealthSpan.Kind(rawValue: kindName) else {
            throw ExportFailure("Meter could not verify this Health object’s source, version or timing.")
        }
        return (version, .init(kind: kind, zone: zone, start: sample.startDate, end: sample.endDate))
    }

    func own(_ id: UUID, includeWorkout: Bool) async throws -> OwnHealth {
        guard distanceGrant == .allowed else { throw ExportFailure("Rowing Distance access is required to verify Meter’s export.") }
        var result = OwnHealth()
        if let sample = try await single(distance, id: id, workout: false) as? HKQuantitySample {
            let (v, span) = try fields(sample)
            guard let meters = Int(exactly: sample.quantity.doubleValue(for: .meter())) else { throw ExportFailure("Distance verification is pending.") }
            result.distance = OwnDistance(id: sample.uuid, revision: v, payload: .init(meters: meters, span: span))
        }
        if includeWorkout {
            guard workoutGrant == .allowed else { throw ExportFailure("Workouts access is required to verify the linked workout.") }
            if let row = try await single(workouts, id: id, workout: true) as? HKWorkout {
                let (v, span) = try fields(row)
                guard row.workoutActivityType == .rowing, span.kind == .workout,
                      (row.metadata?[HKMetadataKeyIndoorWorkout] as? NSNumber)?.boolValue == true else {
                    throw ExportFailure("Could not verify the indoor rowing workout.")
                }
                let related = try await samples(distance, where: NSCompoundPredicate(andPredicateWithSubpredicates: [
                    HKQuery.predicateForObjects(from: HKSource.default()), HKQuery.predicateForObjects(from: row)
                ]))
                result.workout = OwnWorkout(id: row.uuid, revision: v, span: span, linked: related.map(\.uuid),
                                            meters: row.statistics(for: distance)?.sumQuantity()?.doubleValue(for: .meter()))
            }
        }
        return result
    }

    private func metadata(_ id: UUID, _ intent: ExportIntent, workout: Bool) -> [String: Any] {
        var values: [String: Any] = [HKMetadataKeySyncIdentifier: Self.syncID(id, workout: workout),
                                     HKMetadataKeySyncVersion: NSNumber(value: intent.revision),
                                     HKMetadataKeyWasUserEntered: true, HKMetadataKeyTimeZone: intent.payload.span.zone,
                                     Self.kindKey: intent.payload.span.kind.rawValue]
        if workout { values[HKMetadataKeyIndoorWorkout] = true }
        return values
    }

    func write(_ id: UUID, intent: ExportIntent) async throws {
        let span = intent.payload.span
        let quantity = HKQuantity(unit: .meter(), doubleValue: Double(intent.payload.meters))
        let sample = HKQuantitySample(type: distance, quantity: quantity, start: span.start, end: span.end,
                                      metadata: metadata(id, intent, workout: false))
        if span.kind != .workout {
            try await store.save(sample)
            return
        }
        let config = HKWorkoutConfiguration()
        config.activityType = .rowing
        config.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: nil)
        // A partial attempt may already have replaced the standalone quantity.
        // In that case associate the exact saved object with its existing UUID.
        var associated = sample
        if let prior = try await single(distance, id: id, workout: false) as? HKQuantitySample {
            let (revision, existingSpan) = try fields(prior)
            if revision == intent.revision {
                guard prior.quantity.compare(quantity) == .orderedSame, existingSpan == span else { throw ExportFailure("Conflicting distance revision.") }
                associated = prior
            }
        }
        do {
            try await builder.beginCollection(at: span.start)
            try await builder.addMetadata(metadata(id, intent, workout: true))
            try await builder.addSamples([associated])
            try await builder.endCollection(at: span.end)
        } catch {
            builder.discardWorkout()
            throw error
        }
        // Finishing can commit even when the result is unavailable. The journal
        // stays pending until source, versions, meters and association agree.
        _ = try await builder.finishWorkout()
    }

    func remove(_ id: UUID, workout: Bool) async throws {
        var objects: [HKObject] = []
        if workout, let w = try await single(workouts, id: id, workout: true) { objects.append(w) }
        if let d = try await single(distance, id: id, workout: false) { objects.append(d) }
        if !objects.isEmpty { try await store.delete(objects) }
    }
}
