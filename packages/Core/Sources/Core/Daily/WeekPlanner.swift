/// What the rest of a week holds, day by day.
struct LaidWeek {
    struct Day {
        var date: LocalDate
        var cell: Cell
        /// The cell's workouts, in order, with their lengths. Empty for rest.
        var workouts: [Workout]
    }

    var days: [Day]
    var lightLegsOn: LocalDate?
    /// Everything done and planned so far, as if the plan had been followed.
    var log: DayLog

    func kinds(on date: LocalDate) -> [WorkoutKind] {
        days.first { $0.date == date }?.workouts.map(\.kind) ?? []
    }
}

/// Lays out the week around one day: what is still owed, on which days, and how long each one is.
struct WeekPlanner {
    /// What the week has to hold to, on top of the week's own rules.
    struct Bounds {
        /// For the days after today.
        var later = Limits()
        /// Caps on 7 days, and the day each began.
        var weekCaps: [(km: Double, from: LocalDate?)] = []
        /// A day that has to be easy.
        var easyDay: LocalDate?
        /// The usual week when a sore joint was logged.
        var jointWeekKm: Double?
        /// A healing bone starts the run-walk table at its first week.
        var healing: (since: LocalDate, openedOn: LocalDate)?
    }

    /// What is asked of one layout.
    struct Ask {
        /// Today's own. `nil` treats today like any other day.
        var limits: Limits?
        var minutes: Int?
        var hasCaution = false
        /// What today holds, whatever the week's own rules say. For what the user chose, a race and
        /// a day that is done.
        var fixed: [Workout]?
        /// What is left of a day with two.
        var only: [WorkoutKind]?
        /// A move by hand may go further than a missed run moves by itself.
        var ignoresDeadlines = false
        /// Leaves yesterday's hard run or lift to the daily rules, which say so.
        var ignoresYesterday = false
        /// The week that the user arranged.
        var kept: [PlannedWorkout] = []
    }

    let config: Config
    /// The first day to lay out.
    let day: LocalDate
    /// Through now.
    let log: DayLog
    let bounds: Bounds
    let startWeek: Int?
    let saved: SavedWeek?
    let targets: WeekTargets?
    let daysOff: Set<LocalDate>
    /// The mix as it holds this week.
    let mix: Mix
    let lengths: RunLengths
    let done: DoneWeek
    let owed: Mix

    init(
        day: LocalDate, log: DayLog, bounds: Bounds, startWeek: Int?, saved: SavedWeek?,
        targets: WeekTargets?, daysOff: Set<LocalDate>, config: Config
    ) {
        self.config = config
        self.day = day
        self.log = log
        self.bounds = bounds
        self.startWeek = startWeek
        self.saved = saved
        self.targets = targets
        self.daysOff = daysOff

        var mix = Self.mix(config.plan)
        // Too new, or ruled out for longer than today: an easy run in its place.
        let blocked = bounds.later.blockedRuns
        if !log.isQualityDue(inWeekOf: day, config: config.plan) || blocked.contains(.quality) {
            mix.easy += mix.quality
            mix.quality = 0
        } else if let most = bounds.later.qualityPerWeek, mix.quality > most {
            mix.easy += mix.quality - most
            mix.quality = most
        }
        if startWeek != nil || blocked.contains(.long) {
            mix.easy += mix.long
            mix.long = 0
        }
        lengths = RunLengths(
            &mix, on: day, log: log, limits: bounds.later, startWeek: startWeek, targets: targets,
            jointWeekKm: bounds.jointWeekKm, config: config)
        self.mix = mix
        done = DoneWeek(log, on: day, mix: mix)
        var owed = mix
        for kind in WorkoutKind.allCases { owed[kind] = max(0, mix[kind] - done.mix[kind]) }
        let missed = done.missed(saved, before: day)
        for kind in WorkoutKind.allCases { owed[kind] = max(0, owed[kind] - missed[kind]) }
        self.owed = owed
    }

    /// The user's own, with rides in place of runs if they asked for that.
    static func mix(_ plan: PlanConfig) -> Mix {
        var mix = plan.mix.inRange
        if plan.ridesForRuns {
            mix.ride = min(6, mix.ride + mix.runs)
            (mix.long, mix.quality, mix.easy) = (0, 0, 0)
        }
        return mix
    }

