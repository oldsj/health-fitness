import Foundation

/// How a part of a run went.
public struct PartResult: Hashable, Codable, Sendable {
    public enum Result: String, Hashable, Codable, Sendable { case done, short, skipped, added }

    public var part: RunScript.Part
    public var from: RunMark
    public var to: RunMark
    public var averageHeartRate: Int?
    public var result: Result

    public var seconds: Double { to.seconds - from.seconds }
    /// `nil` when nothing was measured, which isn't the same as 0.
    public var km: Double? { to.km > from.km ? to.km - from.km : nil }
}

/// Why a run ended.
public enum RunEnd: String, Hashable, Codable, Sendable {
    /// The plan was done, or today's limit was reached.
    case done
    case early
    case feltWrong = "felt_wrong"
    /// The watch went off, and the rest of the run wasn't recorded.
    case lost
}

struct HeartAverage: Hashable, Codable, Sendable {
    var sum = 0
    var count = 0

    var average: Int? { count > 0 ? Int((Double(sum) / Double(count)).rounded()) : nil }

    mutating func add(_ rate: Int) {
        sum += rate
        count += 1
    }
}

/// Something that happened in a run, and where. The log has one on each line.
///
/// There is no field for a position, and there must never be one.
public struct RunStep: Hashable, Codable, Sendable {
    enum What: Hashable, Codable, Sendable {
        /// Every 10 seconds, with the heart rate in this part so far.
        case reading(HeartAverage)
        case partEnded(PartResult)
        case split(Split)
        case paused, resumed
        /// One more: the part it is now and all that follows it, in place of what was there.
        case added([RunScript.Part])
        /// At the most km for today. What is left of the plan falls away.
        case reachedLimit
        /// The planned end was so near the limit that one cue is enough.
        case limitIsNear
        case feltWrong
        case ended(RunEnd)
        /// The answers to "Keep it?"
        case kept, dropped
    }

    var mark: RunMark
    var what: What
}

/// All that a run needs to go on after a crash. Only `apply` changes it, so the state after a line of the
/// log is the state that the run had when it wrote that line.
public struct RunState: Hashable, Codable, Sendable {
    /// Also the added ones.
    public private(set) var parts: [RunScript.Part]
    public private(set) var results: [PartResult] = []
    public private(set) var splits: Splits
    public private(set) var isPaused = false
    public private(set) var feltWrong = false
    public private(set) var end: RunEnd?
    public private(set) var isKept = false
    /// It has to go from Health too, if it is there.
    public private(set) var isDropped = false
    /// Where the last line was written.
    private(set) var last = RunMark.start
    private(set) var partStart = RunMark.start
    private(set) var heart = HeartAverage()
    private(set) var timesAdded = 0
    private(set) var limitIsBehind = false
    /// Where the last part ended by itself, by a tap, or because of the limit.
    private(set) var planEnd: RunMark?

    init(_ script: RunScript) {
        parts = script.parts
        splits = Splits(each: script.unit.km)
    }

    /// `nil` once the plan is over.
    public var part: RunScript.Part? {
        planEnd == nil && !feltWrong && end == nil && results.count < parts.count ? parts[results.count] : nil
    }

    mutating func apply(_ step: RunStep) {
        last = step.mark
        switch step.what {
        case .reading(let heart): self.heart = heart
        case .partEnded(let result):
            results.append(result)
            (partStart, heart) = (step.mark, HeartAverage())
            if results.count == parts.count { planEnd = step.mark }
        case .split(let split): splits.add(split)
        case .paused: isPaused = true
        case .resumed: isPaused = false
        case .added(let rest):
            parts.replaceSubrange(results.count..., with: rest)
            timesAdded += 1
        case .reachedLimit:
            limitIsBehind = true
            planEnd = planEnd ?? step.mark
        case .limitIsNear: limitIsBehind = true
        case .feltWrong: feltWrong = true
        case .ended(let end): self.end = end
        case .kept: isKept = true
        case .dropped: isDropped = true
        }
    }
}
