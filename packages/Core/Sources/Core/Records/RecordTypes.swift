/// Distances with a best time. The raw values are the stored names.
public enum RunDistance: String, Hashable, Codable, Sendable, CaseIterable {
    case m100 = "run_100m"
    case m200 = "run_200m"
    case m400 = "run_400m"
    case m800 = "run_800m"
    case k1 = "run_1k"
    case mile = "run_mile"
    case k5 = "run_5k"
    case k10 = "run_10k"
    case half = "run_half"
    case marathon = "run_marathon"

    public var meters: Double {
        switch self {
        case .m100: 100
        case .m200: 200
        case .m400: 400
        case .m800: 800
        case .k1: 1000
        case .mile: 1609.344
        case .k5: 5000
        case .k10: 10_000
        case .half: 21_097.5
        case .marathon: 42_195
        }
    }

    /// Seconds between round times. `nil` for distances without a next mark.
    var nextStep: Int? {
        switch self {
        case .k1, .mile: 5
        case .k5: 15
        case .k10: 30
        case .m100, .m200, .m400, .m800, .half, .marathon: nil
        }
    }
}

public enum JumpKind: String, Hashable, Codable, Sendable, CaseIterable {
    case armsSwinging = "jump_abalakov"
    case handsOnHips = "jump_cmj"
    case broad = "jump_broad"
}

/// How a result was measured. The raw values are the stored names.
public enum ResultMethod: String, Hashable, Codable, Sendable {
    case race = "race_clock"
    case handTimed = "hand_timed"
    case watch, treadmill, tape
    case wallReach = "wall_reach"
    case mat
    case phoneApp = "phone_app"
    case ownVideo = "own_video"
    case lifted, other

    /// Timed over a distance that was marked out.
    var isOfficial: Bool { self == .race || self == .handTimed }
}

/// What a card is about. A new best is said at most once in 14 days for each.
public enum RecordSubject: Hashable, Sendable {
    case run(RunDistance)
    /// By exercise ID.
    case lift(String)
    case jump(JumpKind)
}

/// Time off training of 14 days or more.
public enum TimeOff: Hashable, Sendable {
    /// Not back yet.
    case still
    /// The first training day after it.
    case backSince(LocalDate)

    /// The last long break, or `nil` if there was none. `trainingDays` can be in any order.
    public static func last(
        in trainingDays: [LocalDate], today: LocalDate, config: RecordConfig = RecordConfig()
    ) -> TimeOff? {
        let days = trainingDays.filter { $0 <= today }.sorted()
        guard let newest = days.last else { return nil }
        if today.days(since: newest) > config.longBreakDays { return .still }
        for (before, after) in zip(days, days.dropFirst()).reversed()
        where after.days(since: before) > config.longBreakDays {
            return .backSince(after)
        }
        return nil
    }
}

/// What the rest of the app knows today that changes what one card says.
public struct CardState: Hashable, Sendable {
    /// An area this loads is at `stop` or `worse`.
    public var isSore: Bool
    public var isIll: Bool
    public var isCutting: Bool
    /// A race takes the place of this card's next mark.
    public var hasRace: Bool
    public var timeOff: TimeOff?

    public init(
        isSore: Bool = false, isIll: Bool = false, isCutting: Bool = false, hasRace: Bool = false,
        timeOff: TimeOff? = nil
    ) {
        self.isSore = isSore
        self.isIll = isIll
        self.isCutting = isCutting
        self.hasRace = hasRace
        self.timeOff = timeOff
    }

    /// Also for a mark that comes from the plan, such as next week's run-walk pattern.
    public func showsNextMark(
        forLift: Bool = false, today: LocalDate, config: RecordConfig = RecordConfig()
    ) -> Bool {
        if hasRace || isSore || isIll || (forLift && isCutting) { return false }
        return switch timeOff {
        case nil: true
        case .still: false
        case .backSince(let day): today.days(since: day) >= config.backDays
        }
    }
}

