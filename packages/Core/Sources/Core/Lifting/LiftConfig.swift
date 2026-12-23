/// The lifting rows of the config table in docs/recommendation.md, plus the
/// fixed numbers of the lifting rules.
public struct LiftConfig: Hashable, Codable, Sendable {
    /// `lift_minutes`, when neither the workout nor the user says otherwise.
    public var minutes = 40
    /// `step`. Dumbbells and machines go to the next one there is.
    public var barbellStep = StepSize(kg: 2500, lb: 5000)
    public var addedStep = StepSize(kg: 1250, lb: 2500)
    public var successesPerStep = 1
    public var missLimit = 3
    /// `deload`
    public var cutPercent = 10
    public var bigStepPercent = 10
    public var bigStepExtraReps = 2

    public var backoffDrop = 10
    public var backoffDropAfterTopMiss = 15
    public var backoffDropMax = 20
    public var backoffDropGrowth = 5
    /// `backoff_from`: the top set really done, or the planned one.
    public var backoffFollowsActual = true

    /// Lightest cut first.
    public var gaps = [
        GapCut(days: 21, percent: 10), GapCut(days: 35, percent: 15),
        GapCut(days: 56, percent: 25, startsOver: true),
    ]

    public var rest = 180
    public var restAfterMiss = 300
    public var restSmaller = 120
    /// `workout_done_share`
    public var doneSharePercent = 50
    /// `light_cut`
    public var lightCutPercent = 10
    public var lightEffortMax = 6
    public var watchCutPercent = 10
    public var worseCutPercent = 20

    public var trimmedRestSmaller = 90
    public var trimmedRestBackoff = 120
    /// A second cut this soon, from about the same weight, means the user is stuck.
    public var stuckDays = 56
    public var stuckPercent = 5
    public var stuckSessions = 4

    public init() {}

    public struct StepSize: Hashable, Codable, Sendable {
        /// Thousandths of the unit.
        public var kg: Int
        public var lb: Int

        public init(kg: Int, lb: Int) {
            self.kg = kg
            self.lb = lb
        }

        func weight(in unit: WeightUnit) -> Weight {
            Weight(milli: unit == .kg ? kg : lb, unit: unit)
        }
    }

    public struct GapCut: Hashable, Codable, Sendable {
        public var days: Int
        public var percent: Int
        /// The next two sessions count as the first on this exercise.
        public var startsOver: Bool

        public init(days: Int, percent: Int, startsOver: Bool = false) {
            self.days = days
            self.percent = percent
            self.startsOver = startsOver
        }
    }
}
