/// A caution sign that comes from sleep or recovery. The other signs are added elsewhere.
public enum RecoveryCaution: String, Hashable, Codable, Sendable {
    case recoveryLow
    case recoveryVeryLow
    /// On top of `recoveryVeryLow`.
    case veryLowTwoMornings
    case sleptShort
    /// Instead of `sleptShort`.
    case sleptVeryShort
    case hrvTrendLow

    public var points: Int {
        switch self {
        case .recoveryLow, .sleptShort, .hrvTrendLow: 1
        case .recoveryVeryLow, .veryLowTwoMornings, .sleptVeryShort: 2
        }
    }
}

/// What is known about last night.
public struct RecoveryReport: Hashable, Codable, Sendable {
    public enum Status: Hashable, Codable, Sendable {
        case scored(RecoveryScore)
        /// Last night's data may still arrive. Show the plan and update once.
        case waiting
        /// The data is there but the baseline is short: "9 of 14 nights".
        case calibrating(nights: Int)
        /// No night recorded.
        case noNight
        /// Sleep was recorded, but not enough HRV or heart rate.
        case noReadings
    }

    public let day: LocalDate
    public let status: Status
    /// `nil` when unknown. Unknown is not a short night.
    public let hoursAsleep: Double?
    /// The watch, or whichever source was used, didn't record the whole night. The hours are
    /// unknown then.
    public let missedSleep: Bool
    public let trend: HRVTrend?
    /// In the order of the table in `docs/recommendation.md`.
    public let cautions: [RecoveryCaution]

    public var cautionPoints: Int { cautions.reduce(0) { $0 + $1.points } }
    public var score: RecoveryScore? {
        if case .scored(let score) = status { score } else { nil }
    }

    /// - Parameters:
    ///   - now: The user's local date and hour.
    ///   - lastNight: The latest night there is. It is ignored unless it ended today, so
    ///     yesterday's night never stands in for a missing one.
    public init(
        at now: LocalMoment, lastNight: NightValues?, history: RecoveryHistory,
        config: RecoveryConfig = RecoveryConfig()
    ) {
        let night = lastNight.flatMap { $0.day == now.day ? $0 : nil }
        let score = night.flatMap {
            RecoveryScore(night: $0, baselines: history.baselines, config: config)
        }
        let trend = HRVTrend(
            on: now.day,
            nights: history.recentNights.filter { $0.day < now.day } + (night.map { [$0] } ?? []),
            baselines: history.baselines, config: config)

        if let score {
            status = .scored(score)
        } else if let night, let nights = Self.baselineNights(for: night, history.baselines) {
            status = .calibrating(nights: nights)
        } else if now.hour < config.waitUntilHour {
            status = .waiting
        } else {
            status = night == nil ? .noNight : .noReadings
        }

        var cautions: [RecoveryCaution] = []
        switch score?.band {
        case .low: cautions.append(.recoveryLow)
        case .veryLow:
            cautions.append(.recoveryVeryLow)
            if history.recentScores.contains(where: {
                now.day.days(since: $0.day) == 1 && $0.band == .veryLow
            }) {
                cautions.append(.veryLowTwoMornings)
            }
        case .ready, nil: break
        }
        if let hours = night?.hoursAsleep {
            if hours < config.sleepVeryShortHours {
                cautions.append(.sleptVeryShort)
            } else if hours < config.sleepShortHours {
                cautions.append(.sleptShort)
            }
        }
        if trend?.isLow == true { cautions.append(.hrvTrendLow) }

        self.day = now.day
        self.hoursAsleep = night?.hoursAsleep
        self.missedSleep = night?.missedSleep ?? false
        self.trend = trend
        self.cautions = cautions
    }

    /// The most baseline nights behind any input the night has, or `nil` if it has none.
    private static func baselineNights(for night: NightValues, _ baselines: RecoveryBaselines) -> Int? {
        var counts = HRVMeasure.allCases.compactMap { measure in
            night.lnHRV(measure).map { _ in baselines.hrv(measure)?.nights ?? 0 }
        }
        if night.sleepingHeartRate != nil { counts.append(baselines.heartRate?.nights ?? 0) }
        return counts.max()
    }
}
