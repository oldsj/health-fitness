import Core
import Foundation

/// Where a run is in its plan. It is told what happens, and says what the runner should feel.
///
/// It reads no clock: all its times are active seconds, which leave out pauses.
public struct RunFollower: Sendable {
    public enum Event: Hashable, Sendable {
        /// About once a second. A reading comes right before each of the others, so that they happen at the
        /// exact place.
        case reading(Reading)
        case pause, resume
        /// Ends a part that ends by a tap.
        case next
        case skip
        case oneMore
        /// An emergency sign or a sore spot. It ends the steps, and nothing is cued after it.
        case feelsWrong
        case end
    }

    public struct Reading: Hashable, Sendable {
        /// Active seconds now.
        public var seconds: Double
        /// The whole distance so far, and when it was measured. The watch measures every few seconds.
        public var distance: RunMark?
        public var heartRate: Int?
        /// In active seconds. An old heart rate isn't shown.
        public var heartRateSeconds: Double

        public init(
            seconds: Double, distance: RunMark?, heartRate: Int? = nil, heartRateSeconds: Double? = nil
        ) {
            self.seconds = seconds
            self.distance = distance
            self.heartRate = heartRate
            self.heartRateSeconds = heartRateSeconds ?? seconds
        }
    }

    public enum Cue: String, Hashable, Sendable {
        /// Something fast starts in 5 seconds.
        case getReady
        case go
        /// The fast part is over, or the heart rate is over the limit on an easy run.
        case easeOff
        case thatsTheRun
        case todaysLimit
    }

    public let script: RunScript
    /// Changed only by the lines of the log.
    public private(set) var state: RunState

    private(set) var here: RunMark
    private(set) var heartRate: Int?
    private var distance: MeasuredDistance
    /// Something has measured the distance since the start, or since a crash.
    private var isMeasured = false
    private var window: PaceWindow
    private var shownPace: Int?
    private var heart: HeartAverage
    private var overSince: Double?
    private var easedOffAt: Double?
    private var isReadySaid = false
    private var unwritten: [RunStep] = []

    static let logEvery = 10.0
    static let readySeconds = 5.0
    static let overLimitSeconds = 30.0
    static let easeOffEvery = 120.0
    static let heartRateIsOldAfter = 20.0
    static let noDistanceSeconds = 30.0
    static let partPaceAfter = 15.0
    /// A limit this near the planned end needs no cue of its own.
    static let nearLimitKm = 0.1
    static let mostAdded = 2
    static let addUntilSeconds = 60.0

    public init(_ script: RunScript) { self.init(script, from: RunState(script)) }

    /// Goes on from what the log says. The next reading has the time and distance since then.
    init(_ script: RunScript, from state: RunState) {
        self.script = script
        self.state = state
        here = state.last
        heart = state.heart
        distance = MeasuredDistance(from: state.last)
        window = PaceWindow(unit: script.unit)
        window.add(state.last)
    }

    /// What has happened since the last call. It belongs in the log before the cues are played.
    public mutating func takeSteps() -> [RunStep] {
        defer { unwritten = [] }
        return unwritten
    }

    public mutating func take(_ event: Event) -> [Cue] {
        guard state.end == nil else { return [] }
        switch event {
        case .reading(let reading): return read(reading)
        case .pause: if !state.isPaused { note(.paused) }
        case .resume: if state.isPaused { note(.resumed) }
        case .next:
            guard endsByTap else { return [] }
            return leave(.done)
        case .skip:
            guard canSkip else { return [] }
            return leave(.skipped)
        case .oneMore: if let rest = withOneMore() { note(.added(rest)) }
        case .feelsWrong:
            guard !state.feltWrong else { return [] }
            if state.part != nil { finish(at: here, .short) }
            note(.feltWrong)
        case .end:
            let end: RunEnd = state.feltWrong ? .feltWrong : state.part == nil ? .done : .early
            if state.part != nil { finish(at: here, .short) }
            note(.ended(end))
        }
        return []
    }

    // MARK: What the screen shows

    /// Nothing measures the distance right now, so the runner says when a part by distance is over.
    public var endsByTap: Bool {
        switch state.part?.length {
        case .tap: true
        case .km: here.seconds - distance.last.seconds >= Self.noDistanceSeconds
        case .seconds, nil: false
        }
    }

    public var canSkip: Bool { state.part != nil && state.parts.count > 1 }

    public var canAddOneMore: Bool { withOneMore() != nil }

