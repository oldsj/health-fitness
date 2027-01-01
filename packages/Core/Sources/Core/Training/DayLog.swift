/// What one day of training came to. This is what travels to the watch, not the sessions.
public struct TrainingDay: Hashable, Codable, Sendable {
    public let day: LocalDate
    /// All running, races included.
    public internal(set) var runKm = 0.0
    /// The longest run that wasn't a race.
    public internal(set) var longestRunKm = 0.0
    public internal(set) var raceKm = 0.0
    /// The run in `raceKm` may have been a race, and nobody has said. `nil` when there is none.
    public internal(set) var possibleRaceKm: Double?
    public internal(set) var runs = 0
    /// One of the runs has no distance, so `runKm` isn't all of it. `nil` is no.
    public internal(set) var hasUnknownKm: Bool?
    public internal(set) var lifts = 0
    /// `training_day`: a run or a lift, a planned ride, a long or harder ride or walk, or another workout that wasn't
    /// short and easy. Not a short run that nobody planned.
    public internal(set) var isTraining = false
    /// All that `isTraining` is from is another sport or a walk, so it isn't the easy day that has to come after being
    /// sick. `nil` is no.
    public internal(set) var isOnlyOther: Bool?
    /// All that `isTraining` is from is a walk that the user didn't rate hard. `nil` is no.
    public internal(set) var isOnlyWalk: Bool?
    /// Whether it is one of the week's training days, and of the days in a row. A day with only a walk isn't, or
    /// someone who walks a lot every day would never get a run or a lift. It was no day of rest either.
    var usesTrainingDay: Bool { isTraining && isOnlyWalk != true }
    /// `hard_run`, or a ride, a walk or another workout as hard as one.
    public internal(set) var hasHardRun = false
    /// All that `hasHardRun` is from is another sport that nobody rated. `nil` is no.
    public internal(set) var isHardGuess: Bool?
    /// `heavy_legs`
    public internal(set) var hasHeavyLegs = false
    /// What counts for the week, by kind. A run of a kind that nobody knows is in `unnamed`.
    public internal(set) var kinds: [WorkoutKind: Int] = [:]
    public internal(set) var unnamed: [UnnamedRun] = []
    public var unknownRuns: Int { unnamed.count }
    /// Each run that is known to be an easy one, in km.
    var easyRuns: [Double] = []
    /// Easy and long runs, for the user's own pace.
    public internal(set) var steadyKm = 0.0
    public internal(set) var steadyMinutes = 0.0
    public internal(set) var longestRideMinutes = 0.0
    /// Of all that was done, but for walks that are no training: effort × minutes. `nil` if nobody knows, as in a day
    /// from before there was one.
    public internal(set) var load: Double? = 0
    /// What is known of `load` when some of it isn't.
    public internal(set) var leastLoad: Double?
    /// The IDs of what is in here, so nothing is added twice.
    @Sorted public internal(set) var sessions: Set<String> = []

    public init(day: LocalDate) { self.day = day }

    mutating func add(_ other: TrainingDay) {
        runKm += other.runKm
        longestRunKm = max(longestRunKm, other.longestRunKm)
        raceKm = max(raceKm, other.raceKm)
        possibleRaceKm = [possibleRaceKm, other.possibleRaceKm].compactMap(\.self).max()
        runs += other.runs
        hasUnknownKm = hasUnknownKm == true || other.hasUnknownKm == true ? true : nil
        lifts += other.lifts
        let trained = [self, other].filter(\.isTraining).map { $0.isOnlyOther == true }
        isOnlyOther = !trained.isEmpty && !trained.contains(false) ? true : nil
        let walked = [self, other].filter(\.isTraining).map { $0.isOnlyWalk == true }
        isOnlyWalk = !walked.isEmpty && !walked.contains(false) ? true : nil
        isTraining = isTraining || other.isTraining
        let guesses = [self, other].filter(\.hasHardRun).map { $0.isHardGuess == true }
        isHardGuess = !guesses.isEmpty && !guesses.contains(false) ? true : nil
        hasHardRun = hasHardRun || other.hasHardRun
        hasHeavyLegs = hasHeavyLegs || other.hasHeavyLegs
        kinds.merge(other.kinds, uniquingKeysWith: +)
        unnamed += other.unnamed
        easyRuns += other.easyRuns
        steadyKm += other.steadyKm
        steadyMinutes += other.steadyMinutes
        longestRideMinutes = max(longestRideMinutes, other.longestRideMinutes)
        let least = knownLoad + other.knownLoad
        load = load.flatMap { load in other.load.map { load + $0 } }
        leastLoad = load == nil ? least : nil
        sessions.formUnion(other.sessions)
    }

    var knownLoad: Double { load ?? leastLoad ?? 0 }
}

