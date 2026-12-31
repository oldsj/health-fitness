import Core
import Foundation
import HealthKit

/// Reads nights from Apple Health, on the phone and on the watch.
public struct HealthKitNights: NightSource {
    private static let sleep = HKCategoryType(.sleepAnalysis)
    private static let beats = HKSeriesType.heartbeat()
    private static let sdnn = HKQuantityType(.heartRateVariabilitySDNN)
    private static let heartRate = HKQuantityType(.heartRate)
    /// What to ask the user for.
    public static let types: Set<HKObjectType> = [sleep, beats, sdnn, heartRate]

    private let store: HKHealthStore

    public init(_ store: HKHealthStore) { self.store = store }

    public func sleep(from: Date, to: Date) async throws -> [SleepSegment] {
        let time = HKQuery.predicateForSamples(withStart: from, end: to)
        return try await HKSampleQueryDescriptor(
            predicates: [.categorySample(type: Self.sleep, predicate: time)], sortDescriptors: []
        ).result(for: store).compactMap { sample in
            guard let stage = SleepStage(sample) else { return nil }
            let zone = (sample.metadata?[HKMetadataKeyTimeZone] as? String).flatMap(
                TimeZone.init(identifier:))
            return SleepSegment(
                source: SampleSource(sample), stage: stage, start: sample.startDate, end: sample.endDate,
                timeZone: zone ?? .current)
        }
    }

    public func beats(during night: DateInterval) async throws -> [BeatSeries] {
        let found = try await HKSampleQueryDescriptor(
            predicates: [.heartbeatSeries(Self.during(night))], sortDescriptors: []
        ).result(for: store)
        var result: [BeatSeries] = []
        for series in found {
            var beats: [Beat] = []
            for try await beat in HKHeartbeatSeriesQueryDescriptor(series).results(for: store) {
                beats.append(Beat(time: beat.timeIntervalSinceStart, afterGap: beat.precededByGap))
            }
            result.append(BeatSeries(source: SampleSource(series), start: series.startDate, beats: beats))
        }
        return result
    }

    public func sdnn(during night: DateInterval) async throws -> [Reading] {
        try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: Self.sdnn, predicate: Self.during(night))],
            sortDescriptors: []
        ).result(for: store).map {
            Reading(
                source: SampleSource($0), time: $0.startDate,
                value: $0.quantity.doubleValue(for: .secondUnit(with: .milli)))
        }
    }

    /// One sample can hold many readings, and its own value is then only their average.
    public func heartRate(during night: DateInterval) async throws -> [Reading] {
        let readings = HKQuantitySeriesSampleQueryDescriptor(
            predicate: .quantitySample(type: Self.heartRate, predicate: Self.during(night)),
            options: .includeSample
        ).results(for: store)
        var result: [Reading] = []
        for try await reading in readings {
            guard let sample = reading.sample else { continue }
            result.append(
                Reading(
                    source: SampleSource(sample), time: reading.dateInterval.start,
                    value: reading.quantity.doubleValue(for: .count().unitDivided(by: .minute()))))
        }
        return result
    }

    /// Two kinds in one question, as in `changes`: the user was asked about both at once.
    public func readings(from: Date, to: Date) async throws -> [NightReading] {
        let time = Self.during(DateInterval(start: from, end: to))
        let types: [HKSampleType] = [Self.beats, Self.sdnn]
        return try await HKSampleQueryDescriptor(
            predicates: types.map { .sample(type: $0, predicate: time) }, sortDescriptors: []
        ).result(for: store).map {
            NightReading(id: $0.uuid.uuidString, start: $0.startDate, end: $0.endDate)
        }
    }

    private static func during(_ night: DateInterval) -> NSPredicate {
        HKQuery.predicateForSamples(withStart: night.start, end: night.end)
    }

    // MARK: Changes

    public func bookmark(from: Date) async throws -> Data {
        try await changes(after: nil, from: from).bookmark
    }

    public func changes(since bookmark: Data, from: Date) async throws -> NightChanges {
        try await changes(
            after: NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: bookmark), from: from
        )
    }

    /// Without heart rate, which comes in all day long. `NightImport` looks for that of last night by itself.
    private func changes(after anchor: HKQueryAnchor?, from: Date) async throws -> NightChanges {
        let time = HKQuery.predicateForSamples(withStart: from, end: nil)
        let types: [HKSampleType] = [Self.sleep, Self.beats, Self.sdnn]
        let result = try await HKAnchoredObjectQueryDescriptor(
            predicates: types.map { .sample(type: $0, predicate: time) }, anchor: anchor
        ).result(for: store)
        return NightChanges(
            added: result.addedSamples.map(\.startDate).min(), hasDeleted: !result.deletedObjects.isEmpty,
            bookmark: try NSKeyedArchiver.archivedData(
                withRootObject: result.newAnchor, requiringSecureCoding: true))
    }

    public func sharedFrom() async throws -> Date? {
        try await store.earliestAuthorizedSampleDate(for: Self.types).values.max()
    }

    public func oldest() async throws -> Date? {
        try await HKSampleQueryDescriptor(
            predicates: [.categorySample(type: Self.sleep)], sortDescriptors: [SortDescriptor(\.startDate)],
            limit: 1
        ).result(for: store).first?.startDate
    }
}

extension SampleSource {
    /// Without the source's name, which often has the owner's first name in it.
    fileprivate init(_ sample: HKSample) {
        let device = sample.sourceRevision.productType ?? sample.device?.model ?? ""
        self.init(
            id: sample.sourceRevision.source.bundleIdentifier,
            isWatch: device.lowercased().hasPrefix("watch"))
    }
}

extension SleepStage {
    fileprivate init?(_ sample: HKCategorySample) {
        switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
        case .inBed: self = .inBed
        case .awake: self = .awake
        case .asleepCore: self = .core
        case .asleepDeep: self = .deep
        case .asleepREM: self = .rem
        case .asleepUnspecified: self = .unspecified
        // A stage that came later. Whether it is sleep isn't known.
        default: return nil
        }
    }
}