    // MARK: The week

    var weekDays: [LocalDate] { (0..<7).map { day.weekStart.adding(days: $0) } }

    func lay(_ ask: Ask = Ask()) -> LaidWeek {
        let best = layout(ask).solve()
        return fill(best.cells, lightLegsOn: best.lightLegsOn, ask)
    }

    func layout(_ ask: Ask) -> WeekLayout {
        var layout = WeekLayout(
            days: weekDays.filter { $0 >= day }.map { layoutDay($0, ask) },
            maxTrainDays: config.plan.maxTrainDays, maxDaysInRow: config.training.maxDaysInRow)
        layout.owed = owed
        layout.done = done.mix
        layout.before = before
        if ask.ignoresYesterday {
            layout.before.hasHardRun = false
            layout.before.hasHeavyLegs = false
        }
        layout.trainedDays = weekDays.filter { $0 < day }.count { log[$0]?.isTraining == true }
        layout.intent = targets?.intent.map { $0 == .target ? .target : .finish } ?? .none
        layout.raceDay = targets?.raceDay
        layout.restDayBetweenRuns = bounds.later.restDayBetweenRuns
        layout.runsPerWeek = bounds.later.runsPerWeek
        layout.qualityPerWeek = bounds.later.qualityPerWeek
        return layout
    }

    /// Yesterday. A day that hasn't synced may have been a hard one.
    private var before: WeekLayout.Before {
        let yesterday = day.adding(days: -1)
        let row = log.daysInRow(before: day, config: config.training)
        guard let entry = log[yesterday] else {
            guard let from = log.from, from < day else { return WeekLayout.Before() }
            let planned = saved?.latest.contains { $0.day == yesterday && $0.kind == .lift }
            return WeekLayout.Before(
                hasHardRun: true, hasRun: true, hasHeavyLegs: true, hasLift: planned ?? true, row: row,
                trained: true)
        }
        return before(entry, row: row)
    }

    private func before(_ entry: TrainingDay, row: Int) -> WeekLayout.Before {
        WeekLayout.Before(
            hasHardRun: log.hasHardRun(on: entry.day), hasRun: entry.runs > 0,
            hasHeavyLegs: entry.hasHeavyLegs,
            hasLift: entry.lifts > 0,
            kinds: Set(entry.kinds.keys).union(entry.unnamed.map { log.look(of: $0, on: entry.day) }),
            row: row,
            trained: entry.isTraining)
    }

    private func layoutDay(_ date: LocalDate, _ ask: Ask) -> WeekLayout.Day {
        let isToday = date == day
        let free = config.plan.freeDay(date)
        var result = WeekLayout.Day(date: date)
        result.isFree = !daysOff.contains(date) && (free != nil || (isToday && ask.minutes ?? 0 > 0))
        result.isLongRunDay = config.plan.longRunDays.contains(date.weekday)
        result.allowsTwo = free?.allowsTwo == true
        result.hasCaution = isToday && ask.hasCaution
        for moved in log.days where (0...6).contains(date.days(since: moved.day)) {
            result.runsBefore += moved.runs
        }
        result.qualityBefore = log.qualityInWeek(on: date)
        if isToday {
            result.fixed = ask.fixed.map { workouts in
                // A ride that isn't part of the mix is the user's own on a day off.
                let kinds = workouts.map(\.kind).filter { $0 != .ride || mix.ride > 0 }
                return Cell(kinds.first ?? .rest, kinds.dropFirst().first)
            }
            if let entry = log[date], !done.kinds(on: date).isEmpty {
                result.done = before(entry, row: 0)
            }
        }
        let limits = isToday ? ask.limits ?? self.limits(on: date, log) : self.limits(on: date, log)
        if date == targets?.raceDay, result.fixed == nil, limits.allows(.race) { result.fixed = Cell(.race) }
        guard result.isFree else { return result }

        result.allowed = Set(
            [WorkoutKind.quality, .long, .easy, .lift, .ride, .walk].filter { kind in
                guard owed[kind] > 0, limits.allows(kind) else { return false }
                if !ask.ignoresDeadlines, let last = deadline(kind), date > last { return false }
                // Today it has to be a real one. Later days are close enough.
                return !isToday
                    || workout(kind, on: date, limits, minutes: minutes(on: date, ask), log) != nil
            })
        if isToday, let only = ask.only { result.allowed.formIntersection(only) }
        if isToday, result.done != nil {
            result.allowsTwo = false
            result.allowed.subtract(done.kinds(on: date))
        }

        for move in saved?.moves ?? [] {
            if move.to == date { result.wished.append(move.kind) }
            if move.from == date { result.unwished.append(move.kind) }
        }
        result.kept = ask.kept.filter { $0.day == date }.map(\.kind)
        return result
    }