/// A run that matched no plan, and that nobody gave a kind.
public struct UnnamedRun: Hashable, Codable, Sendable {
    public internal(set) var km: Double
    /// `nil` when nobody knows the effort.
    public internal(set) var isHard: Bool?
    /// It is none of the week's runs, and makes no training day. Every limit counts it all the same. `nil` is no.
    var isShort: Bool?
}

/// The user's training by day, and which days are known at all.
///
/// A day inside `from...through` with no entry was a day off. A day outside it is unknown,
/// which is never the same as a day off. An entry there is what was seen of it, and there can be more.
public struct DayLog: Hashable, Codable, Sendable {
    /// How far back it goes.
    public static let daysKept = 90
    /// This week and the 3 before it, which the usual week is from.
    public static let usualWeekDays = 28
    /// What the user said about their longest run counts until the first known day is this far back.
    static let statedCountsUntil = 29

    /// Oldest first. Only days with something in them.
    public private(set) var days: [TrainingDay] = []
    /// The hard sessions in it whose kind is known, oldest first. `nil` in a log from before there were
    /// kinds.
    public private(set) var hardRuns: [HardRun]?
    /// What the paces of hard sessions follow from. `nil` without a result: then there are none.
    public internal(set) var best: BestResult?
    /// `nil` when no history could be read.
    public var from: LocalDate?
    public var through: LocalDate
    /// What the user said their longest run of the past month was. 0 is "I haven't run". Asked for
    /// once, and used only until there are 30 days of history.
    public var statedLongestKm: Double?
    /// How many work sets a lift of theirs usually has. It stands in for one without known sets, also for one that is
    /// added later. `nil` without any, or in a log from before there was one.
    public private(set) var usualLiftSets: Int?
    /// The first workout is less than 30 days back, and the days before it are empty only by the user's word.
    /// So how far they ran this month is still a question. `nil` is no.
    public var hasEmptyStart: Bool?
    /// The days between the last sync and a plan that went past them. Only while a week is laid out.
    private var gap: ClosedRange<LocalDate>?

    public init(
        runs: [Run] = [], lifts: [Lift] = [], rides: [Ride] = [], walks: [Walk] = [],
        others: [OtherWorkout] = [], from: LocalDate?,
        through: LocalDate, statedLongestKm: Double? = nil, config: TrainingConfig
    ) {
        self.from = from
        self.through = through
        self.statedLongestKm = statedLongestKm
        usualLiftSets = Lift.usualSets(lifts)
        add(runs: runs, lifts: lifts, rides: rides, walks: walks, others: others, config: config)
    }

