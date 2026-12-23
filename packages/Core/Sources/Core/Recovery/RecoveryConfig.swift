/// The sleep and recovery settings from the config table in `docs/recommendation.md`,
/// and the algorithm settings from `docs/learnings.md`.
public struct RecoveryConfig: Hashable, Codable, Sendable {
    // Sleep nights
    /// Asleep segments at most this far apart are one session.
    public var sessionGapHours = 2.0
    /// A session with less sleep than this is a night only if it ended early enough.
    public var minNightHours = 3.0
    /// A session that ended before this local hour is a night however short it was.
    public var shortNightEndsBeforeHour = 12
    /// If another source has this much more sleep for the same night, the one used missed part.
    public var missedSleepHours = 2.0
    /// How long after waking HRV readings still count. 0 until short nights lose too many.
    public var wakeGraceMinutes = 0.0
    /// Source IDs in the order to prefer them, after any watch. Unlisted ones come last.
    public var sourceOrder: [String] = []

    // Readings
    public var beatInterval = 0.3...2.0
    public var beatIntervalMaxChange = 0.2
    public var minBeatDifferences = 10
    public var heartRateBinMinutes = 5.0
    public var minHeartRateBins = 12

    // Baseline
    public var baselineDays = 60
    public var minBaselineNights = 14
    /// A score from fewer baseline nights than this is provisional.
    public var settledBaselineNights = 28
    /// The smallest standard deviation used, so a steady baseline can't raise an alarm.
    public var minSDLnHRV = 0.05
    public var minSDHeartRate = 1.0

    // Score
    public var hrvWeight = 0.6
    public var heartRateWeight = 0.4
    public var center = 0.52
    public var zLimits = -3.0...1.5
    /// Either input this low keeps the score out of the ready band.
    public var veryBadZ = -2.0
    /// The lowest score in the ready band.
    public var readyFrom = 55
    /// The lowest score in the low band. A partial score is never under it.
    public var lowFrom = 35

    // Trend
    public var trendDays = 7
    public var minTrendNights = 4
    public var hrvTrendSD = 0.5

    // Caution points
    public var sleepShortHours = 6.0
    public var sleepVeryShortHours = 4.5

    /// Until this local hour, missing data means "waiting for last night".
    public var waitUntilHour = 10

    public init() {}
}
