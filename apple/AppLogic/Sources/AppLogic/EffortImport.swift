import Core
import Foundation
import HealthKit
import Store

/// Where the distance of a run comes from, piece by piece.
public protocol DistanceSource: Sendable {
    /// What each device measured during a workout. `nil` if there is no such workout.
    func distances(of workout: UUID) async throws -> [DistanceSample]?
}

/// Works out the best stretches of every run in Health, once each, the newest first. Only on the phone.
///
/// Nothing waits for it, and nothing that it finds is in a pick. It can stop anywhere: a run without a row is what is
/// left to do, so the next time goes on from there.
public struct EffortImport: Sendable {
    /// How the stretches are worked out. Raise it when `BestStretches` changes, and every run is worked out again.
    static let method = 1
    /// For so many days a run that couldn't be trusted is read again, because more of it can still come in.
    static let freshDays = 3
    /// The phone is locked, or Health has a problem. The next time is soon enough.
    static let failuresInARow = 3

    private let store: Store
    private let source: any DistanceSource

    public init(into store: Store, from source: any DistanceSource) {
        self.store = store
        self.source = source
    }

    /// - Parameters:
    ///   - days: Only the runs of so many days. `nil` is all of them.
    ///   - onPart: Called when there is something new, every now and then and at the end.
    ///
    /// Throws if it got no further, such as while the phone is locked. So not throwing means that every run was
    /// looked at.
    @concurrent public func run(
        days: Int? = nil, now: Date, in timeZone: TimeZone, onPart: @Sendable () async -> Void = {}
    ) async throws {
        guard let today = LocalMoment(now, in: timeZone)?.day else { return }
        let open = try store.read {
            try $0.runsWithoutEfforts(
                method: Self.method, from: days.map { Day(today.adding(days: 1 - $0)) },
                fresh: Day(today.adding(days: 1 - Self.freshDays)))
        }
        var (failures, isNew) = (0, 0)
        var failure: (any Error)?
        for run in open {
            try Task.checkCancellation()
            do {
                guard let id = UUID(uuidString: run.id.text), let efforts = try await efforts(id, run) else {
                    continue
                }
                try Task.checkCancellation()
                if try save(efforts, now) { isNew += 1 }
                failures = 0
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = error
                failures += 1
                if failures == Self.failuresInARow { break }
                continue
            }
            if isNew == 20 {
                isNew = 0
                await onPart()
            }
        }
        if isNew > 0 { await onPart() }
        // One in the middle that can't be read, now or ever, doesn't hold up the rest.
        if failures > 0, let failure { throw failure }
    }

    /// No run is left to look at.
    public static func isDone(_ reader: Reader, on today: LocalDate) throws -> Bool {
        try reader.runsWithoutEfforts(method: method, fresh: Day(today)).isEmpty
    }

    /// `nil` if Health doesn't have the run, such as on a new phone where it hasn't arrived yet.
    private func efforts(_ id: UUID, _ run: Saved<Store::Workout>) async throws -> SavedRunEffort? {
        // Without a distance of its own there is nothing to hold the samples against.
        let meters = (run.body.km ?? 0) * 1000
        guard let samples = meters > 0 ? try await source.distances(of: id) : [] else { return nil }
        let best = BestStretches(samples: samples, runMeters: meters)
        return SavedRunEffort(
            workoutUUID: run.id, day: run.body.day, methodVersion: Self.method, trusted: best.isTrusted,
            indoor: run.body.indoor,
            efforts: best.times.map { .init(what: $0.key.rawValue, seconds: Double($0.value) / 1000) })
    }

    /// Returns whether anything changed. Not if the run was deleted or became a copy while it was read.
    private func save(_ efforts: SavedRunEffort, _ now: Date) throws -> Bool {
        let changed = try store.write(now: now) { writer in
            if try writer.reader.find(Store::Workout.self, efforts.workoutUUID)?.body.counts == true {
                try writer.save(efforts)
            }
        }
        return !changed.isEmpty
    }
}

/// From Apple Health. The app may already read it, for the workouts themselves, and it needs no route.
public struct HealthKitDistances: DistanceSource {
    private let store = HKHealthStore()

    public init() {}

    public func distances(of id: UUID) async throws -> [DistanceSample]? {
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForObject(with: id))], sortDescriptors: [], limit: 1)
        guard let workout = try await query.result(for: store).first else { return nil }
        let samples = HKQuantitySeriesSampleQueryDescriptor(
            predicate: .quantitySample(
                type: HKQuantityType(.distanceWalkingRunning),
                predicate: HKQuery.predicateForObjects(from: workout)),
            options: .includeSample)
        var result: [DistanceSample] = []
        for try await part in samples.results(for: store) {
            guard let sample = part.sample else { continue }
            result.append(
                DistanceSample(
                    source: SampleSource(sample), start: part.dateInterval.start, end: part.dateInterval.end,
                    meters: part.quantity.doubleValue(for: .meter())))
        }
        return result
    }
}
