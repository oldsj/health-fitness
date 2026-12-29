import Core
import Foundation
import HealthKit
import RunFollowing
import Store

/// Read only while the page is open. A missing permission or an incomplete import leaves the saved
/// summary intact. Neither a route nor a new request for access is needed.
public struct RunReadings: Sendable {
    public struct Pulse: Identifiable, Sendable {
        public let minute: Int
        public let bpm: Int
        public var id: Int { minute }
    }

    public let pulse: [Pulse]
    public let splits: [RunSession.Split]

    public static func read(_ run: FinishedRun, each: Double) async throws -> Self? {
        guard let id = run.workoutID else { return nil }
        let store = HKHealthStore()
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForObject(with: id))], sortDescriptors: [], limit: 1)
        guard let workout = try await query.result(for: store).first,
            workout.workoutActivityType == .running
        else { return nil }

        // Some apps don't associate heart samples with the workout. Use the same interval as the import.
        let span = DateInterval(start: workout.startDate, end: workout.endDate)
        let readings = (try? await HealthKitNights(store).heartRate(during: span)) ?? []
        let minutes = Dictionary(
            grouping: readings.filter {
                $0.time >= span.start && $0.time < span.end && $0.value > 0
            }
        ) { Int($0.time.timeIntervalSince(span.start) / 60) }
        let pulse = minutes.map { minute, samples in
            let average = samples.reduce(0) { $0 + $1.value } / Double(samples.count)
            return Pulse(minute: minute + 1, bpm: Int(average.rounded()))
        }.sorted { $0.minute < $1.minute }

        var splits: [RunSession.Split] = []
        if run.savedSplits.isEmpty, let km = run.km, km > each, !Task.isCancelled {
            splits = (try? await distances(workout, in: store, km: km, each: each)) ?? []
        }
        return Self(pulse: pulse, splits: splits)
    }

    private static func distances(
        _ workout: HKWorkout, in store: HKHealthStore, km: Double, each: Double
    ) async throws -> [RunSession.Split] {
        let pauses = pauses(in: workout)
        func active(_ end: Date) -> Double {
            let elapsed = DateInterval(start: workout.startDate, end: end)
            return elapsed.duration
                - pauses.reduce(0) { $0 + ($1.intersection(with: elapsed)?.duration ?? 0) }
        }
        // A duration without the events can't tell us which split held the pause.
        guard abs(active(workout.endDate) - workout.duration) < 1 else { return [] }
        let samples = HKQuantitySeriesSampleQueryDescriptor(
            predicate: .quantitySample(
                type: HKQuantityType(.distanceWalkingRunning),
                predicate: HKQuery.predicateForObjects(from: workout)))
        var marks: [RunMark] = []
        for try await sample in samples.results(for: store) {
            let end = sample.dateInterval.end
            guard end > workout.startDate, end <= workout.endDate else { continue }
            let distance = sample.quantity.doubleValue(for: .meterUnit(with: .kilo))
            marks.append(RunMark(seconds: active(end), km: distance))
        }
        // A single total or a partial series doesn't give split times.
        guard marks.count > 1 else { return [] }
        marks.sort { $0.seconds < $1.seconds }
        var total = 0.0
        for index in marks.indices {
            total += marks[index].km
            marks[index].km = total
        }
        guard abs(total - km) < 0.01 else { return [] }
        marks[marks.count - 1].seconds = workout.duration
        let splits = FinishedRun.splits(each: each, marks: marks)
        return splits.count > 1 ? splits : []
    }

    private static func pauses(in workout: HKWorkout) -> [DateInterval] {
        var result: [DateInterval] = []
        var start: Date?
        for event in workout.workoutEvents ?? [] {
            let date = event.dateInterval.start
            switch event.type {
            case .pause, .motionPaused: start = start ?? date
            case .resume, .motionResumed:
                if let start, date > start { result.append(DateInterval(start: start, end: date)) }
                start = nil
            default: break
            }
        }
        if let start, workout.endDate > start {
            result.append(DateInterval(start: start, end: workout.endDate))
        }
        return result
    }
}