    /// The last day that a quality or long run may still move to.
    private func deadline(_ kind: WorkoutKind) -> LocalDate? {
        guard kind == .quality || kind == .long, let saved else { return nil }
        let planned = saved.first.filter { $0.kind == kind }.map(\.day)
        guard let last = planned.max() else { return nil }
        let moved = saved.moves.filter { $0.kind == kind }.map(\.to).max() ?? last
        return max(last, moved).adding(days: config.plan.keyMoveDays)
    }

    func minutes(on date: LocalDate, _ ask: Ask) -> Int? {
        date == day ? ask.minutes ?? config.plan.freeDay(date)?.minutes : config.plan.freeDay(date)?.minutes
    }

    // MARK: Limits and lengths

    /// What a day after today allows, if everything goes as planned until then.
    func limits(on date: LocalDate, _ log: DayLog) -> Limits {
        var limits = bounds.later
        var cap = Limits()
        cap.maxRunKm = log.runCapKm(
            on: date,
            step: limits.runStep
                ?? (targets?.isBestEffort == true ? config.training.runStepRiskAccepted : nil),
            config: config.training)
        for week in bounds.weekCaps {
            cap.maxRunKm = min(cap.maxRunKm!, log.kmLeft(on: date, of: week.km, since: week.from))
        }
        limits.tighten(with: cap)
        if date == bounds.easyDay { limits.tighten(with: .easy) }
        if let after = log.afterRace(on: date, config: config.training) {
            limits.tighten(with: after.isRest ? .rest : .easy)
        }
        if let days = targets?.raceDay?.days(since: date), (1...7).contains(days) {
            limits.tighten(with: .raceWeek(days: days))
        }
        return limits
    }

    /// Gives every day its workouts. A run that has no distance left is dropped.
    func fill(_ cells: [Cell], lightLegsOn: LocalDate?, _ ask: Ask) -> LaidWeek {
        var log = log
        var days: [LaidWeek.Day] = []
        for (index, cell) in cells.enumerated() {
            let date = day.adding(days: index)
            log.through = max(log.through, date)
            let limits = date == day ? ask.limits ?? self.limits(on: date, log) : self.limits(on: date, log)
            let fixed = date == day ? ask.fixed : nil
            var workouts = fixed ?? []
            for kind in cell.kinds where kind != .rest && fixed == nil {
                guard var workout = workout(kind, on: date, limits, minutes: minutes(on: date, ask), log)
                else {
                    continue
                }
                if isCutShort(workout),
                    let easy = self.workout(.easy, on: date, limits, minutes: minutes(on: date, ask), log)
                {
                    workout = easy
                }
                if kind == .lift, lightLegsOn == date { workout.lift?.hasLightLegs = true }
                workouts.append(workout)
            }
            for workout in workouts { log.add(planned: workout, on: date, config: config.training) }
            days.append(LaidWeek.Day(date: date, cell: cell, workouts: workouts))
        }
        return LaidWeek(days: days, lightLegsOn: lightLegsOn, log: log)
    }

    /// A long run that a limit leaves shorter than an easy one. It is an easy run then.
    func isCutShort(_ workout: Workout) -> Bool {
        workout.kind == .long && workout.run?.km ?? 0 < rounded(lengths.easyKm)
    }

    /// On the way to a race the steps are finer.
    private func rounded(_ km: Double) -> Double {
        plan.unit.roundedDown(km: km, isGrowing: targets?.mix != nil)
    }

