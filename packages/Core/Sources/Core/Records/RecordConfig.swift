/// The settings of docs/records.md, plus the checks on distance samples from
/// docs/learnings.md. Shares are in percent.
public struct RecordConfig: Hashable, Codable, Sendable {
    // Lately
    /// `now_days`
    public var recentDays = 28
    /// `before_days`: days 57 to 84 with today as day 1, so 56 to 83 days ago.
    public var earlierDays = 56..<84
    /// With a shorter history, the first result stands in once it is this old.
    public var firstResultDays = 28
    public var bestEffortDays = 84
    public var sameLift = 3.0
    public var samePace = 2.0
    public var sameTime = 2.0
    public var sameJump = 5.0
    /// Beats a minute.
    public var paceHeartRateMatch = 5.0
    public var paceMinRuns = 3
    public var paceMinMinutes = 20.0

    // Strength on "Only what's needed"
    /// Percent.
    public var strengthDrop = 5.0
    public var strengthDays = 14
    /// About 6 weeks ago.
    public var strengthBefore = 35..<56

    // Next mark
    public var nextMinGain = 0.5
    public var nextWalkRideMinutes = 5
    public var longBreakDays = 14
    public var backDays = 28

    // What counts
    public var yearDays = 365
    public var officialMargin = 2.0
    public var askOver = 3.0
    public var estimatedMaxReps = 10
    public var repCounts = [1, 3, 5, 8, 10]

    // New bests
    public var watchMargin = 1.0
    public var jumpMarginMillimeters = 10
    /// A new best needs this many days with a result, its own included.
    public var firstDays = 3
    public var lineGapDays = 14

    // Best stretches
    public var stretchMinMeters = 1000.0
    /// Seconds a kilometer. Anything faster is an error.
    public var fastestPace = 130.0
    /// How far the samples may be from the run's own distance.
    public var sampleTotalMargin = 3.0
    /// A sample longer than this says too little about what happened inside it.
    public var coarseSampleMeters = 100.0
    /// How much of a run, and of a stretch, may sit in such samples.
    public var coarseShare = 2.0
    /// A stretch may start or end inside a sample this short. A longer one counts whole.
    public var splitSampleSeconds = 10.0
    /// After this long without samples, the next one may hold distance from before it.
    public var sampleGapSeconds = 10.0

    public init() {}
}