    public var now: RunNow {
        let part = state.part
        var left: RunNow.Left?
        var share = 1.0
        switch part?.length {
        case .seconds(let all):
            let rest = max(0, Double(all) - (here.seconds - state.partStart.seconds))
            left = .seconds(rest)
            share = all > 0 ? rest / Double(all) : 0
        case .km(let all):
            let rest = max(0, all - (here.km - state.partStart.km))
            left = endsByTap ? .tap : .km(rest)
            share = all > 0 ? rest / all : 0
        case .tap: left = .tap
        case nil:
            let end = state.results.last?.to.km ?? 0
            share = script.mostKm.map { $0 > end ? max(0, $0 - here.km) / ($0 - end) : 0 } ?? 0
        }
        let stage: RunNow.Stage =
            state.end != nil
            ? .ended : state.feltWrong ? .walkingBack : part != nil ? .following : .afterThePlan
        return RunNow(
            kind: script.kind, effort: script.effort, stage: stage, isPaused: state.isPaused, part: part,
            next: part == nil ? nil : state.parts.dropFirst(state.results.count + 1).first,
            parts: state.parts, partIndex: state.results.count, left: left, shareLeft: share,
            seconds: here.seconds, km: here.km, heartRate: heartRate, maxHeartRate: maxHeartRate,
            pace: shownPace, partPace: partPace,
            kmToLimit: script.mostKm.map { max(0, $0 - here.km) }, unit: script.unit,
            endsByTap: endsByTap, canSkip: canSkip, canAddOneMore: canAddOneMore)
    }

    /// The average of a fast part so far, which its big number shows.
    private var partPace: Int? {
        let km = here.km - state.partStart.km
        let seconds = here.seconds - state.partStart.seconds
        guard state.part?.role.isFast == true, seconds >= Self.partPaceAfter, km >= PaceWindow.fewestKm else {
            return nil
        }
        return script.unit.shownPace(secondsPerKm: seconds / km)
    }

    // MARK: Readings

    private mutating func read(_ reading: Reading) -> [Cue] {
        heartRate =
            reading.seconds - reading.heartRateSeconds < Self.heartRateIsOldAfter ? reading.heartRate : nil
        guard !state.isPaused else { return [] }
        let before = here
        let seconds = max(reading.seconds, before.seconds)
        let splits = reading.distance.map { measure($0) } ?? []
        here = RunMark(seconds: seconds, km: max(before.km, distance.estimate(atSeconds: seconds)))
        shownPace = window.shownPace(atSeconds: seconds)

        // What a reading runs over goes to the next part. After a gap that can be several.
        var from = before
        var left: [RunScript.Part.Role] = []
        while let part = state.part, let end = end(of: part, from: from) {
            left.append(part.role)
            finish(at: end, part.isAdded ? .added : .done)
            from = end
        }
        if let heartRate { heart.add(heartRate) }
        for split in splits { note(.split(split)) }

        let cue = left.isEmpty ? nil : cue(after: left)
        let first = reachLimit() ?? cue ?? getReady() ?? easeOff()
        if seconds - state.last.seconds >= Self.logEvery { note(.reading(heart)) }
        return first.map { [$0] } ?? []
    }

    /// Takes in a measured distance and gives the splits that it ends.
    private mutating func measure(_ mark: RunMark) -> [Split] {
        let last = distance.last
        switch distance.take(mark) {
        case .none: return []
        case .moved: window.add(mark)
        case .jumped: window.startAgain(at: mark)
        }
        isMeasured = true
        return state.splits.ending(from: last, to: mark)
    }

    /// Where a part ends, if that is before `here`.
    private func end(of part: RunScript.Part, from: RunMark) -> RunMark? {
        switch part.length {
        case .seconds(let length):
            let end = state.partStart.seconds + Double(length)
            return here.seconds + 1e-9 >= end ? from.mark(atSeconds: end, towards: here) : nil
        case .km(let length):
            let end = state.partStart.km + length
            return here.km + 1e-9 >= end ? from.mark(atKm: end, towards: here) : nil
        case .tap: return nil
        }
    }

    private mutating func finish(at mark: RunMark, _ result: PartResult.Result) {
        guard let part = state.part else { return }
        note(
            .partEnded(
                PartResult(
                    part: part, from: state.partStart, to: mark, averageHeartRate: heart.average,
                    result: result)),
            at: mark)
        (heart, isReadySaid) = (HeartAverage(), false)
        (overSince, easedOffAt) = (nil, nil)
    }

    /// Ends the part because of a tap.
    private mutating func leave(_ result: PartResult.Result) -> [Cue] {
        guard let part = state.part else { return [] }
        finish(at: here, result == .done && part.isAdded ? .added : result)
        return cue(after: [part.role]).map { [$0] } ?? []
    }

    private mutating func note(_ what: RunStep.What, at mark: RunMark? = nil) {
        let step = RunStep(mark: mark ?? here, what: what)
        state.apply(step)
        unwritten.append(step)
    }

    // MARK: Cues

    /// One cue for the part it is now, however many ended.
    private func cue(after left: [RunScript.Part.Role]) -> Cue? {
        guard !state.feltWrong else { return nil }
        guard let part = state.part else { return .thatsTheRun }
        if part.role.isFast || part.role == .run && left.contains(.walk) { return .go }
        return left.contains(where: \.isFast) || part.role == .walk ? .easeOff : nil
    }

