#if os(watchOS)
    import CoreLocation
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
            Recorder(
                in: .applicationSupportDirectory, metadata: [HealthReader.testKey: true],
                hasRecord: { seconds(of: $0.uuidString) != nil },
                save: { UserDefaults.standard.set([$0.id.uuidString: $0.activeSeconds], forKey: secondsKey) })
        }

        nonisolated private static let secondsKey = "s10.seconds"
        nonisolated private static let crashKey = "s10.crash"

        /// How long the run was without its pauses, by our own log.
        nonisolated static func seconds(of run: String?) -> Double? {
            run.flatMap { UserDefaults.standard.dictionary(forKey: secondsKey)?[$0] as? Double }
        }

        nonisolated static var lastCrash: Date? {
            UserDefaults.standard.object(forKey: crashKey) as? Date
        }

        static func crash() -> Never {
            UserDefaults.standard.set(Date.now, forKey: crashKey)
            UserDefaults.standard.synchronize()
            fatalError("The owner asked for this crash")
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
            /// Our runs at that time, whatever their IDs are.
            var copies: Int
            var hasRoute: Bool
            /// Whether the route goes on after "Crash now". `nil` without a crash in this run.
            var hasRouteAfterCrash: Bool?
            var hasHeartRate: Bool
            var parts: Int
            /// How much longer the run is in Health than in our log, without the pauses.
            var secondsOff: Double?
            /// The longest time in which nothing measured the distance, outside the pauses. Long ones come from
            /// a wrist that is down, or from a crash.
            var longestGap: Double
            /// How much more or less distance than Apple's app. `nil` without a run of theirs.
            var percentOff: Double?

            var line: String {
                func word(_ yes: Bool) -> String { yes ? "yes" : "no" }
                let distance =
                    percentOff.map {
                        "distance \($0.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always())))% against Apple's"
                    }
                    ?? "no run of Apple's app to compare"
                let time = secondsOff.map {
                    "time \($0.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always()))) s against our log"
                }
                return [
                    "\(copies) in Health", "route \(word(hasRoute))",
                    hasRouteAfterCrash.map { "after the crash \(word($0))" },
                    "heart rate \(word(hasHeartRate))", "\(parts) parts", time,
                    "longest \(Int(longestGap)) s without distance", distance,
                ].compactMap(\.self).joined(separator: ", ")
            }

            var passes: Bool {
                copies == 1 && hasRoute && hasRouteAfterCrash != false && hasHeartRate
                    && abs(secondsOff ?? 0) <= 5 && percentOff.map { abs($0) <= 3 } ?? false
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
            let inOurs = HKQuery.predicateForObjects(from: ours)
            // Only when the points were, never where.
            var points: [Date] = []
            for route in try await samples([.workoutRoute(inOurs)]) {
                for try await point in HKWorkoutRouteQueryDescriptor(route).results(for: store) {
                    points.append(point.timestamp)
                }
            }
            let crash = RecorderTest.lastCrash.flatMap { crash in
                ours.startDate < crash && crash < ours.endDate ? crash : nil
            }
            let measured = try await samples([.quantitySample(type: Self.distance, predicate: inOurs)])
                .map { DateInterval(start: $0.startDate, end: $0.endDate) }
            return RecorderCheck(
                copies: runs.count {
                    $0.metadata?[Self.testKey] != nil && $0.startDate < ours.endDate
                        && $0.endDate > ours.startDate
                },
                hasRoute: !points.isEmpty,
                hasRouteAfterCrash: crash.map { crash in points.contains { $0 > crash + 10 } },
                hasHeartRate: ours.statistics(for: Self.heartRate) != nil,
                parts: (ours.workoutEvents ?? []).count { $0.type == .segment },
                secondsOff: RecorderTest.seconds(of: id(ours)).map { ours.duration - $0 },
                longestGap: longestGap(in: measured, of: ours),
                percentOff: apples.map { (km(ours) / km($0) - 1) * 100 })
        }

        /// The longest time of a run without a sample, leaving out the times with a pause in them.
        private func longestGap(in samples: [DateInterval], of run: HKWorkout) -> Double {
            let pauses = (run.workoutEvents ?? []).filter { $0.type == .pause }.map(\.dateInterval.start)
            var (last, longest) = (run.startDate, 0.0)
            for sample in samples.sorted() + [DateInterval(start: run.endDate, duration: 0)] {
                if !pauses.contains(where: { last <= $0 && $0 <= sample.start }) {
                    longest = max(longest, sample.start.timeIntervalSince(last))
                }
                last = max(last, sample.end)
            }
            return longest
        }
    }
#endif