    /// Adds sessions. One whose ID is already in here is skipped, so adding it again changes
    /// nothing. To correct a session, or to join a part to a run that is in here, make a new log.
    public mutating func add(
        runs: [Run] = [], lifts: [Lift] = [], rides: [Ride] = [], walks: [Walk] = [],
        others: [OtherWorkout] = [], config: TrainingConfig
    ) {
        var byDay = Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0) })
        var seen = days.reduce(into: Set()) { $0.formUnion($1.sessions) }
        let runs = runs.filter { !seen.contains($0.id) }.map(\.asPossible)
        func add(_ day: LocalDate, _ change: (inout TrainingDay) -> Void) {
            var new = TrainingDay(day: day)
            change(&new)
            byDay[day, default: TrainingDay(day: day)].add(new)
        }
        // Before runs are joined, or the distance of one part would stand for all of it.
        for run in runs {
            add(run.day) {
                $0.sessions = [run.id]
                $0.hasUnknownKm = run.km > 0 ? nil : true
            }
        }
        let joined = Run.joined(runs, config)
        let possibleRaces = possibleRaces(joined, config)
        /// Whether one of its parts has a kind. The whole run may have none.
        func hasPlannedPart(_ run: Run) -> Bool {
            runs.contains { part in
                part.kind != nil
                    && joined.last { ($0.start, $0.id) <= (part.start, part.id) }?.id == run.id
            }
        }
        for run in joined {
            // Until the user says so, it stands for one in everything that follows from how far they run.
            let mayBeRace = possibleRaces.contains(run.id)
            let isShort = run.isShort(config) && !mayBeRace && !hasPlannedPart(run)
            add(run.day) {
                $0.runKm = run.km
                if run.kind == .race || mayBeRace { $0.raceKm = run.km } else { $0.longestRunKm = run.km }
                if mayBeRace { $0.possibleRaceKm = run.km }
                $0.runs = 1
                $0.load = run.load(config).value
                $0.isTraining = !isShort
                $0.hasHardRun = run.isHard(config) || mayBeRace
                let isHard = run.effort.map { $0.value >= config.hardEffort }
                if let kind = run.kind {
                    $0.kinds = [WorkoutKind(kind): 1]
                    if kind == .easy, isHard != true, run.km > 0, !mayBeRace { $0.easyRuns = [run.km] }
                } else {
                    $0.unnamed = [UnnamedRun(km: run.km, isHard: isHard, isShort: isShort ? true : nil)]
                }
                // Minutes without a distance say nothing about the pace.
                if run.km > 0, run.kind != .race, !mayBeRace, run.kind != .quality,
                    run.kind != nil || isHard != true
                {
                    $0.steadyKm = run.km
                    $0.steadyMinutes = run.minutes
                }
            }
        }
        let usual = usualLiftSets
        for lift in lifts where lift.counts(config) && seen.insert(lift.id).inserted {
            add(lift.day) {
                $0.sessions = [lift.id]
                $0.lifts = 1
                $0.load = lift.load(config, usualSets: usual).value
                $0.kinds = [.lift: 1]
                $0.isTraining = true
                $0.hasHeavyLegs = lift.isHeavyOnLegs(config)
            }
        }
        for ride in rides where seen.insert(ride.id).inserted {
            add(ride.day) {
                $0.sessions = [ride.id]
                $0.isTraining = ride.isTraining(config)
                $0.hasHardRun = ride.isHard(config)
                $0.longestRideMinutes = ride.minutes
                $0.load = ride.load(config).value
                if ride.countsForWeek(config) { $0.kinds = [.ride: 1] }
            }
        }
        for walk in walks where walk.countsForWeek(config) && seen.insert(walk.id).inserted {
            add(walk.day) {
                $0.sessions = [walk.id]
                $0.kinds = [.walk: 1]
                $0.isTraining = walk.isTraining(config)
                $0.isOnlyOther = $0.isTraining ? true : nil
                $0.hasHardRun = walk.isHard(config)
                $0.isOnlyWalk = $0.isTraining && !$0.hasHardRun ? true : nil
                $0.load = walk.load(config).value
            }
        }
        for other in others where other.counts(config) && seen.insert(other.id).inserted {
            add(other.day) {
                $0.sessions = [other.id]
                $0.load = other.load(config).value
                $0.isTraining = other.isTraining(config)
                $0.isOnlyOther = $0.isTraining ? true : nil
                $0.hasHardRun = other.isHard(config)
                $0.isHardGuess = $0.hasHardRun && other.effort == nil ? true : nil
            }
        }
        days = byDay.values.sorted { $0.day < $1.day }
    }

    /// The IDs of the runs that are far longer than any other in the 30 days around them, if nobody has said whether
    /// they were a race. The longest first, because one can hide the next. Also those that are too old to ask about:
    /// one of last month would hide the race of this one.
    private func possibleRaces(_ runs: [Run], _ config: TrainingConfig) -> Set<String> {
        var found: Set<String> = []
        let open = runs.filter { $0.isRaceOpen && $0.km >= config.raceAsksFromKm }
        for run in open.sorted(by: { ($0.km, $0.id) > ($1.km, $1.id) }) {
            func isNear(_ day: LocalDate) -> Bool { abs(day.days(since: run.day)) <= 30 }
            let others =
                runs.filter {
                    $0.id != run.id && $0.kind != .race && !found.contains($0.id) && isNear($0.day)
                }
                .map(\.km) + days.filter { isNear($0.day) }.map(\.longestRunKm)
            let next = max(others.max() ?? 0, statedKm(on: through) ?? 0)
            if run.km > config.raceAsksAbove * next { found.insert(run.id) }
        }
        return found
    }

    /// The longest run of the last 30 days that may have been a race. Ask the user. Until they say, the most to
    /// run comes from the next longest one, and the easy days after a race hold.
    public func possibleRace(on day: LocalDate) -> (day: LocalDate, km: Double)? {
        window(day, from: 29, to: 0).compactMap { entry in entry.possibleRaceKm.map { (entry.day, $0) } }
            .max { ($0.1, $0.0) < ($1.1, $1.0) }
    }

    /// Whether the session with this ID is in here.
    public func has(_ session: String) -> Bool { days.contains { $0.sessions.contains(session) } }

    mutating func add(_ entry: TrainingDay) {
        if let index = days.firstIndex(where: { $0.day == entry.day }) {
            days[index].add(entry)
        } else {
            days.append(entry)
            days.sort { $0.day < $1.day }
        }
    }

    /// Adds the kinds of quality runs. One that is in here already is skipped.
    mutating func add(hardRuns new: [HardRun]) {
        let known = Set((hardRuns ?? []).map(\.id))
        let all = (hardRuns ?? []) + new.filter { !known.contains($0.id) }
        hardRuns = all.sorted { ($0.day, $0.id) < ($1.day, $1.id) }
    }

    /// Leaves out what is older, so that it makes no difference how old the log is.
    mutating func forget(before day: LocalDate) {
        from = from.map { max($0, day) }
        days.removeAll { $0.day < day }
        hardRuns?.removeAll { $0.day < day }
    }

    /// Leaves out what was done on one day.
    mutating func forget(_ day: LocalDate) {
        days.removeAll { $0.day == day }
        hardRuns?.removeAll { $0.day == day }
    }

    /// `nil` when nothing is known of the day. A known day without training comes back empty. What an open
    /// day doesn't have in it is unknown.
    public subscript(day: LocalDate) -> TrainingDay? {
        if let entry = days.last(where: { $0.day <= day }), entry.day == day { return entry }
        return isKnown(day) && !isOpen(day) ? TrainingDay(day: day) : nil
    }

    /// A day after the last sync. One device may have seen something on it, but not all there was.
    func isOpen(_ day: LocalDate) -> Bool {
        guard let from, from <= day else { return false }
        return day > through || gap?.contains(day) == true
    }

    /// Takes the days from `today` to `last` as planned. The ones that nobody knows before them stay open.
    mutating func plan(from today: LocalDate, through last: LocalDate) {
        let next = through.adding(days: 1)
        if next < today { gap = next...today.adding(days: -1) }
        through = max(through, last)
    }

    public func isKnown(_ day: LocalDate) -> Bool {
        guard let from else { return false }
        return from <= day && day <= through
    }

    /// The days from `first` to `last` days before `day`, for example 6 to 0 for a week.
    private func window(_ day: LocalDate, from first: Int, to last: Int) -> some Sequence<TrainingDay> {
        days.lazy.filter { (last...first).contains(day.days(since: $0.day)) }
    }

    private func isKnown(_ day: LocalDate, from first: Int, to last: Int) -> Bool {
        isKnown(day.adding(days: -first)) && isKnown(day.adding(days: -last))
    }
}