    private mutating func reachLimit() -> Cue? {
        guard !state.limitIsBehind, !state.feltWrong, let most = script.mostKm, here.km + 1e-9 >= most else {
            return nil
        }
        if let end = state.planEnd, most - end.km <= Self.nearLimitKm {
            note(.limitIsNear)
            return nil
        }
        if state.part != nil { finish(at: here, .short) }
        note(.reachedLimit)
        return .todaysLimit
    }

    private mutating func getReady() -> Cue? {
        guard !isReadySaid, let part = state.part, !part.role.isFast,
            state.parts.dropFirst(state.results.count + 1).first?.role.isFast == true
        else { return nil }
        let left: Double
        switch part.length {
        case .seconds(let length): left = state.partStart.seconds + Double(length) - here.seconds
        case .km(let length):
            guard let pace = window.pace(atSeconds: here.seconds) else { return nil }
            left = (state.partStart.km + length - here.km) * pace
        case .tap: return nil
        }
        guard left <= Self.readySeconds else { return nil }
        isReadySaid = true
        return .getReady
    }

    /// The limit right now. Only in the easy running itself: after something fast the heart rate needs a
    /// while to come down.
    private var maxHeartRate: Int? {
        if let part = state.part { return part.role == .run ? part.maxHeartRate : nil }
        return state.parts.isEmpty && !state.feltWrong ? script.maxHeartRate : nil
    }

    private mutating func easeOff() -> Cue? {
        guard let most = maxHeartRate, let heartRate, heartRate > most else {
            overSince = nil
            return nil
        }
        let since = overSince ?? here.seconds
        overSince = since
        guard here.seconds - since >= Self.overLimitSeconds,
            here.seconds - (easedOffAt ?? -.infinity) >= Self.easeOffEvery
        else { return nil }
        easedOffAt = here.seconds
        return .easeOff
    }

    // MARK: One more

    /// What is left of the run with one more repeat in it. `nil` when it is too early, too late, the third,
    /// or more than today's limit has room for. Also when nothing measures the distance right now: nobody
    /// knows then how much room there is.
    private func withOneMore() -> [RunScript.Part]? {
        let index = state.results.count
        guard isMeasured, here.seconds - distance.last.seconds < Self.noDistanceSeconds,
            let part = state.part, state.timesAdded < Self.mostAdded, let most = script.mostKm,
            let last = state.parts.lastIndex(where: \.role.isFast), index >= last,
            var easy = state.parts[..<last].last(where: { $0.role == .recovery })
        else { return nil }
        let elapsed = here.seconds - state.partStart.seconds
        var rest = Array(state.parts[index...])
        var fast = state.parts[last]
        (fast.number, fast.of, fast.isAdded) = (fast.number + 1, fast.number + 1, true)
        (easy.number, easy.of, easy.isAdded) = (fast.number, fast.number, true)
        if part.role == .coolDown {
            // The cool-down so far is the recovery, and all of it comes again afterwards.
            guard elapsed <= Self.addUntilSeconds else { return nil }
            var length = 0
            if case .seconds(let seconds) = easy.length { length = seconds }
            easy.length = .seconds(max(length, Int(elapsed) + 10))
            rest.insert(contentsOf: [easy, fast], at: 0)
        } else if part.role == .recovery {
            rest.insert(contentsOf: [fast, easy], at: 1)
        } else if rest.dropFirst().first?.role == .recovery {
            rest.insert(contentsOf: [fast, easy], at: 2)
        } else {
            rest.insert(contentsOf: [easy, fast], at: 1)
        }
        return here.km + kmLeft(in: rest) <= most ? rest : nil
    }

    /// How far these parts go, the first of which has begun, at the paces of this run.
    private func kmLeft(in rest: [RunScript.Part]) -> Double {
        func speed(isFast: Bool) -> Double {
            var done = state.results.filter { $0.part.role.isFast == isFast }
                .map { RunMark(seconds: $0.seconds, km: $0.km ?? 0) }
            if state.part?.role.isFast == isFast {
                done.append(
                    RunMark(seconds: here.seconds - state.partStart.seconds, km: here.km - state.partStart.km)
                )
            }
            let seconds = done.reduce(0) { $0 + $1.seconds }
            return seconds > 0 ? done.reduce(0) { $0 + $1.km } / seconds : 0
        }
        let (fast, calm) = (speed(isFast: true), speed(isFast: false))
        let all = rest.reduce(0.0) { sum, part in
            switch part.length {
            case .seconds(let seconds): sum + Double(seconds) * (part.role.isFast ? fast : calm)
            case .km(let km): sum + km
            // Nobody knows, so there is no room for more.
            case .tap: .infinity
            }
        }
        return all - (here.km - state.partStart.km)
    }
}
