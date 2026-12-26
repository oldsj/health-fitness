import Core
import Foundation

/// All that a screen shows of a run, right now.
public struct RunNow: Hashable, Sendable {
    public enum Stage: Hashable, Sendable {
        case following
        /// The plan is done, or today's limit is reached. The run is still recorded.
        case afterThePlan
        /// Something feels wrong. Nothing asks for running anymore.
        case walkingBack
        case ended
    }

    public enum Left: Hashable, Sendable {
        case seconds(Double)
        case km(Double)
        /// The runner says when: "Next", or "Tap when you're there" if the part goes by distance.
        case tap
    }

    public var kind: WorkoutKind
    /// How hard the hard parts should feel, from 1 to 10.
    public var effort: Int?
    public var stage: Stage
    public var isPaused: Bool
    /// `nil` once the plan is over.
    public var part: RunScript.Part?
    public var next: RunScript.Part?
    /// For the page with the steps. Also has the added ones.
    public var parts: [RunScript.Part]
    /// Where `part` is in `parts`.
    public var partIndex: Int
    public var left: Left?
    /// From 1 at the start of the part down to 0, for the band. After the plan, what is left of the way from
    /// its end to today's limit.
    public var shareLeft: Double
    /// Without pauses.
    public var seconds: Double
    public var km: Double
    /// `nil` shows as "–", and so does a pace.
    public var heartRate: Int?
    /// To stay under in easy running, with or without a plan.
    public var maxHeartRate: Int?
    /// Over the last 20 seconds, in seconds a kilometer or mile.
    public var pace: Int?
    /// The average of a fast part so far.
    public var partPace: Int?
    /// `nil` when the limit isn't known.
    public var kmToLimit: Double?
    public var unit: DistanceUnit
    public var endsByTap: Bool
    public var canSkip: Bool
    public var canAddOneMore: Bool
}
