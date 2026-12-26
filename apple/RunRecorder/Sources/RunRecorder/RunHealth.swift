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
        /// All of `toShare` too: when a type is asked for only to write it, Health forgets that it may be read. The
        /// app then asks for that again, and Health forgets the other one.
        static let toRead: Set<HKObjectType> = [
            .workoutType(), HKSeriesType.workoutRoute(), heartRate, distance, effort,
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

        /// A route builder without this permission can spoil the workout that it belongs to.
        var canSaveRoute: Bool {
            store.authorizationStatus(for: HKSeriesType.workoutRoute()) == .sharingAuthorized
        }

        // MARK: Workouts

        /// The same for the workout of a session and for one rebuilt from the log.
        ///
        /// - Parameter timeZone: The one of the log, from the start. The run can be saved somewhere else.
        func metadata(for script: RunScript, in timeZone: String) -> [String: any Sendable] {
            var all = metadata
            all[HKMetadataKeyExternalUUID] = script.id.uuidString
            all[HKMetadataKeySyncIdentifier] = script.id.uuidString
            all[HKMetadataKeySyncVersion] = 1
            all[HKMetadataKeyIndoorWorkout] = script.isIndoor
            all[HKMetadataKeyTimeZone] = timeZone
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

        /// The pauses in our log that the builder doesn't have. It can miss one that the run ended in, or one
        /// from around a crash, and Health would count it as running.
        func pauses(of history: RunHistory, notIn known: [HKWorkoutEvent] = []) -> [HKWorkoutEvent] {
            history.pauses.flatMap { pause in
                [(HKWorkoutEventType.pause, pause.start), (.resume, pause.end)].compactMap { type, date in
                    let isKnown = known.contains {
                        $0.type == type && abs($0.dateInterval.start.timeIntervalSince(date)) < 2
                    }
                    return isKnown
                        ? nil
                        : HKWorkoutEvent(
                            type: type, dateInterval: DateInterval(start: date, duration: 0), metadata: nil)
                }
            }
        }

        /// All that Health has of a run, the one that was saved first in front.
        func workouts(of run: UUID) async throws -> [HKWorkout] {
            let ours = NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForObjects(from: HKSource.default()),
                HKQuery.predicateForObjects(
                    withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [run.uuidString]),
            ])
            return try await HKSampleQueryDescriptor(predicates: [.workout(ours)], sortDescriptors: [])
                .result(for: store).sorted { version($0) < version($1) }
        }

        private func version(_ workout: HKWorkout) -> Int {
            workout.metadata?[HKMetadataKeySyncVersion] as? Int ?? 0
        }

        /// Health may end a workout at its last sample, a little before our last line.
        private func isWhole(_ workout: HKWorkout, _ history: RunHistory) -> Bool {
            workout.endDate >= history.lastLineAt.addingTimeInterval(-30)
        }

        /// Whether Health has the run up to the last line of this log. An error says nothing about that.
        func hasAll(of history: RunHistory) async throws -> Bool {
            try await workouts(of: history.script.id).contains { isWhole($0, history) }
        }

        /// Saves a run, unless Health has all of it already.
        ///
        /// When the watch shuts down in a run, Health saves the open recording by itself, with our metadata and
        /// up to that moment. If that reaches the last line of the log, it stays: it has the route and the heart
        /// rate, and a copy from the log hasn't. If the run went on after it, it goes, but not before the whole
        /// run is there.
        ///
        /// - Parameters:
        ///   - isFirstTry: Health can't have it yet. It can't be asked while the watch is locked, and takes a new
        ///     workout even then.
        ///   - version: For a workout that is the first one. A copy from the log needs a higher one than the
        ///     recording has from its start, because Health may still save that by itself.
        @MainActor
        func saveOnce(
            _ history: RunHistory, isFirstTry: Bool = false, version first: Int = 1,
            as save: ([String: any Sendable]) async throws -> Void
        ) async throws {
            let run = history.script.id
            var there = isFirstTry ? [] : try await workouts(of: run)
            if !there.contains(where: { isWhole($0, history) }) {
                var metadata = metadata(for: history.script, in: history.record.timeZone)
                // Health lets a higher version take the place of a lower one.
                metadata[HKMetadataKeySyncVersion] = max(first, (there.map(version).max() ?? 0) + 1)
                try await save(metadata)
                if there.isEmpty { return }
                there = try await workouts(of: run)
            }
            guard let whole = there.first(where: { isWhole($0, history) }) else {
                throw HKError(.errorNoData)
            }
            try await delete(there.filter { $0.uuid != whole.uuid })
        }

        /// Takes a run out of Health that the user doesn't want. Only ours, and only this one.
        func delete(_ run: UUID) async throws { try await delete(workouts(of: run)) }

        private func delete(_ workouts: [HKWorkout]) async throws {
            for workout in workouts {
                // The route shows where someone was, and would stay without its workout.
                let routes = try await HKSampleQueryDescriptor(
                    predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))],
                    sortDescriptors: []
                ).result(for: store)
                try await store.delete((routes as [HKObject]) + [workout])
            }
        }

        /// Saves a run without its session: start, end, pauses, parts and distance. No route and no heart rate.
        /// Only call it when it is sure that no session has the run anymore.
        @MainActor
        func save(rebuilt history: RunHistory) async throws {
            try await saveOnce(history, version: 2) { try await save(rebuilt: history, with: $0) }
        }

        private func save(rebuilt history: RunHistory, with metadata: [String: any Sendable]) async throws {
            let record = history.record
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .running
            configuration.locationType = record.isIndoor ? .indoor : .outdoor
            let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
            do {
                try await builder.beginCollection(at: record.startedAt)
                try await builder.addMetadata(metadata)
                let events = pauses(of: history) + segments(of: history)
                if !events.isEmpty { try await builder.addWorkoutEvents(events) }
                if let km = record.km, store.authorizationStatus(for: Self.distance) == .sharingAuthorized {
                    let distance = HKQuantity(unit: .meterUnit(with: .kilo), doubleValue: km)
                    try await builder.addSamples([
                        HKQuantitySample(
                            type: Self.distance, quantity: distance, start: record.startedAt,
                            end: record.endedAt,
                            metadata: [
                                HKMetadataKeySyncIdentifier: Self.distanceID(of: history.script.id),
                                // The one of a later try takes the place of an earlier one.
                                HKMetadataKeySyncVersion: Int(Date.now.timeIntervalSince1970),
                            ])
                    ])
                }
                try await builder.endCollection(at: record.endedAt)
                try await Rehearsal.reach(.rebuilding)
                _ = try await builder.finishWorkout()
                try? await Rehearsal.reach(.rebuilt)
            } catch {
                builder.discardWorkout()
                // Discarding leaves the samples in Health, where they would count without their run.
                let left = NSCompoundPredicate(andPredicateWithSubpredicates: [
                    HKQuery.predicateForObjects(from: HKSource.default()),
                    HKQuery.predicateForObjects(
                        withMetadataKey: HKMetadataKeySyncIdentifier,
                        allowedValues: [Self.distanceID(of: history.script.id)]),
                ])
                _ = try? await store.deleteObjects(of: Self.distance, predicate: left)
                throw error
            }
        }

        private static func distanceID(of run: UUID) -> String { "\(run.uuidString).distance" }

        /// How hard the run was, from 1 to 10, on its workout.
        func rate(_ run: UUID, effort: Int) async throws {
            guard let workout = try await workouts(of: run).first else { throw HKError(.errorNoData) }
            let sample = HKQuantitySample(
                type: Self.effort,
                quantity: HKQuantity(unit: .appleEffortScore(), doubleValue: Double(effort)),
                start: workout.startDate, end: workout.endDate)
            try await store.relateWorkoutEffortSample(sample, with: workout, activity: nil)
        }
    }
#endif