// MARK: - Quantities

extension DayLog {
    /// `acute_km`: running in the 7 days up to and including `day`. `nil` if one is unknown.
    ///
    /// - Parameter races: Whether a day with a race counts.
    public func weekKm(on day: LocalDate, races: Bool = true) -> Double? {
        isKnown(day, from: 6, to: 0) ? km(from: day.adding(days: -6), through: day, races: races) : nil
    }

    /// Running on the days that are known, at least.
    func km(from first: LocalDate, through last: LocalDate, races: Bool) -> Double {
        days.reduce(0) {
            first <= $1.day && $1.day <= last && (races || $1.raceKm == 0) ? $0 + $1.runKm : $0
        }
    }

    /// `chronic_km`: the usual week, from the 3 weeks before this one. `nil` with less history.
    public func usualWeekKm(on day: LocalDate) -> Double? {
        let first = Self.usualWeekDays - 1
        return isKnown(day, from: first, to: 7)
            ? window(day, from: first, to: 7).reduce(0) { $0 + $1.runKm } / 3 : nil
    }

    /// This week with today's plan against the usual week. `nil` with too little history.
    public func acwr(
        on day: LocalDate, plannedKm: Double, config: TrainingConfig
    ) -> Double? {
        weekKm(on: day) == nil ? nil : acwrAtLeast(on: day, plannedKm: plannedKm, config: config)
    }

    /// The same from the days that are known, when some of this week haven't synced yet.
    func acwrAtLeast(on day: LocalDate, plannedKm: Double, config: TrainingConfig) -> Double? {
        guard let usual = usualWeekKm(on: day), usual >= config.acwrMinUsualKm else { return nil }
        return (window(day, from: 6, to: 0).reduce(0) { $0 + $1.runKm } + plannedKm) / usual
    }

    /// `load_ratio`: the load of all training in the 7 days up to today, with today's plan, against the usual
    /// week, as in `acwr`. `nil` unless everything in the usual week is known. What nobody knows of this week can
    /// only make it higher.
    func loadRatioAtLeast(on day: LocalDate, planned: Double, config: TrainingConfig) -> Double? {
        usualLoad(on: day, config: config).map { usual in
            window(day, from: 6, to: 0).reduce(planned) { $0 + $1.knownLoad } / usual
        }
    }

    /// The usual week of `load_ratio`.
    func usualLoad(on day: LocalDate, config: TrainingConfig) -> Double? {
        let first = Self.usualWeekDays - 1
        let before = window(day, from: first, to: 7).map(\.load)
        guard isKnown(day, from: first, to: 7), !before.contains(nil) else { return nil }
        let usual = before.compactMap(\.self).reduce(0, +) / 3
        return usual >= config.loadMinUsual ? usual : nil
    }

    /// `longest_30`: the longest single run in 30 days, races left out. `nil` if none is known.
    public func longestKm(on day: LocalDate) -> Double? {
        longest(day, from: 29, to: 0)
    }