/// "Lately": recent results against earlier ones.
public struct Change: Hashable, Sendable {
    public enum Verdict: Hashable, Sendable {
        case better, aboutTheSame, lower
    }

    /// Seconds, seconds a kilometer, kilograms or centimeters.
    public let recent: Double
    public let earlier: Double
    /// When the earlier result was, for "since October".
    public let earlierDay: LocalDate
    /// Above 0 is better, also for times. Not rounded.
    public let percent: Double
    public let verdict: Verdict

    /// For display, without a sign.
    public var wholePercent: Int { Int(abs(percent).rounded()) }

    init?(recent: Double, earlier: Double, earlierDay: LocalDate, lessIsBetter: Bool, same: Double) {
        guard earlier > 0 else { return nil }
        self.recent = recent
        self.earlier = earlier
        self.earlierDay = earlierDay
        percent = (lessIsBetter ? earlier - recent : recent - earlier) / earlier * 100
        verdict = abs(percent) <= same + 1e-9 ? .aboutTheSame : percent > 0 ? .better : .lower
    }
}

/// The line under a finished workout, or after typing a result.
public struct RecordLine: Hashable, Sendable {
    public enum Kind: Int, Hashable, Sendable {
        /// "Your starting point"
        case startingPoint
        case bestInAYear
        case newBest
        /// "First 5K here"
        case firstAtDistance
    }

    public enum Result: Hashable, Sendable {
        case run(RunResult)
        case lift(LiftMark)
        case jump(JumpResult)
    }

    public let subject: RecordSubject
    public let kind: Kind
    public let result: Result
    /// How much better than the old one, as a share of it.
    let gain: Double

    /// One a workout. A first at a distance comes only once, so it goes before a new best.
    static func biggest(_ lines: [RecordLine]) -> RecordLine? {
        var best: RecordLine?
        for line in lines {
            if let best, (line.kind.rawValue, line.gain) <= (best.kind.rawValue, best.gain) { continue }
            best = line
        }
        return best
    }
}

extension RecordConfig {
    /// Whether a new best may be said at all: from the third day on, and not again within 14 days.
    ///
    /// - Parameter hasOlderTypedOrImported: From an earlier day. Then the first two days aren't the user's first.
    func allowsNewBest(
        on day: LocalDate, after earlier: [LocalDate], hasOlderTypedOrImported: Bool, lastSaid: LocalDate?
    ) -> Bool {
        if let lastSaid, day.days(since: lastSaid) < lineGapDays { return false }
        return hasOlderTypedOrImported || Set(earlier.filter { $0 < day }).count >= firstDays - 1
    }

    func isInYear(_ day: LocalDate, before today: LocalDate) -> Bool { today.days(since: day) <= yearDays }

    /// Results of the last weeks and of the weeks they are compared with. `nil` if either
    /// has fewer than `atLeast`, or nothing should be compared today.
    func periods<Item>(
        _ items: [Item], day: (Item) -> LocalDate, today: LocalDate, state: CardState, recent: Int,
        earlier: Range<Int>, atLeast: Int = 1
    ) -> (recent: [Item], earlier: [Item])? {
        guard !state.isSore, state.timeOff != .still else { return nil }
        func age(_ item: Item) -> Int { today.days(since: day(item)) }
        var known = items.filter { age($0) >= 0 }.sorted { day($0) < day($1) }
        if case .backSince(let back) = state.timeOff { known = known.filter { day($0) >= back } }

        var new = known.filter { age($0) < recent }
        var old = known.filter { earlier.contains(age($0)) }
        if old.count < atLeast {
            // A shorter history: the first results stand in once they are old enough.
            guard known.count >= atLeast, let first = known.first, age(first) < earlier.upperBound,
                age(known[atLeast - 1]) >= firstResultDays
            else { return nil }
            let lastOld = day(known[atLeast - 1])
            old = known.filter { day($0) <= lastOld }
            new = new.filter { day($0) > lastOld }
        }
        return new.count >= atLeast ? (new, old) : nil
    }
}