    /// One workout inside `limits`. `nil` if there is too little left of it.
    func workout(
        _ kind: WorkoutKind, on date: LocalDate, _ limits: Limits, minutes: Int?, isLight: Bool = false,
        _ log: DayLog
    ) -> Workout? {
        let plan = config.plan
        // Also for someone with 10 minutes: that isn't a workout.
        if let minutes, Double(minutes) < plan.runMinutes, kind != .race, kind != .rest { return nil }
        func within(_ planned: Int) -> Int { min(planned, minutes ?? planned, limits.maxMinutes ?? planned) }
        let share = isLight ? Self.lightShare : 1
        switch kind {
        case .rest: return .rest
        case .race:
            var race = Workout(.race, title: "Race")
            race.run = targets?.raceKm.map {
                RunDetails(
                    km: $0, blocks: steady($0, targets?.walkBreaks).blocks,
                    // Just finishing is an easy effort for the first half.
                    effort: targets?.walkBreaks == nil ? 8 : Int(config.training.longEffort),
                    noHills: limits.noHills)
            }
            return race
        case .lift:
            var lift = Workout(.lift, title: "Lift", minutes: within(config.lifting.minutes))
            let day = LiftDay(limits, isLight: isLight || log.isLiftNew(on: date, config: plan))
            lift.lift = day
            lift.isLight = day.mode == .light
            return lift
        case .ride:
            let planned = Double(log.rideMinutes(on: date, config: plan)) * limits.plannedShare * share
            var ride = Workout(.ride, title: "Easy ride", minutes: within(Int(planned)))
            ride.maxHeartRate = plan.easyMaxHeartRate
            ride.isLight = isLight
            return ride
        case .walk:
            var walk = Workout(.walk, title: "Walk", minutes: within(Int(Double(plan.walkMinutes) * share)))
            walk.isLight = isLight
            return walk
        case .quality, .long, .easy:
            return run(
                kind, on: date, limits,
                minutes: minutes.map { min($0, limits.maxMinutes ?? $0) } ?? limits.maxMinutes, share: share,
                log)
        }
    }

    static let lightShare = 0.6

    private func run(
        _ kind: WorkoutKind, on date: LocalDate, _ limits: Limits, minutes: Int?, share: Double, _ log: DayLog
    ) -> Workout? {
        let pace = lengths.pace
        var most = limits.maxRunKm ?? .infinity
        if let part = limits.maxShareOfWeek { most = min(most, part * lengths.shareOfKm) }
        let km = min((kind == .long ? lengths.longKm : lengths.easyKm) * limits.plannedShare * share, most)
        var workout = Workout(kind, title: kind == .long ? "Long run" : "Easy run")
        workout.maxHeartRate = plan.easyMaxHeartRate
        workout.isLight = share < 1

        if kind == .quality {
            guard !limits.isRunWalk, share == 1 else { return nil }
            return quality(limits, most: most, minutes: minutes)
        }
        if limits.isRunWalk {
            guard let run = runWalk(km: km, most: most, minutes: minutes, share: share, on: date) else {
                return nil
            }
            workout.title = kind == .long ? "Long run with walking breaks" : "Run and walk"
            workout.minutes = run.minutes
            workout.run = run.details
            workout.run?.noHills = limits.noHills
            return workout
        }
        let fitting = rounded(min(km, minutes.map { Double($0) / pace } ?? km))
        guard fitting >= RunLengths.shortestKm else { return nil }
        let breaks = kind == .long ? targets?.walkBreaks : nil
        if breaks != nil { workout.title = "Long run with walking breaks" }
        let steady = steady(fitting, breaks)
        workout.minutes = steady.minutes
        workout.run = RunDetails(
            km: fitting, blocks: steady.blocks,
            effort: kind == .long ? Int(config.training.longEffort) : Int(config.training.easyEffort),
            noHills: limits.noHills)
        return workout
    }

    private var plan: PlanConfig { config.plan }