    private func longest(_ day: LocalDate, from first: Int, to last: Int) -> Double? {
        [window(day, from: first, to: last).map(\.longestRunKm).max(), statedKm(on: day)]
            .compactMap(\.self).filter { $0 > 0 }.max()
    }

    /// They said they run, and that answer still counts.
    func saysTheyRun(on day: LocalDate) -> Bool { statedKm(on: day) ?? 0 > 0 }

    /// What the user said, while it still counts. An old answer must not come back when the last
    /// days haven't synced.
    func statedKm(on day: LocalDate) -> Double? {
        hasMonth(before: day) ? nil : statedLongestKm
    }

    /// `run_cap`: the furthest any run but a race may go today.
    ///
    /// - Parameter step: How far past the longest run a run may go. Smaller with a sore spot.
    public func runCapKm(
        on day: LocalDate, step: Double? = nil, config: TrainingConfig
    ) -> Double {
        guard let longest = longestKm(on: day) else { return config.runCapFloorKm }
        let isNewLongest = longest > self.longest(day, from: 29, to: 7) ?? 0
        return max(longest * (isNewLongest ? 1 : 1 + (step ?? config.runStep)), config.runCapFloorKm)
    }

    /// There aren't 30 days of history that anyone recorded, and the user hasn't said how long their longest
    /// run was.
    public func needsLongestRun(on day: LocalDate) -> Bool {
        statedLongestKm == nil && asksLongestRun(on: day)
    }

    /// The user's answer to that, for as long as it is a question. They have to see it to put a typing
    /// mistake right.
    public func longestRunAnswer(on day: LocalDate) -> Double? {
        asksLongestRun(on: day) ? statedLongestKm : nil
    }

    private func asksLongestRun(on day: LocalDate) -> Bool { hasEmptyStart == true || !hasMonth(before: day) }

    private func hasMonth(before day: LocalDate) -> Bool {
        from.map { day.days(since: $0) >= Self.statedCountsUntil } ?? false
    }

    /// What a cap on 7 days leaves for today. An unknown day counts as an even share of it, and an open day
    /// before today as at least that.
    /// If no history can be read at all, only the runs that are in here count: with a share for
    /// each unknown day nobody would run again.
    ///
    /// - Parameter first: The day the cap began. Running before it was allowed, so it isn't
    ///   held against the user.
    func kmLeft(on day: LocalDate, of weekKm: Double, since first: LocalDate? = nil) -> Double {
        let back = first.map { min(6, max(0, day.days(since: $0))) } ?? 6
        let unknown = from == nil ? 0 : (0...back).count { self[day.adding(days: -$0)] == nil }
        let done = window(day, from: back, to: 0).reduce(0) { $0 + $1.runKm }
        let unseen = window(day, from: back, to: 0).filter { $0.day < day && isOpen($0.day) }
            .reduce(0) { $0 + max(0, weekKm / 7 - $1.runKm) }
        return max(0, weekKm - done - Double(unknown) * weekKm / 7 - unseen)
    }

    /// Runs in the 6 days before `day` and on it. A day that hasn't synced may have had one.
    ///
    /// - Parameter today: For a later `day`. What nobody knows ends before it.
    func runsInWeek(on day: LocalDate, asOf today: LocalDate? = nil) -> Int {
        countInWeek(on: day, asOf: today, \.runs)
    }

    /// The same for quality runs, with the unnamed ones that may have been one.
    func qualityInWeek(on day: LocalDate, asOf today: LocalDate? = nil) -> Int {
        countInWeek(on: day, asOf: today) {
            ($0.kinds[.quality] ?? 0) + $0.unnamed.count { $0.isHard != false }
        }
    }

    /// An open day counts as at least one, whatever was seen on it.
    private func countInWeek(
        on day: LocalDate, asOf today: LocalDate?, _ count: (TrainingDay) -> Int
    ) -> Int {
        window(day, from: 6, to: 0).reduce(0) { $0 + count($1) }
            + openDays(before: day, asOf: today).count { self[$0].map(count) ?? 0 == 0 }
    }

    /// Of the 6 days before `day`, the ones that haven't synced. Today isn't over, so it is none of them, and
    /// neither is a day from before anything is known.
    func openDays(before day: LocalDate, asOf today: LocalDate? = nil) -> [LocalDate] {
        (1...6).reversed().map { day.adding(days: -$0) }.filter { $0 < today ?? day && isOpen($0) }
    }

    /// The kind that an unnamed run looks like. A long one is clearly longer than the user's usual
    /// run, and not far from the longest, in the 30 days before that week.
    func look(of run: UnnamedRun, on day: LocalDate) -> WorkoutKind {
        let before = day.weekStart.adding(days: -1)
        let usual = window(before, from: 29, to: 0).map(\.longestRunKm).filter { $0 > 0 }.sorted()
        if let longest = longestKm(on: before), run.km >= 0.8 * longest,
            run.km >= 1.2 * (usual.isEmpty ? 0 : usual[(usual.count - 1) / 2])
        {
            return .long
        }
        return run.isHard == true ? .quality : .easy
    }

