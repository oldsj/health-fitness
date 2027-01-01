/// What one run gave: its best stretches, and what is known about it.
public struct RunEffort: Hashable, Sendable {
    public var workoutID: String
    public var day: LocalDate
    /// `nil` if nobody has said. Its times then wait for the user's answer.
    public var isIndoor: Bool?
    public var meters: Double
    public var stretches: BestStretches
    /// Over a limit in any way: past the cap, hard on an easy day, or with too much pain.
    public var isOverLimit: Bool
    /// The user's last answer: `true` is "It's right", `false` is "Not a record".
    public var answer: Bool?
    /// It was long over when the app first read it, so nobody was asked about it then.
    public var isFromBefore: Bool

    public init(
        workoutID: String, day: LocalDate, isIndoor: Bool?, meters: Double, stretches: BestStretches,
        isOverLimit: Bool = false, answer: Bool? = nil, isFromBefore: Bool = false
    ) {
        self.workoutID = workoutID
        self.day = day
        self.isIndoor = isIndoor
        self.meters = meters
        self.stretches = stretches
        self.isOverLimit = isOverLimit
        self.answer = answer
        self.isFromBefore = isFromBefore
    }
}

/// A time the user typed in.
public struct TypedRun: Hashable, Sendable {
    public var id: String
    public var day: LocalDate
    public var distance: RunDistance
    /// Thousandths of a second.
    public var milliseconds: Int
    public var method: ResultMethod
    /// The run it belongs to, if known. Otherwise it stands for any run that day.
    public var workoutID: String?
    public var isOverLimit: Bool

    public init(
        id: String, day: LocalDate, distance: RunDistance, milliseconds: Int, method: ResultMethod,
        workoutID: String? = nil, isOverLimit: Bool = false
    ) {
        self.id = id
        self.day = day
        self.distance = distance
        self.milliseconds = milliseconds
        self.method = method
        self.workoutID = workoutID
        self.isOverLimit = isOverLimit
    }
}

/// One time at one distance, as the list shows it.
public struct RunResult: Hashable, Sendable {
    public enum Status: Hashable, Sendable {
        case counts
        /// "Was it measured right?" Not a best until the user says so. With the time it was
        /// compared with, or `nil` if Health doesn't say whether the run was indoors.
        case asks(comparedWith: Int?)
        /// An old run, and nobody has said whether it was indoors. All of those are asked about at once.
        case unplaced
        /// The user said so.
        case notARecord
        /// A typed time for the same run counts instead.
        case replaced
        /// Faster than anyone runs, or measured in a way that isn't used at this distance.
        case impossible
    }

    /// Of the typed result, or of the workout.
    public let id: String
    public let workoutID: String?
    public let day: LocalDate
    public let distance: RunDistance
    public let milliseconds: Int
    public let method: ResultMethod
    public let isTyped: Bool
    public let isOverLimit: Bool
    public internal(set) var status = Status.counts

    var isTreadmill: Bool { method == .treadmill }
}

public struct RunCard: Hashable, Sendable {
    /// The best ever.
    public var best: RunResult?
    /// Comes first. Only there if the best ever is over a year old.
    public var bestInYear: RunResult?
    public var lately: Change?
    /// The next mark, in seconds.
    public var next: Int?
    /// There is only one day with a result.
    public var isStartingPoint: Bool
}

/// All times at all distances. Road and treadmill never mix.
public struct RunRecords: Sendable {
    private struct Series: Hashable {
        var distance: RunDistance
        var isTreadmill: Bool
    }

    private let config: RecordConfig
    /// Oldest first.
    private var series: [Series: [RunResult]] = [:]

    public init(efforts: [RunEffort], typed: [TypedRun] = [], config: RecordConfig = RecordConfig()) {
        self.config = config
        let overLimit = Set(efforts.filter(\.isOverLimit).map(\.workoutID))
        for item in typed {
            add(
                RunResult(
                    id: item.id, workoutID: item.workoutID, day: item.day, distance: item.distance,
                    milliseconds: item.milliseconds, method: item.method, isTyped: true,
                    isOverLimit: item.isOverLimit || item.workoutID.map(overLimit.contains) ?? false))
        }
        for effort in efforts where effort.stretches.isTrusted {
            for (distance, milliseconds) in effort.stretches.times {
                add(
                    RunResult(
                        id: effort.workoutID, workoutID: effort.workoutID, day: effort.day,
                        distance: distance, milliseconds: milliseconds,
                        method: effort.isIndoor == true ? .treadmill : .watch, isTyped: false,
                        isOverLimit: effort.isOverLimit))
            }
        }
        let byID = Dictionary(efforts.map { ($0.workoutID, $0) }, uniquingKeysWith: { first, _ in first })
        for (key, results) in series { series[key] = judged(results, byID) }
    }

    /// Every result, oldest first, also those that don't count.
    public func results(_ distance: RunDistance, treadmill: Bool = false) -> [RunResult] {
        series[Series(distance: distance, isTreadmill: treadmill)] ?? []
    }