    /// All of `km` at one effort, with a walking break after each stretch if there are any.
    private func steady(_ km: Double, _ breaks: PlanConfig.RunWalk?) -> (
        blocks: [RunDetails.Block], minutes: Int
    ) {
        var blocks: [RunDetails.Block] = []
        var (rest, minutes) = (km, 0.0)
        if let breaks {
            let round = Double(breaks.run) / lengths.pace + Double(breaks.walk) / RunLengths.walkPace
            let rounds = Int(km / round + 1e-9)
            if rounds > 0 {
                blocks.append(
                    .init(
                        repeats: rounds,
                        steps: [
                            .init(kind: .run, length: .seconds(breaks.run * 60)),
                            .init(kind: .walk, length: .seconds(breaks.walk * 60)),
                        ]))
            }
            rest = ((km - Double(rounds) * round) * 100).rounded() / 100
            minutes = Double(rounds * (breaks.run + breaks.walk))
        }
        if rest > 0 { blocks.append(.init(repeats: 1, steps: [.init(kind: .run, length: .km(rest))])) }
        return (blocks, Int((minutes + rest * lengths.pace - 1e-9).rounded(.up)))
    }

    /// Fewer repeats when the day has less room. With too few left it isn't a quality run.
    private func quality(_ limits: Limits, most: Double, minutes: Int?) -> Workout? {
        let session = lengths.session
        let easy = RunLengths.easyBeforeQuality
        // Hard parts go further in a minute.
        let round = (Double(session.hardSeconds) / 0.8 + Double(session.easySeconds)) / 60
        func km(_ repeats: Int) -> Double { (Double(2 * easy) + Double(repeats) * round) / lengths.pace }
        func length(_ repeats: Int) -> Int {
            2 * easy + (repeats * (session.hardSeconds + session.easySeconds) + 59) / 60
        }
        let fewest = min(session.repeats, RunLengths.fewestRepeats)
        guard
            let repeats = (fewest...session.repeats).reversed().first(where: {
                km($0) <= most && length($0) <= minutes ?? .max
                    && ($0 == fewest || km($0) <= lengths.qualityKm)
            })
        else { return nil }
        var workout = Workout(.quality, title: "Quality run", minutes: length(repeats))
        let calm = RunDetails.Block(repeats: 1, steps: [.init(kind: .easy, length: .seconds(easy * 60))])
        workout.run = RunDetails(
            km: (km(repeats) * 10).rounded(.down) / 10,
            blocks: [
                calm,
                .init(
                    repeats: repeats,
                    steps: [
                        .init(kind: .hard, length: .seconds(session.hardSeconds)),
                        .init(kind: .easy, length: .seconds(session.easySeconds)),
                    ]), calm,
            ], effort: session.effort, noHills: limits.noHills)
        return workout
    }

    /// Whole rounds of running and walking.
    private func runWalk(
        km: Double, most: Double, minutes: Int?, share: Double, on date: LocalDate
    ) -> (details: RunDetails, minutes: Int)? {
        var week = startWeek
        if week == nil, let healing = bounds.healing {
            let first = log.days.first { $0.day >= healing.since && $0.runs > 0 }?.day
            week =
                1
                + log.weeksDone(
                    since: first, on: day, runs: max(1, mix.runs), openedOn: [healing.openedOn])
        }
        let isStart = (week ?? .max) <= plan.runWalkWeeks.count
        guard let pattern = isStart ? plan.runWalkWeeks[(week ?? 1) - 1] : plan.runWalkWeeks.last else {
            return nil
        }
        let length = pattern.run + pattern.walk
        let roundKm = Double(pattern.run) / lengths.pace + Double(pattern.walk) / RunLengths.walkPace
        var rounds =
            isStart
            ? Int((plan.startRunMinutes * share / Double(length)).rounded()) : Int(km / roundKm + 1e-9)
        rounds = min(max(1, rounds), Int(min(most / roundKm, 1000) + 1e-9), (minutes ?? .max) / length)
        guard rounds > 0, isStart || Double(rounds) * roundKm >= RunLengths.shortestKm else { return nil }
        return (
            RunDetails(
                km: (Double(rounds) * roundKm * 10).rounded(.down) / 10,
                blocks: [
                    .init(
                        repeats: rounds,
                        steps: [
                            .init(kind: .run, length: .seconds(pattern.run * 60)),
                            .init(kind: .walk, length: .seconds(pattern.walk * 60)),
                        ])
                ], effort: Int(config.training.easyEffort)), rounds * length
        )
    }
}

/// What the week has had so far.
struct DoneWeek {
    /// Against the mix. A run too many counts as an easy one.
    private(set) var mix = Mix()
    private(set) var byDay: [LocalDate: [WorkoutKind]] = [:]