    /// The median easy run of the 30 days before the week of `day`. `nil` without one.
    func usualEasyKm(on day: LocalDate) -> Double? {
        let easy = window(day.weekStart.adding(days: -1), from: 29, to: 0).flatMap { entry in
            entry.easyRuns
                + entry.unnamed.filter {
                    $0.km > 0 && $0.km != entry.possibleRaceKm && look(of: $0, on: entry.day) == .easy
                }.map(\.km)
        }.sorted()
        return easy.isEmpty ? nil : easy[(easy.count - 1) / 2]
    }

    /// `hard_run` on that day. Whether an unnamed run was a long one, only the runs before it show.
    func hasHardRun(on day: LocalDate) -> Bool {
        guard let entry = self[day] else { return false }
        return entry.hasHardRun || entry.unnamed.contains { look(of: $0, on: day) == .long }
    }

    /// `base_km`: the median of the last four 7-day totals, without race days. Uses the weeks
    /// that are known. `nil` if none is.
    ///
    /// - Parameter unknownIsNone: Counts a day that nobody knows as one without a run.
    public func baseKm(on day: LocalDate, unknownIsNone: Bool = false) -> Double? {
        let totals = (0..<4).compactMap { week -> Double? in
            let last = week * 7
            guard unknownIsNone || isKnown(day, from: last + 6, to: last) else { return nil }
            return window(day, from: last + 6, to: last).reduce(0) { $0 + ($1.raceKm > 0 ? 0 : $1.runKm) }
        }.sorted()
        guard !totals.isEmpty else { return nil }
        return (totals[(totals.count - 1) / 2] + totals[totals.count / 2]) / 2
    }

    /// The average day of the four weeks of `base_km`, times 7. `nil` if all of them are known.
    private func knownDaysWeekKm(on day: LocalDate) -> Double? {
        let last = Self.usualWeekDays - 1
        guard let from, isKnown(day), !isKnown(day.adding(days: -last)) else { return nil }
        let km = window(day, from: last, to: 0).reduce(0) { $0 + ($1.raceKm > 0 ? 0 : $1.runKm) }
        return km / Double(day.days(since: from) + 1) * 7
    }

    /// Training days in a row, up to and including `day`. A day that hasn't synced yet counts,
    /// because it could have been one. Before the first known day only what was seen counts. A day with only a walk
    /// ends the row (`usesTrainingDay`).
    public func daysInRow(through day: LocalDate) -> Int {
        var count = 0
        var current = day
        while isOpen(current) || self[current]?.usesTrainingDay ?? false {
            count += 1
            current = current.adding(days: -1)
        }
        return count
    }

    /// What an issue needs to know about the running before it was opened.
    ///
    /// Of a week that began before the first known day, what is known counts. That is at least what was run,
    /// so a hold at it is at most too low. Without it a sore spot would get no hold at all.
    public func runningBefore(_ day: LocalDate, config: TrainingConfig) -> RunningBefore {
        let weeks = [0, 7].map { first in
            isKnown(day.adding(days: -first)) ? Array(window(day, from: first + 6, to: first)) : nil
        }
        let both = weeks.compactMap(\.self)
        let km = both.map { $0.reduce(0) { $0 + $1.runKm } }
        // Someone who stopped running because it hurt still had an old week.
        let beforeBreak = lastBreak(on: day, config)?.lastRun
        let hasRun = window(day, from: 89, to: 0).contains { $0.runs > 0 }
        let usualDay = beforeBreak.flatMap { baseKm(on: $0) == nil ? nil : $0 } ?? day
        return RunningBefore(
            usualWeekKm: baseKm(on: usualDay), knownDaysWeekKm: knownDaysWeekKm(on: usualDay),
            hasRunIn90Days: hasRun ? true : isKnown(day, from: 89, to: 0) ? false : nil,
            twoWeekAverageKm: both.count == 2 ? (km[0] + km[1]) / 2 : nil,
            longestKm: both.count == 2 ? both.joined().map(\.longestRunKm).max() ?? 0 : nil,
            runDaysLastWeek: weeks[0]?.count { $0.runs > 0 },
            runDaysWeekBefore: weeks[1]?.count { $0.runs > 0 },
            liftDaysLastWeek: weeks[0]?.count { $0.lifts > 0 },
            liftDaysWeekBefore: weeks[1]?.count { $0.lifts > 0 })
    }
}

