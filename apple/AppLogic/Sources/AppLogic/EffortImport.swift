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
    /// What a row can't say. Only for this phone.
    public struct Progress: Codable, Equatable, Sendable {
        /// How often Health gave an error for a run without a row, or didn't have it.
        var misses: [String: Int] = [:]
        /// Runs whose samples didn't add up, and that get one more look.
        var again: Set<String> = []
        /// Distances came in for these days since the last time, so their runs get another chance.
        var changed: Set<LocalDate> = []
        /// All of them do.
        var isAllChanged = false

        /// For someone who sees that something is missing.
        public mutating func readAgain() { isAllChanged = true }
        public init() {}
    }

    /// How the stretches are worked out. Raise it when `BestStretches` changes, and every run is worked out again.
    static let method = 1
    /// For so many days a run that couldn't be trusted is read again whenever the user opens the app, because more of it
    /// can still come in. After that only when some of it did.
    public static let freshDays = 3
    /// So often it asks for a run that Health has nothing about. After that only when something came in.
    static let looks = 3
    /// The name of the kind that the samples are of, as in `HealthKind`.
    static let kind = "DistanceWalkingRunning"
    /// Health has a problem. The next time is soon enough.
    static let failuresInARow = 3

    private let store: Store
    private let source: any DistanceSource
    private let file: LocalStateFile

    public init(into store: Store, from source: any DistanceSource, file: LocalStateFile) {
        (self.store, self.source, self.file) = (store, source, file)
    }

    /// - Parameters:
    ///   - days: Only the runs of so many days. `nil` is all of them.
    ///   - skipsSeen: Leaves out the runs of the last `freshDays` that were looked at before, unless something came in for
    ///     them. For when nobody is looking, or when they were just read: each one costs two questions to Health.
    ///   - onPart: Called when there is something new, every now and then and at the end.
    ///
    /// Throws if it got no further, such as while the phone is locked. So not throwing means that every run was
    /// looked at.
    @concurrent public func run(
        days: Int? = nil, skipsSeen: Bool = false, now: Date, in timeZone: TimeZone,
        onPart: @Sendable () async -> Void = {}
    ) async throws {
        guard let today = LocalMoment(now, in: timeZone)?.day else { return }
        var (failures, isNew) = (0, 0)
        /// Those that had their other look, until that is saved.
        var looked: Set<String> = []
        func saveLooked() throws {
            guard !looked.isEmpty else { return }
            try file.update { $0.efforts?.again.subtract(looked) }
            looked = []
        }
        defer { try? saveLooked() }
        let first = days.map { today.adding(days: 1 - $0) }
        for (run, isFirst) in try open(from: first, today: today, skipsSeen: skipsSeen) {
            try Task.checkCancellation()
            let id = run.id.text
            // It can be gone by now, or a copy of another one.
            guard let run = try store.read({ try $0.find(Store::Workout.self, run.id) }), run.body.counts
            else {
                continue
            }
            do {
                guard let uuid = UUID(uuidString: id), let efforts = try await efforts(uuid, run) else {
                    try missed(id)
                    continue
                }
                try Task.checkCancellation()
                if try save(efforts, now) { isNew += 1 }
                looked.insert(id)
                failures = 0
            } catch let error
                where error is CancellationError || error is HealthIsLocked || error is StoreError
            {
                throw error
            } catch {
                try missed(id)
                // One that can't be read, now or ever, doesn't hold up the rest, and says nothing about them later.
                guard isFirst else { continue }
                failures += 1
                if failures == Self.failuresInARow { throw error }
                continue
            }
            if isNew == 20 {
                isNew = 0
                try saveLooked()
                await onPart()
            }
        }
        if isNew > 0 { await onPart() }
    }

    /// Every run was looked at. One that can't be read had its chance.
    public static func isDone(_ reader: Reader, _ state: LocalState) throws -> Bool {
        try reader.runsWithoutEfforts(method: method).allSatisfy {
            state.efforts?.misses[$0.id.text] != nil
        }
    }

    /// What to look at, the newest first. Those that were asked for in vain come last.
    private func open(
        from first: LocalDate?, today: LocalDate, skipsSeen: Bool
    ) throws -> [(run: RunToRead, isFirst: Bool)] {
        let (new, notTrusted) = try store.read {
            (try $0.runsWithoutEfforts(method: Self.method), try $0.runsNotTrusted(method: Self.method))
        }
        try giveChances(new: new, notTrusted: notTrusted)
        let progress = file.state.efforts ?? Progress()
        let fresh = today.adding(days: 1 - Self.freshDays)
        let again = notTrusted.filter {
            progress.again.contains($0.id.text) || (!skipsSeen && $0.day.date >= fresh)
        }
        let all = (new + again).filter { run in first.map { run.day.date >= $0 } ?? true }
            .sorted { $0.day > $1.day }
        let misses = { (run: RunToRead) in progress.misses[run.id.text] ?? 0 }
        return all.filter { misses($0) == 0 }.map { ($0, true) }
            + all.filter {
                (1..<Self.looks).contains(misses($0)) && !(skipsSeen && $0.day.date >= fresh)
            }.map { ($0, false) }
    }

    /// Turns the days that changed into runs. A workout over midnight belongs to one day and has samples on two.
    private func giveChances(new: [RunToRead], notTrusted: [RunToRead]) throws {
        guard let progress = file.state.efforts, progress.isAllChanged || !progress.changed.isEmpty else {
            return
        }
        func isChanged(_ run: RunToRead) -> Bool {
            progress.isAllChanged
                || (-1...1).contains { progress.changed.contains(run.day.date.adding(days: $0)) }
        }
        let again = notTrusted.filter(isChanged).map(\.id.text)
        let missed = (new + notTrusted).filter(isChanged).map(\.id.text)
        try file.update { state in
            for id in missed { state.efforts?.misses[id] = nil }
            state.efforts?.again.formUnion(again)
            // More can have come in since.
            state.efforts?.changed.subtract(progress.changed)
            if progress.isAllChanged { state.efforts?.isAllChanged = false }
        }
    }

    private func missed(_ id: String) throws {
        try file.update { state in
            var progress = state.efforts ?? Progress()
            progress.misses[id, default: 0] += 1
            progress.again.remove(id)
            state.efforts = progress
        }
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
        do { return try await read(id) } catch let error as HKError
            where error.code == .errorDatabaseInaccessible
        {
            throw HealthIsLocked()
        }
    }

    private func read(_ id: UUID) async throws -> [DistanceSample]? {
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