    init(_ log: DayLog, on day: LocalDate, mix wanted: Mix) {
        var counts = Mix()
        var extra = 0
        var unnamed: [(run: UnnamedRun, look: WorkoutKind)] = []
        for entry in log.days where day.weekStart <= entry.day && entry.day <= day {
            for kind in WorkoutKind.allCases {
                let count = entry.kinds[kind] ?? 0
                counts[kind] += count
                byDay[entry.day, default: []] += Array(repeating: kind, count: count)
                if kind == .race, count > 0 {
                    // A race is that week's long run.
                    if wanted.long > counts.long { counts.long += 1 } else { extra += count }
                }
            }
            for run in entry.unnamed {
                let look = log.look(of: run, on: entry.day)
                unnamed.append((run, look))
                byDay[entry.day, default: []].append(look)
            }
        }
        for kind in WorkoutKind.allCases { mix[kind] = min(counts[kind], wanted[kind]) }
        extra += max(0, counts.long - wanted.long) + max(0, counts.quality - wanted.quality)
        mix.easy = min(wanted.easy, mix.easy + extra)
        // Nobody said what they were, so each stands for the kind it looks like.
        func count(_ kind: WorkoutKind) -> Bool {
            guard mix[kind] < wanted[kind] else { return false }
            mix[kind] += 1
            return true
        }
        for (run, look) in unnamed where look != .easy {
            let isCounted = count(look)
            // A long one that was hard is both, so that the week doesn't owe another hard one.
            let isBoth = look == .long && run.isHard == true && count(.quality)
            if !isCounted, !isBoth { _ = count(.easy) }
        }
        for (run, look) in unnamed where look == .easy {
            // With the easy ones done, one that nobody rated may have been the hard one.
            if !count(.easy), run.isHard == nil { _ = count(.quality) }
        }
        for date in byDay.keys { byDay[date]?.sort { $0.order < $1.order } }
        byDay = byDay.filter { !$0.value.isEmpty }
    }

    func kinds(on day: LocalDate) -> [WorkoutKind] { byDay[day] ?? [] }

    /// Easy runs, rides and walks that a past day was for and that weren't done. They are gone.
    func missed(_ saved: SavedWeek?, before day: LocalDate) -> Mix {
        var missed = Mix()
        guard let saved else { return missed }
        let planned = saved.latest.filter { $0.day < day }.map(\.kind)
        let all = byDay.filter { $0.key < day }.values.flatMap(\.self)
        func gap(_ isIt: (WorkoutKind) -> Bool) -> Int {
            max(0, planned.count(where: isIt) - all.count(where: isIt))
        }
        // Another run in its place counts.
        missed.easy = min(gap { $0 == .easy }, gap(\.isRun))
        missed.ride = gap { $0 == .ride }
        missed.walk = gap { $0 == .walk }
        return missed
    }
}

extension WorkoutKind {
    var order: Int { Self.allCases.firstIndex(of: self)! }
}

extension Limits {
    /// Whether the plan may have this kind at all.
    func allows(_ kind: WorkoutKind) -> Bool {
        if let run = kind.runKind { return !forbidsRuns && !blockedRuns.contains(RunKinds(run)) }
        return switch kind {
        case .lift: lift != .none && !forbidsLifts
        case .ride: ride == .planned
        case .walk: allowsWalk
        default: true
        }
    }
}

extension DayLog {
    /// Adds a workout as if it had been done as planned, to look at the days after it.
    fileprivate mutating func add(planned workout: Workout, on day: LocalDate, config: TrainingConfig) {
        var entry = TrainingDay(day: day)
        entry.kinds = [workout.kind: 1]
        entry.isTraining = workout.kind.isTraining
        entry.hasHardRun = workout.kind.isHardRun
        if workout.kind.isRun {
            let km = workout.run?.km ?? 0
            entry.runs = 1
            entry.runKm = km
            if workout.kind == .race { entry.raceKm = km } else { entry.longestRunKm = km }
        }
        if workout.kind == .lift {
            entry.lifts = 1
            entry.hasHeavyLegs = workout.lift?.hasLightLegs != true
        }
        if workout.kind == .ride { entry.longestRideMinutes = Double(workout.minutes ?? 0) }
        add(entry)
    }
}