/// The running just before a sore spot was logged. Kept with the issue, because later weeks
/// are held against it and would otherwise shrink with every easy week.
public struct RunningBefore: Hashable, Codable, Sendable {
    /// `base_km` that day, or before a break that was still going on or had just ended.
    public var usualWeekKm: Double?
    /// 7 average days, when some of those four weeks weren't known. The median of one or two weeks can be far
    /// more than they ran, so a bone starts from a share of this if it is less.
    public var knownDaysWeekKm: Double?
    /// `nil` when there was no run in what is known, but not all of it is known.
    public var hasRunIn90Days: Bool?
    /// Average of the last two weeks as actually run.
    public var twoWeekAverageKm: Double?
    /// Longest run in those two weeks.
    public var longestKm: Double?
    public var runDaysLastWeek: Int?
    public var runDaysWeekBefore: Int?
    public var liftDaysLastWeek: Int?
    public var liftDaysWeekBefore: Int?

    public init(
        usualWeekKm: Double? = nil, knownDaysWeekKm: Double? = nil, hasRunIn90Days: Bool? = nil,
        twoWeekAverageKm: Double? = nil,
        longestKm: Double? = nil,
        runDaysLastWeek: Int? = nil, runDaysWeekBefore: Int? = nil, liftDaysLastWeek: Int? = nil,
        liftDaysWeekBefore: Int? = nil
    ) {
        self.usualWeekKm = usualWeekKm
        self.knownDaysWeekKm = knownDaysWeekKm
        self.hasRunIn90Days = hasRunIn90Days
        self.twoWeekAverageKm = twoWeekAverageKm
        self.longestKm = longestKm
        self.runDaysLastWeek = runDaysLastWeek
        self.runDaysWeekBefore = runDaysWeekBefore
        self.liftDaysLastWeek = liftDaysLastWeek
        self.liftDaysWeekBefore = liftDaysWeekBefore
    }
}

// MARK: - Single runs

extension DayLog {
    /// The longest run of that day, races left out. `nil` if there was none, or nobody knows.
    func runKm(on day: LocalDate) -> Double? {
        days.first { $0.day == day }.flatMap { $0.longestRunKm > 0 ? $0.longestRunKm : nil }
    }

    /// All that was run on that day, races too. `nil` if a run has no distance: unknown is not zero.
    func allKm(on day: LocalDate) -> Double? {
        guard let entry = days.first(where: { $0.day == day }) else { return 0 }
        // A log from before there was a mark has only the sum.
        let isUnknown = entry.hasUnknownKm == true || entry.runs > 0 && entry.runKm == 0
        return isUnknown ? nil : entry.runKm
    }

    /// Whether every day has synced and has a distance for all of its runs.
    func knowsKm(from first: LocalDate, through last: LocalDate) -> Bool {
        isSynced(from: first, through: last)
            && !days.contains { first <= $0.day && $0.day <= last && allKm(on: $0.day) == nil }
    }

    /// The same for the load.
    func knowsLoad(from first: LocalDate, through last: LocalDate) -> Bool {
        isSynced(from: first, through: last)
            && !days.contains { first <= $0.day && $0.day <= last && $0.load == nil }
    }

    /// Something can be known of a day that hasn't synced, but never all of it.
    private func isSynced(from first: LocalDate, through last: LocalDate) -> Bool {
        isKnown(first) && isKnown(last) && gap.map { $0.upperBound < first || last < $0.lowerBound } ?? true
    }

    /// What was run on that day leaves this much of a limit. Nothing if nobody knows how far that was.
    func left(of km: Double, on day: LocalDate) -> Double { allKm(on: day).map { max(0, km - $0) } ?? 0 }

    func hasRun(from first: LocalDate, through last: LocalDate) -> Bool {
        days.contains { first <= $0.day && $0.day <= last && $0.runs > 0 }
    }

    /// The latest run before `day` that felt fine, or a shorter one since then that didn't, or
    /// that nobody said anything about. Races are left out. Without a fine one it is `floor` at
    /// most.
    func lastFineKm(before day: LocalDate, floor: Double, _ isFine: (LocalDate) -> Bool) -> Double {
        var shortest = Double.infinity
        for entry in days.reversed() where entry.day < day && entry.longestRunKm > 0 {
            shortest = min(shortest, entry.longestRunKm)
            if isFine(entry.day) { return shortest }
        }
        return min(shortest, floor)
    }

    /// Training days in a row up to yesterday, for the rest that is due. When none of the last days
    /// is known there is no row to go by, or it would be rest every day until the next sync.
    func daysInRow(before day: LocalDate, config: TrainingConfig) -> Int {
        let isAnyKnown = (1...max(1, config.maxDaysInRow)).contains {
            isKnown(day.adding(days: -$0)) || self[day.adding(days: -$0)] != nil
        }
        return isAnyKnown ? daysInRow(through: day.adding(days: -1)) : 0
    }