    public func card(
        _ distance: RunDistance, treadmill: Bool = false, today: LocalDate, state: CardState = CardState()
    ) -> RunCard {
        let counted = results(distance, treadmill: treadmill)
            .filter { $0.status == .counts && $0.day <= today }
        var card = RunCard(best: best(counted), isStartingPoint: Set(counted.map(\.day)).count == 1)
        if let best = card.best, !config.isInYear(best.day, before: today) {
            card.bestInYear = self.best(counted.filter { config.isInYear($0.day, before: today) })
        }

        let days = config.bestEffortDays
        if let (recent, earlier) = config.periods(
            counted, day: \.day, today: today, state: state, recent: days, earlier: days..<(2 * days)),
            let new = best(recent), let old = best(earlier)
        {
            card.lately = Change(
                recent: Double(new.milliseconds) / 1000, earlier: Double(old.milliseconds) / 1000,
                earlierDay: old.day, lessIsBetter: true, same: config.sameTime)
        }

        // Nothing over a limit is ever something to aim past.
        let base = counted.filter { !$0.isOverLimit && today.days(since: $0.day) < days }
        if let step = distance.nextStep, let recent = best(base),
            state.showsNextMark(today: today, config: config)
        {
            let goal = Double(recent.milliseconds) * (100 - config.nextMinGain) / 100
            let seconds = Int((goal / Double(step * 1000)).rounded(.down)) * step
            card.next = seconds > 0 ? seconds : nil
        }
        return card
    }

    /// The one line after a run, or after typing a time. `id` is the workout's or the typed
    /// result's. `lastSaid` has the day of the last new best for each subject.
    public func line(for id: String, lastSaid: [RecordSubject: LocalDate] = [:]) -> RecordLine? {
        var lines: [RecordLine] = []
        // Longest first, so a first run of 5 km is a first 5K and not a first mile.
        for distance in RunDistance.allCases.reversed() {
            for treadmill in [false, true] {
                let all = results(distance, treadmill: treadmill)
                func isNew(_ result: RunResult) -> Bool { result.id == id || result.workoutID == id }
                let new = all.filter { isNew($0) && $0.status == .counts }
                guard let result = best(new), !new.contains(where: \.isOverLimit) else { continue }
                let earlier = all.filter { !isNew($0) && $0.day <= result.day }
                let subject = RecordSubject.run(distance)
                func add(_ kind: RecordLine.Kind, _ gain: Double) {
                    lines.append(RecordLine(subject: subject, kind: kind, result: .run(result), gain: gain))
                }
                if earlier.isEmpty {
                    add(.firstAtDistance, 0)
                    continue
                }
                let counted = earlier.filter { $0.status == .counts }
                guard
                    config.allowsNewBest(
                        on: result.day, after: counted.map(\.day),
                        hasOlderTypedOrImported: counted.contains { $0.isTyped && $0.day < result.day },
                        lastSaid: lastSaid[subject])
                else { continue }
                let year = counted.filter { config.isInYear($0.day, before: result.day) }
                if let gain = gain(of: result, over: counted) {
                    add(.newBest, gain)
                } else if let gain = gain(of: result, over: year) {
                    add(.bestInAYear, gain)
                }
            }
        }
        return RecordLine.biggest(lines)
    }

    // MARK: What counts

    private mutating func add(_ result: RunResult) {
        var result = result
        if !isPossible(result) { result.status = .impossible }
        series[Series(distance: result.distance, isTreadmill: result.isTreadmill), default: []].append(result)
    }

    private func isPossible(_ result: RunResult) -> Bool {
        let meters = result.distance.meters
        guard result.milliseconds > 0 else { return false }
        let isShort = meters < config.stretchMinMeters
        if isShort, !result.isTyped || !result.method.isOfficial { return false }
        return Double(result.milliseconds) >= (isShort ? config.fastestSprintPace : config.fastestPace)
            * meters
    }

