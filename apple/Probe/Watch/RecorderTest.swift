#if os(watchOS)
    import Foundation
    import HealthKit
    import RunFollowing
    import RunRecorder
    import WatchKit

    /// S10: the recorder of the real app, with a session of 8 minutes and workouts marked as tests.
    @MainActor
    enum RecorderTest {
        static func recorder() -> Recorder {
            // The test app has no database. What it wants to know, it reads from Health afterwards.
            Recorder(in: .applicationSupportDirectory, metadata: [HealthReader.testKey: true]) { _ in }
        }

        /// Five cues to feel: go, ease off, go, ease off, and the end. Walking it is fine.
        static var script: RunScript {
            RunScript(
                title: "Test session", unit: .km, mostKm: 3,
                parts: [
                    .init(.warmUp, .seconds(120), target: .heartRate(atMost: 150)),
                    .init(.hard, .seconds(60), target: .feel, number: 1, of: 2),
                    .init(.recovery, .seconds(60), number: 1, of: 2),
                    .init(.hard, .seconds(60), target: .feel, number: 2, of: 2),
                    .init(.coolDown, .seconds(180)),
                ])
        }

        // The battery at the start waits on disk, because the test crashes the app.
        private static let batteryKey = "s10.battery"

        static func noteBattery() { UserDefaults.standard.set(battery, forKey: batteryKey) }

        /// In percent of a full battery since the start.
        static var batteryUsed: Int {
            max(0, Int(((UserDefaults.standard.double(forKey: batteryKey) - battery) * 100).rounded()))
        }

        private static var battery: Double {
            WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
            return Double(WKInterfaceDevice.current().batteryLevel)
        }
    }

    extension HealthReader {
        /// Our last test run beside the last one that Apple's app recorded.
        struct RecorderCheck: Sendable {
            var copies: Int
            var hasRoute: Bool
            var hasHeartRate: Bool
            var parts: Int
            /// How much more or less distance than Apple's app. `nil` without a run of theirs.
            var percentOff: Double?

            var line: String {
                func word(_ yes: Bool) -> String { yes ? "yes" : "no" }
                let distance =
                    percentOff.map {
                        "distance \($0.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always())))% against Apple's"
                    }
                    ?? "no run of Apple's app to compare"
                return
                    "\(copies) in Health, route \(word(hasRoute)), heart rate \(word(hasHeartRate)), \(parts) parts, \(distance)"
            }

            var passes: Bool {
                copies == 1 && hasRoute && hasHeartRate && percentOff.map { abs($0) <= 3 } ?? false
            }
        }

        func checkRecorder(now: Date = Date()) async throws -> RecorderCheck? {
            let recent = NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForWorkouts(with: .running),
                HKQuery.predicateForSamples(withStart: now.addingTimeInterval(-6 * 3600), end: now),
            ])
            let runs = try await samples([.workout(recent)], newestFirst: 20)
            func id(_ run: HKWorkout) -> String? { run.metadata?[HKMetadataKeyExternalUUID] as? String }
            func km(_ run: HKWorkout) -> Double {
                run.statistics(for: Self.distance)?.sumQuantity()?.doubleValue(for: .meterUnit(with: .kilo))
                    ?? 0
            }
            guard let ours = runs.first(where: { $0.metadata?[Self.testKey] != nil }) else { return nil }
            let apples = runs.first {
                $0.sourceRevision.source.bundleIdentifier.hasPrefix("com.apple.") && km($0) > 0
            }
            let routes = try await samples([.workoutRoute(HKQuery.predicateForObjects(from: ours))])
            return RecorderCheck(
                copies: runs.count { id($0) == id(ours) }, hasRoute: routes.contains { $0.count > 0 },
                hasHeartRate: ours.statistics(for: Self.heartRate) != nil,
                parts: (ours.workoutEvents ?? []).count { $0.type == .segment },
                percentOff: apples.map { (km(ours) / km($0) - 1) * 100 })
        }
    }
#endif