    /// Whether there was a day with training and without a hard run. Another sport alone isn't one, because nobody
    /// knows what it was like, and neither is a walk, however long. An easy run is, also with one of those on the same
    /// day.
    func hasEasyDay(from first: LocalDate, before last: LocalDate) -> Bool {
        easyDays(from: first, before: last) > 0
    }

    func easyDays(from first: LocalDate, before last: LocalDate) -> Int {
        days.count { entry in
            first <= entry.day && entry.day < last && entry.isTraining && entry.isOnlyOther != true
                && (entry.isHardGuess == true || !hasHardRun(on: entry.day))
        }
    }
}

// MARK: - Breaks and races

extension DayLog {
    /// Seven days or more without a run, now or just before the first runs back.
    public struct RunBreak: Hashable, Codable, Sendable {
        /// At least this many full days without a run. `nil` if no earlier run is known.
        public var daysOff: Int?
        public var isRunWalk: Bool
        /// What the first week back may add up to. `nil` if there was no usual week before the
        /// break, or nobody knows it. A share of nothing would be a ban, so then the number of
        /// runs is limited instead (`start_runs_per_week`).
        public var maxWeekKm: Double?
    }

    /// `nil` when there is no break, and in the second week back.
    public func runBreak(on day: LocalDate, config: TrainingConfig) -> RunBreak? {
        lastBreak(on: day, config).map { last in
            let usualKm = last.lastRun.flatMap { baseKm(on: $0) }
            let hasRunLately = (statedKm(on: day) ?? 0) > 0
            return RunBreak(
                daysOff: last.match == nil ? nil : last.daysOff,
                isRunWalk: last.match?.isRunWalk == true || (!config.isUsualWeek(usualKm) && !hasRunLately),
                maxWeekKm: last.match.flatMap { config.weekKm($0.share, of: usualKm) })
        }
    }

    /// Running since the last break of 7 days or more, from the second week back on.
    ///
    /// `mostKm` is the most in 7 days, leaving out the last 7, so it can grow by one step a week and
    /// not by one a day. `nil` without a break in what is known, and in the first week back, when
    /// `runBreak` has the limit.
    func weekAfterBreak(
        on day: LocalDate, config: TrainingConfig
    ) -> (first: LocalDate, oldKm: Double?, mostKm: Double)? {
        let runDays = days.filter { $0.runs > 0 && $0.day <= day }.map(\.day)
        guard
            let back = Array(zip(runDays, runDays.dropFirst())).last(where: { before, run in
                config.breakRule(daysOff: run.days(since: before) - 1) != nil
            }), day.days(since: back.1) >= 7
        else { return nil }
        let ends =
            [back.1.adding(days: 6)]
            + (0...max(0, day.days(since: back.1) - 7)).map { back.1.adding(days: $0) }
        let most = ends.map { km(from: $0.adding(days: -6), through: $0, races: false) }.max() ?? 0
        return (back.1, baseKm(on: back.0), most)
    }

    /// The break that is still going on or just ended, and the last run before it. No `match`
    /// means that nobody knows of an earlier run: there may have been a break.
    private func lastBreak(
        on day: LocalDate, _ config: TrainingConfig
    ) -> (lastRun: LocalDate?, daysOff: Int, match: TrainingConfig.Break?)? {
        let runDays = days.filter { $0.runs > 0 && $0.day <= day }.map(\.day)
        // Each run of the first week back, and today as the next one.
        let recent = runDays.filter { day.days(since: $0) < 7 } + [day]
        for back in Set(recent).sorted() {
            let before = runDays.last { $0 < back }
            // Without an earlier run, as many days as anyone knows about.
            let daysOff = before.map { back.days(since: $0) - 1 } ?? from.map { back.days(since: $0) } ?? 0
            let match = config.breakRule(daysOff: daysOff)
            guard match != nil || before == nil else { continue }
            return (before, daysOff, match)
        }
        return nil
    }

    public struct AfterRace: Hashable, Codable, Sendable {
        public var daysSince: Int
        public var km: Double
        /// Rest days. After them, easy only.
        public var isRest: Bool
        /// Nobody has said whether it was one.
        public var isOnlyPossible = false
    }

    /// The recovery days of a race that still count on `day`. With two, the stricter one.
    public func afterRace(on day: LocalDate, config: TrainingConfig) -> AfterRace? {
        days.compactMap { entry -> AfterRace? in
            let since = day.days(since: entry.day)
            guard entry.raceKm > 0, since >= 0, let recovery = config.raceRecovery(km: entry.raceKm),
                since <= recovery.easyUntilDay
            else { return nil }
            return AfterRace(
                daysSince: since, km: entry.raceKm, isRest: since <= recovery.restDays,
                isOnlyPossible: entry.raceKm == entry.possibleRaceKm)
        }.max { !$0.isRest && $1.isRest }
    }
}
