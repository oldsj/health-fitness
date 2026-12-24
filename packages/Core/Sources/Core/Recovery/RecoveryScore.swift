import Foundation

public enum RecoveryBand: String, Hashable, Codable, Sendable, CaseIterable, Comparable {
    case ready, low, veryLow

    /// From good to low.
    public static func < (a: RecoveryBand, b: RecoveryBand) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// How one night compared with the user's own normal, from 1 to 100. A normal night is 70.
///
/// The two heart measures make the score. Short sleep takes something off, and long sleep adds
/// nothing.
public struct RecoveryScore: Hashable, Codable, Sendable {
    public struct Part: Hashable, Codable, Sendable {
        /// Milliseconds for HRV, beats a minute for heart rate, last night's hours with naps for
        /// sleep.
        public let value: Double
        public let baseline: Baseline
        /// Standard deviations better (above 0) or worse than normal, within the limits. For sleep
        /// it covers last night and the nights before it, and is never above 0.
        public let z: Double
    }

    /// The local date of waking up.
    public let day: LocalDate
    public let value: Int
    public let band: RecoveryBand
    public let hrv: Part?
    /// Which HRV was used, if any.
    public let hrvMeasure: HRVMeasure?
    public let heartRate: Part?
    /// `nil` if last night's hours or the usual ones are unknown. The score is then what the heart
    /// measures give.
    public let sleep: Part?
    /// How many of the nights in the sleep part were short.
    public let shortNights: Int
    /// What the band would be from the heart measures alone. `nil` without any.
    public let heartBand: RecoveryBand?
    /// The baseline is still short.
    public let isProvisional: Bool

    /// At least one of the two heart measures is missing.
    public var isPartial: Bool { hrv == nil || heartRate == nil }
    /// Short sleep is why the band is what it is: without it the day would look better.
    public var isLowFromSleep: Bool { shortNights > 0 && band > (heartBand ?? .ready) }

    /// Returns `nil` if no input has both a value and enough baseline nights.
    ///
    /// - Parameter before: Earlier nights, in any order. One that isn't there is unknown, and is
    ///   left out of the sleep part.
    public init?(
        night: NightValues, before: [NightValues] = [], baselines: RecoveryBaselines,
        config: RecoveryConfig = RecoveryConfig()
    ) {
        func part(_ value: Double, _ baseline: Baseline?, minSD: Double, sign: Double, raw: Double) -> Part? {
            guard let baseline, baseline.nights >= config.minBaselineNights else { return nil }
            let z = sign * (value - baseline.mean) / max(baseline.sd, minSD)
            return Part(
                value: raw, baseline: baseline,
                z: min(max(z, config.zLimits.lowerBound), config.zLimits.upperBound))
        }
        var hrv: (measure: HRVMeasure, part: Part)?
        for measure in HRVMeasure.allCases where hrv == nil {
            guard let ln = night.lnHRV(measure) else { continue }
            hrv = part(ln, baselines.hrv(measure), minSD: config.minSDLnHRV, sign: 1, raw: exp(ln))
                .map { (measure, $0) }
        }
        let heartRate = night.sleepingHeartRate.flatMap {
            part($0, baselines.heartRate, minSD: config.minSDHeartRate, sign: -1, raw: $0)
        }

        let sleep = Self.sleep(night, before, baselines.sleep, config)

        let heart: Double?
        switch (hrv?.part.z, heartRate?.z) {
        case (let a?, let b?): heart = config.hrvWeight * a + config.heartRateWeight * b
        case (let z?, nil), (nil, let z?): heart = z
        case (nil, nil): heart = nil
        }
        let heartParts = [hrv?.part, heartRate].compactMap { $0 }
        let parts = heartParts + [sleep?.part].compactMap { $0 }

        func grade(_ composite: Double, _ parts: [Part]) -> (value: Int, band: RecoveryBand) {
            // The normal curve's cumulative value.
            let share = erfc(-(composite + config.center) / 2.0.squareRoot()) / 2
            var value = min(max(Int((100 * share).rounded()), 1), 100)
            if parts.contains(where: { $0.z <= config.veryBadZ }) {
                value = min(value, config.readyFrom - 1)
            }
            if heartParts.count < 2 { value = max(value, config.lowFrom) }
            return (value, value >= config.readyFrom ? .ready : value >= config.lowFrom ? .low : .veryLow)
        }
        let result: (value: Int, band: RecoveryBand)
        if let heart {
            result = grade(heart + config.sleepWeight * (sleep?.part.z ?? 0), parts)
        } else if let sleep {
            // Sleep has to carry it alone.
            result = grade(sleep.part.z, parts)
        } else {
            return nil
        }

        self.day = night.day
        self.value = result.value
        self.band = result.band
        self.heartBand = heart.map { grade($0, heartParts).band }
        self.sleep = sleep?.part
        self.shortNights = sleep?.shortNights ?? 0
        self.hrv = hrv?.part
        self.hrvMeasure = hrv?.measure
        self.heartRate = heartRate
        self.isProvisional = parts.contains { $0.baseline.nights < config.settledBaselineNights }
    }

    /// Last night and the few before it together, against the usual. The same shortfall four
    /// nights running weighs more than twice as much as once.
    private static func sleep(
        _ night: NightValues, _ before: [NightValues], _ baseline: Baseline?, _ config: RecoveryConfig
    ) -> (part: Part, shortNights: Int)? {
        guard let baseline, baseline.nights >= config.minBaselineNights,
            let lastNight = night.hoursWithNaps
        else { return nil }
        var (sum, squares, shortNights) = (0.0, 0.0, 0)
        for (daysAgo, weight) in config.sleepNightWeights.enumerated() {
            let earlier = before.first { night.day.days(since: $0.day) == daysAgo }?.hoursWithNaps
            guard let hours = daysAgo == 0 ? lastNight : earlier else { continue }
            let difference = hours - baseline.mean
            sum += weight * difference
            squares += weight * weight
            if difference <= -config.shortNightUnderHours { shortNights += 1 }
        }
        guard squares > 0 else { return nil }
        // Nights vary by themselves, so a sum of them is compared with how much such sums vary.
        let z = sum / (squares.squareRoot() * max(baseline.sd, config.minSDSleepHours))
        return (
            Part(value: lastNight, baseline: baseline, z: min(max(z, config.zLimits.lowerBound), 0)),
            shortNights
        )
    }
}

/// The last 7 nights' HRV against the baseline. One night is noisy, so this is shown beside it.
public struct HRVTrend: Hashable, Codable, Sendable {
    public let measure: HRVMeasure
    /// Mean of the natural logs, on the same scale as `baseline.mean`.
    public let average: Double
    public let nights: Int
    public let baseline: Baseline
    public let isLow: Bool

    /// Returns `nil` with too few nights in the 7 days up to and including `day`.
    public init?(
        on day: LocalDate, nights: [NightValues], baselines: RecoveryBaselines,
        config: RecoveryConfig = RecoveryConfig()
    ) {
        let week = nights.filter { (0..<max(1, config.trendDays)).contains(day.days(since: $0.day)) }
        for measure in HRVMeasure.allCases {
            let values = week.compactMap { $0.lnHRV(measure) }
            guard values.count >= config.minTrendNights, let average = mean(values),
                let baseline = baselines.hrv(measure), baseline.nights >= config.minBaselineNights
            else { continue }
            self.measure = measure
            self.average = average
            self.nights = values.count
            self.baseline = baseline
            self.isLow = average < baseline.mean - config.hrvTrendSD * max(baseline.sd, config.minSDLnHRV)
            return
        }
        return nil
    }
}
