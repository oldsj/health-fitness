import Foundation

/// RMSSD and SDNN are on different scales. Each is only ever compared with itself.
public enum HRVMeasure: String, Hashable, Codable, Sendable, CaseIterable {
    /// In order of preference.
    case rmssd, sdnn
}

/// The user's own recent normal for one input.
public struct Baseline: Hashable, Codable, Sendable {
    /// For HRV this is the mean of the natural logs, so `exp(mean)` is in milliseconds.
    public let mean: Double
    /// Population standard deviation, of the natural logs for HRV.
    public let sd: Double
    public let nights: Int

    public init(mean: Double, sd: Double, nights: Int) {
        self.mean = mean
        self.sd = sd
        self.nights = nights
    }

    fileprivate init?(_ values: [Double]) {
        guard let mean = Core.mean(values) else { return nil }
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        self.init(mean: mean, sd: variance.squareRoot(), nights: values.count)
    }
}

public struct RecoveryBaselines: Hashable, Codable, Sendable {
    public let rmssd: Baseline?
    public let sdnn: Baseline?
    public let heartRate: Baseline?
    /// Hours asleep with naps.
    public let sleep: Baseline?

    public init(rmssd: Baseline?, sdnn: Baseline?, heartRate: Baseline?, sleep: Baseline? = nil) {
        self.rmssd = rmssd
        self.sdnn = sdnn
        self.heartRate = heartRate
        self.sleep = sleep
    }

    /// From the calendar days before `day`. The night of `day` itself is left out.
    public init(
        for day: LocalDate, nights: [NightValues], config: RecoveryConfig = RecoveryConfig()
    ) {
        let recent = nights.filter { (1...max(1, config.baselineDays)).contains(day.days(since: $0.day)) }
        self.init(
            rmssd: Baseline(recent.compactMap { $0.lnHRV(.rmssd) }),
            sdnn: Baseline(recent.compactMap { $0.lnHRV(.sdnn) }),
            heartRate: Baseline(recent.compactMap(\.sleepingHeartRate)),
            sleep: Baseline(recent.compactMap(\.hoursWithNaps)))
    }

    /// The most behind any of them. A score needs `minBaselineNights`.
    public var nights: Int { [rmssd, sdnn, heartRate, sleep].compactMap { $0?.nights }.max() ?? 0 }

    public func hrv(_ measure: HRVMeasure) -> Baseline? {
        switch measure {
        case .rmssd: rmssd
        case .sdnn: sdnn
        }
    }
}

/// What `derive` keeps about past nights, so that `decide` needs only last night.
public struct RecoveryHistory: Hashable, Codable, Sendable {
    public let baselines: RecoveryBaselines
    /// The nights of the last 7 days, for the trend and the sleep part of the score. They have
    /// dates, so the window can move on by itself when the history is a few days old.
    public let recentNights: [NightValues]
    /// The scores of the last 2 days that had one, each against its own baseline.
    public let recentScores: [RecoveryScore]

    public init(
        baselines: RecoveryBaselines, recentNights: [NightValues], recentScores: [RecoveryScore]
    ) {
        self.baselines = baselines
        self.recentNights = recentNights
        self.recentScores = recentScores
    }

    /// - Parameters:
    ///   - day: The morning this is for. In the evening, pass tomorrow. Nights from `day` on
    ///     are left out, so a night is never compared with itself.
    ///   - nights: At least the last `baselineDays` + 2 days. More is fine.
    public init(
        for day: LocalDate, nights: [NightValues], config: RecoveryConfig = RecoveryConfig()
    ) {
        let past = nights.filter { $0.day < day }.sorted { $0.day < $1.day }
        self.init(
            baselines: RecoveryBaselines(for: day, nights: past, config: config),
            recentNights: past.filter { day.days(since: $0.day) <= config.trendDays },
            recentScores: past.filter { day.days(since: $0.day) <= 2 }.compactMap { night in
                RecoveryScore(
                    night: night, before: past,
                    baselines: RecoveryBaselines(for: night.day, nights: past, config: config),
                    config: config)
            })
    }
}

extension NightValues {
    func lnHRV(_ measure: HRVMeasure) -> Double? {
        let value =
            switch measure {
            case .rmssd: rmssd
            case .sdnn: sdnn
            }
        return value.flatMap { $0 > 0 ? log($0) : nil }
    }
}