    private func judged(_ results: [RunResult], _ efforts: [String: RunEffort]) -> [RunResult] {
        var results = results.sorted {
            ($0.day, $0.isTyped ? 0 : 1, $0.id) < ($1.day, $1.isTyped ? 0 : 1, $1.id)
        }
        let typed = results.filter { $0.isTyped && $0.status == .counts }
        let typedWorkouts = Set(typed.compactMap(\.workoutID))
        let typedDays = Set(typed.filter { $0.workoutID == nil }.map(\.day))
        // An error of the watch hardly ever comes twice, and what came after an old run is known. So one that was about
        // as fast bears it out, and so does a faster one that is borne out itself.
        func bearers(of result: RunResult) -> [RunResult] {
            results.filter { other in
                guard other.status == .counts, other.day != result.day,
                    abs(other.day.days(since: result.day)) <= config.yearDays,
                    !isFaster(result, than: other, by: config.askOver, orEqual: false)
                else { return false }
                guard !other.isTyped, let effort = efforts[other.id] else { return true }
                return effort.answer ?? (effort.isIndoor != nil)
            }
        }
        func isBorneOut(_ result: RunResult, byFaster: Bool = true) -> Bool {
            bearers(of: result).contains { other in
                other.isTyped || efforts[other.id]?.answer == true
                    || !isFaster(other, than: result, by: config.askOver, orEqual: false)
                    || byFaster && isBorneOut(other, byFaster: false)
            }
        }
        // Of the results that count so far.
        var bestSoFar = Fastest()
        var bestInYear = FastestInYear()

        func status(_ result: RunResult) -> RunResult.Status {
            guard !result.isTyped, let effort = efforts[result.id] else { return .counts }
            let answer = effort.answer
            if answer == false { return .notARecord }
            if typedWorkouts.contains(result.id) || typedDays.contains(result.day) { return .replaced }
            if answer == true { return .counts }
            if effort.isIndoor == nil { return effort.isFromBefore ? .unplaced : .asks(comparedWith: nil) }
            guard let old = bestInYear.best(on: result.day, config) ?? bestSoFar.best(config),
                isFaster(result, than: old, by: config.askOver, orEqual: false),
                !(effort.isFromBefore && isBorneOut(result))
            else { return .counts }
            return .asks(comparedWith: old.milliseconds)
        }

        for index in results.indices where results[index].status == .counts {
            results[index].status = status(results[index])
            guard results[index].status == .counts else { continue }
            bestSoFar.add(results[index])
            bestInYear.add(results[index])
        }
        return results
    }

    /// The fastest timed result and the fastest other one. The earlier one wins a tie.
    private struct Fastest {
        var official: RunResult?
        var other: RunResult?

        mutating func add(_ result: RunResult) {
            func isBetter(than old: RunResult?) -> Bool {
                old.map { (result.milliseconds, result.day) < ($0.milliseconds, $0.day) } ?? true
            }
            if result.method.isOfficial {
                if isBetter(than: official) { official = result }
            } else if isBetter(than: other) {
                other = result
            }
        }

        /// A watch replaces a timed result only by a clear margin.
        func best(_ config: RecordConfig) -> RunResult? {
            guard let official, let other else { return official ?? other }
            return isFaster(other, than: official, by: config.officialMargin, orEqual: true)
                ? other : official
        }
    }

    /// The fastest of the year before a day. Results are added oldest first. One that is
    /// followed by a faster one can never be the best again, so few are kept.
    private struct FastestInYear {
        var official: [RunResult] = []
        var other: [RunResult] = []

        mutating func add(_ result: RunResult) {
            func add(to kept: inout [RunResult]) {
                while let last = kept.last, last.milliseconds >= result.milliseconds { kept.removeLast() }
                kept.append(result)
            }
            if result.method.isOfficial { add(to: &official) } else { add(to: &other) }
        }

        func best(on day: LocalDate, _ config: RecordConfig) -> RunResult? {
            func first(_ kept: [RunResult]) -> RunResult? {
                kept.first { config.isInYear($0.day, before: day) }
            }
            return Fastest(official: first(official), other: first(other)).best(config)
        }
    }

    private func best(_ results: [RunResult]) -> RunResult? {
        var fastest = Fastest()
        for result in results { fastest.add(result) }
        return fastest.best(config)
    }

    /// `nil` unless it beats the old best by its margin. A typed time needs none.
    private func gain(of result: RunResult, over earlier: [RunResult]) -> Double? {
        guard let old = best(earlier), result.milliseconds < old.milliseconds,
            best(earlier + [result]) == result,
            result.isTyped || isFaster(result, than: old, by: config.watchMargin, orEqual: true)
        else { return nil }
        return Double(old.milliseconds - result.milliseconds) / Double(old.milliseconds)
    }
}

extension RecordConfig {
    /// The longest run, as history only. If it is over a year old, the longest of the past year comes first. A run
    /// whose distance nobody knows has 0 meters, and is never one of them.
    public func longestRuns(_ runs: [RunEffort], today: LocalDate) -> [RunEffort] {
        func longest(_ runs: [RunEffort]) -> RunEffort? {
            runs.max { ($0.meters, $1.day) < ($1.meters, $0.day) }
        }
        let known = runs.filter { $0.meters > 0 && $0.answer != false && $0.day <= today }
        guard let ever = longest(known) else { return [] }
        if isInYear(ever.day, before: today) { return [ever] }
        return [longest(known.filter { isInYear($0.day, before: today) }), ever].compactMap(\.self)
    }
}

private func isFaster(_ new: RunResult, than old: RunResult, by percent: Double, orEqual: Bool) -> Bool {
    let limit = Double(old.milliseconds) * (100 - percent)
    let milliseconds = Double(new.milliseconds) * 100
    return orEqual ? milliseconds <= limit : milliseconds < limit
}
