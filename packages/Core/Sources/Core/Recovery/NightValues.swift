import Foundation

/// The numbers kept for one night. A missing one is `nil`, never 0.
public struct NightValues: Hashable, Codable, Sendable {
    /// The local date of waking up.
    public let day: LocalDate
    /// `nil` if the source missed part of the night.
    public let hoursAsleep: Double?
    /// The source missed part of the night, so its readings count but its hours don't.
    public let missedSleep: Bool
    /// Naps recorded on `day`, so far.
    public let napHours: Double
    /// Median RMSSD of the night's beat series, in milliseconds.
    public let rmssd: Double?
    /// Mean of the night's SDNN readings, in milliseconds. A different scale from RMSSD.
    public let sdnn: Double?
    /// Beats a minute while asleep.
    public let sleepingHeartRate: Double?

    public init(
        day: LocalDate, hoursAsleep: Double?, missedSleep: Bool = false, napHours: Double = 0,
        rmssd: Double?, sdnn: Double?, sleepingHeartRate: Double?
    ) {
        self.day = day
        self.hoursAsleep = missedSleep ? nil : hoursAsleep
        self.missedSleep = missedSleep
        self.napHours = napHours
        self.rmssd = rmssd
        self.sdnn = sdnn
        self.sleepingHeartRate = sleepingHeartRate
    }

    /// The night with its naps. `nil` if the night's own hours are unknown.
    public var hoursWithNaps: Double? { hoursAsleep.map { $0 + napHours } }

    /// Each number comes from one source: the first in the preferred order that has enough
    /// readings. Samples from outside the night are ignored, so a whole day can be passed in.
    public init(
        night: SleepNight, beats: [BeatSeries], sdnn: [Reading], heartRate: [Reading],
        config: RecoveryConfig = RecoveryConfig()
    ) {
        let window = night.start...night.readingsEnd
        self.init(
            day: night.day,
            hoursAsleep: night.hoursAsleep,
            missedSleep: night.missedSleep,
            napHours: night.napHours,
            rmssd: Self.firstUsable(beats.filter { window.contains($0.start) }, by: \.source, config) {
                median($0.compactMap { $0.rmssd(config) })
            },
            sdnn: Self.firstUsable(
                sdnn.filter { window.contains($0.time) && $0.isUsable }, by: \.source, config
            ) { mean($0.map(\.value)) },
            sleepingHeartRate: Self.firstUsable(
                heartRate.filter { sample in
                    // The window is only a quick first test: every time asleep is inside it.
                    window.contains(sample.time) && sample.isUsable
                        && night.asleep.contains { $0.contains(sample.time) }
                }, by: \.source, config
            ) { samples in
                // The watch samples more often when you move, so average short bins first.
                let bins = Dictionary(grouping: samples) {
                    Int($0.time.timeIntervalSince(night.start) / (config.heartRateBinMinutes * 60))
                }
                guard bins.count >= config.minHeartRateBins else { return nil }
                return mean(bins.sorted { $0.key < $1.key }.compactMap { mean($0.value.map(\.value)) })
            })
    }

    private static func firstUsable<Sample>(
        _ samples: [Sample], by source: (Sample) -> SampleSource, _ config: RecoveryConfig,
        value: ([Sample]) -> Double?
    ) -> Double? {
        for (_, group) in Dictionary(grouping: samples, by: source)
            .sorted(by: { config.rank($0.key) < config.rank($1.key) })
        {
            if let result = value(group) { return result }
        }
        return nil
    }
}

extension Reading {
    fileprivate var isUsable: Bool { value.isFinite && value > 0 }
}

func mean(_ values: [Double]) -> Double? {
    values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
}

private func median(_ values: [Double]) -> Double? {
    let sorted = values.sorted()
    let middle = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[middle] : mean(Array(sorted.dropFirst(middle - 1).prefix(2)))
}
