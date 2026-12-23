import Foundation

public enum RecoveryBand: String, Hashable, Codable, Sendable {
    case ready, low, veryLow
}

/// How one night compared with the user's own normal, from 1 to 100. A normal night is 70.
public struct RecoveryScore: Hashable, Codable, Sendable {
    public struct Part: Hashable, Codable, Sendable {
        /// Milliseconds for HRV, beats a minute for heart rate.
        public let value: Double
        public let baseline: Baseline
        /// Standard deviations better (above 0) or worse than normal, within the limits.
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
    /// The baseline is still short.
    public let isProvisional: Bool

    /// Only one of the two inputs was there.
    public var isPartial: Bool { hrv == nil || heartRate == nil }

    /// Returns `nil` if no input has both a value and enough baseline nights.
    public init?(
        night: NightValues, baselines: RecoveryBaselines, config: RecoveryConfig = RecoveryConfig()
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

        let composite: Double
        switch (hrv?.part.z, heartRate?.z) {
        case (let a?, let b?): composite = config.hrvWeight * a + config.heartRateWeight * b
        case (let z?, nil), (nil, let z?): composite = z
        case (nil, nil): return nil
        }
        let parts = [hrv?.part, heartRate].compactMap { $0 }

        // The normal curve's cumulative value.
        let share = erfc(-(composite + config.center) / 2.0.squareRoot()) / 2
        var value = min(max(Int((100 * share).rounded()), 1), 100)
        if parts.contains(where: { $0.z <= config.veryBadZ }) { value = min(value, config.readyFrom - 1) }
        if parts.count == 1 { value = max(value, config.lowFrom) }

        self.day = night.day
        self.value = value
        self.band = value >= config.readyFrom ? .ready : value >= config.lowFrom ? .low : .veryLow
        self.hrv = hrv?.part
        self.hrvMeasure = hrv?.measure
        self.heartRate = heartRate
        self.isProvisional = parts.contains { $0.baseline.nights < config.settledBaselineNights }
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
