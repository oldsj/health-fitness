#if os(watchOS)
    import CoreLocation
    import Foundation
    import HealthKit
    import RunFollowing

    /// What the recorder asks for, and what it writes to Health.
    struct RunHealth: Sendable {
        let store = HKHealthStore()
        /// On every workout, beside our own IDs. The test app marks its workouts as tests with it.
        let metadata: [String: any Sendable]

        static let distance = HKQuantityType(.distanceWalkingRunning)
        static let heartRate = HKQuantityType(.heartRate)
        static let effort = HKQuantityType(.workoutEffortScore)
        /// On our workouts: the ID of the pick.
        static let pickKey = "PickID"

        /// The distance is only written for a run that is rebuilt from its log.
        static let toShare: Set<HKSampleType> = [
            .workoutType(), HKSeriesType.workoutRoute(), effort, distance,
        ]
        static let toRead: Set<HKObjectType> = [
            .workoutType(), HKSeriesType.workoutRoute(), heartRate, distance,
            HKQuantityType(.activeEnergyBurned),
        ]

        // MARK: Access

        func needsToAsk() async -> Bool {
            let status = try? await store.statusForAuthorizationRequest(
                toShare: Self.toShare, read: Self.toRead)
            return status == .shouldRequest || CLLocationManager().authorizationStatus == .notDetermined
        }

        /// Returns whether runs can be saved to Health.
        func ask() async -> Bool {
            guard HKHealthStore.isHealthDataAvailable() else { return false }
            try? await store.requestAuthorization(toShare: Self.toShare, read: Self.toRead)
            return store.authorizationStatus(for: .workoutType()) == .sharingAuthorized
        }

        /// Asks once, and waits for the answer. Returns whether a route can be recorded.
        @MainActor
        func askForLocation() async -> Bool {
            let manager = CLLocationManager()
            if manager.authorizationStatus == .notDetermined {
                let session = CLServiceSession(authorization: .whenInUse)
                defer { session.invalidate() }
                // After a minute the run starts without an answer, and so without a route.
                for _ in 0..<240 where manager.authorizationStatus == .notDetermined {
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            return [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
        }

        // MARK: Workouts

        /// The same for the workout of a session and for one rebuilt from the log.
        func metadata(for script: RunScript) -> [String: any Sendable] {
            var all = metadata
            all[HKMetadataKeyExternalUUID] = script.id.uuidString
            all[HKMetadataKeySyncIdentifier] = script.id.uuidString
            all[HKMetadataKeySyncVersion] = 1
            all[HKMetadataKeyIndoorWorkout] = script.isIndoor
            if let pick = script.pickID { all[Self.pickKey] = pick.uuidString }
            return all
        }

        /// One segment for each part, so that other apps can see them too.
        func segments(of history: RunHistory) -> [HKWorkoutEvent] {
            let record = history.record
            return record.parts.compactMap { result in
                let start = history.date(atSeconds: result.from.seconds)
                let end = min(history.date(atSeconds: result.to.seconds), record.endedAt)
                guard end > start else { return nil }
                return HKWorkoutEvent(
                    type: .segment, dateInterval: DateInterval(start: start, end: end),
                    metadata: [
                        "PartRole": result.part.role.rawValue, "PartNumber": result.part.number,
                        "PartResult": result.result.rawValue,
                    ])
            }
        }

        func workout(of run: UUID) async throws -> HKWorkout? {
            let ours = NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForObjects(from: HKSource.default()),
                HKQuery.predicateForObjects(
                    withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [run.uuidString]),
            ])
            return try await HKSampleQueryDescriptor(
                predicates: [.workout(ours)], sortDescriptors: [], limit: 1
            ).result(for: store).first
        }

        /// Saves a run without its session: start, end, pauses, parts and distance. No route and no heart rate.
        ///
        /// A run that is there already stays as it is. It has more than this one would.
        func save(rebuilt history: RunHistory) async throws {
            guard try await workout(of: history.script.id) == nil else { return }
            let record = history.record
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .running
            configuration.locationType = record.isIndoor ? .indoor : .outdoor
            let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
            do {
                try await builder.beginCollection(at: record.startedAt)
                try await builder.addMetadata(metadata(for: history.script))
                let pauses = history.pauses.flatMap { pause in
                    [(HKWorkoutEventType.pause, pause.start), (.resume, pause.end)].map {
                        HKWorkoutEvent(
                            type: $0.0, dateInterval: DateInterval(start: $0.1, duration: 0), metadata: nil)
                    }
                }
                let events = pauses + segments(of: history)
                if !events.isEmpty { try await builder.addWorkoutEvents(events) }
                if let km = record.km, store.authorizationStatus(for: Self.distance) == .sharingAuthorized {
                    let distance = HKQuantity(unit: .meterUnit(with: .kilo), doubleValue: km)
                    try await builder.addSamples([
                        HKQuantitySample(
                            type: Self.distance, quantity: distance, start: record.startedAt,
                            end: record.endedAt)
                    ])
                }
                try await builder.endCollection(at: record.endedAt)
                _ = try await builder.finishWorkout()
            } catch {
                builder.discardWorkout()
                throw error
            }
        }

        /// How hard the run was, from 1 to 10, on its workout.
        func rate(_ run: UUID, effort: Int) async throws {
            guard let workout = try await workout(of: run) else { throw HKError(.errorNoData) }
            let sample = HKQuantitySample(
                type: Self.effort,
                quantity: HKQuantity(unit: .appleEffortScore(), doubleValue: Double(effort)),
                start: workout.startDate, end: workout.endDate)
            try await store.relateWorkoutEffortSample(sample, with: workout, activity: nil)
        }
    }
#endif
