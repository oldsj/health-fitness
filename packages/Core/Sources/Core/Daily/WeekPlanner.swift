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
    /// Where the second hard run gave way, so that the week doesn't grow too much.
    var gaveWayOn: LocalDate?
    /// A hard run that made room for a lift, if this is what moved it or left it out.
    var madeRoom: WorkoutChange?
    /// A hard run that has an easy one today in its place, because the lift of today needs its day.
    var leftOutForLift: WorkoutKind?

    /// What can hold the week in place.
    var plan: [PastPlan.Workout] { days.flatMap { day in day.workouts.map { .init(day.date, $0) } } }

    func kinds(on date: LocalDate) -> [WorkoutKind] {
        days.first { $0.date == date }?.workouts.map(\.kind) ?? []
    }
}

/// The week as the settings alone have it, with nothing sore, missed or done before it. With Keep my days
/// every week starts from it. If each one started from the last, what an illness moved would stay moved.
struct UsualWeeks {
    private(set) var onNormal: [PlannedWorkout] = []
    private(set) var onLevel: [PlannedWorkout] = []

    /// Empty when the days can move: nothing starts from them then.
    init(of day: LocalDate, _ level: TrainingLevel, _ config: Config) {
        guard !config.plan.daysCanMove else { return }
        onNormal = Self.week(of: day, .normal, normal: nil, config)
        onLevel = level == .normal ? onNormal : Self.week(of: day, level, normal: onNormal, config)
    }

    private static func week(
        of day: LocalDate, _ level: TrainingLevel, normal: [PlannedWorkout]?, _ config: Config
    ) -> [PlannedWorkout] {
        let mix = WeekPlanner.mix(config.plan)
        let weekDays = (0..<7).map { day.weekStart.adding(days: $0) }
        let longRunDays = config.plan.longRunDays(among: weekDays)
        var layout = WeekLayout(
            days: weekDays.map { date in
                let free = config.plan.freeDay(date)
                return WeekLayout.Day(
                    date: date, allowed: free == nil ? [] : Set(WorkoutKind.allCases.filter { mix[$0] > 0 }),
                    isFree: free != nil, allowsTwo: free?.allowsTwo == true && level != .relaxed,
                    isLongRunDay: longRunDays.contains(date), unusual: config.plan.unusual(on: date))
            }, maxTrainDays: config.plan.maxTrainDays, maxDaysInRow: config.training.maxDaysInRow,
            liftRestDays: config.plan.liftRestDays)
        layout.owed = mix
        layout.hasNeededLifts = config.plan.hasNeededLifts
        if let normal {
            // On the days that they have on Normal, or one that is over by now would come back later in the week.
            let lifts = Set(normal.filter { $0.kind == .lift }.map(\.day))
            for index in layout.days.indices where !lifts.contains(layout.days[index].date) {
                layout.days[index].allowed.remove(.lift)
            }
            layout.hold(to: level, lifts: lifts.count, config)
        }
        return zip(weekDays, layout.solveRepeated().cells).flatMap { day, cell in
            cell.kinds.filter { $0 != .rest }.map { PlannedWorkout(day, $0) }
        }
    }
}

/// Lays out the week around one day: what is still owed, on which days, and how long each one is.
///
/// A class, though nothing in it changes: it holds all the settings and the log, and copies of those would
/// take up most of a background thread's stack.
final class WeekPlanner: Sendable {
    /// What the week has to hold to, on top of the week's own rules.
    struct Bounds {
        /// For the days after today.
        var later = Limits()
        /// Caps on 7 days, and the day each began.
        var weekCaps: [(km: Double, from: LocalDate?)] = []
        /// How many easy days come before a hard one, counted from a day on: after being ill.
        var easyDays: (count: Int, from: LocalDate)?
        /// How far the first run goes then.
        var firstRunKm: Double?
        /// The usual week when a sore joint was logged.
        var jointWeekKm: Double?
        /// A healing bone starts the run-walk table at its first week.
        var healing: (since: LocalDate, openedOn: LocalDate)?
        /// How many runs someone qualified allows in the 7 days up to the race, with the race. `nil` unless it is near.
        var runsWithRace: Int?
        /// Hard parts go by feel before this day, because of a sore spot.
        var feelBefore: LocalDate?
    }

    /// What is asked of one layout.
    struct Ask {
        /// Today's own. `nil` treats today like any other day.
        var limits: Limits?
        var minutes: Int?
        var hasCaution = false
        /// Today has one workout at most, also on a day with room for two.
        var hasOne = false
        /// What today holds, whatever the week's own rules say. For what the user chose, a race and
        /// a day that is done.
        var fixed: [Workout]?
        /// What is left of a day with two.
        var only: [WorkoutKind]?
        /// A move by hand may go further than a missed run moves by itself.
        var ignoresDeadlines = false
        /// Leaves yesterday's hard run or lift to the daily rules, which say so.
        var ignoresYesterday = false
        /// As if yesterday had been a day of rest, and the days before it too.
        var isAfterRest = false
        /// The week that the user arranged.
        var kept: [PlannedWorkout] = []
        /// What the user puts on a day goes past what holds the week in place, and may use a usual rest day.
        var isByHand = false
    }

    /// With the rest days of this week that are open.
    let config: Config
    /// The first day to lay out.
    let day: LocalDate
    /// Through now.
    let log: DayLog
    let bounds: Bounds
    let startWeek: Int?
    let saved: SavedWeek?
    let targets: WeekTargets?
    /// What the level does today.
    let level: LevelToday
    /// The same week on Normal. `nil` when it is that.
    let normal: WeekPlanner?
    let daysOff: Set<LocalDate>
    /// The usual rest days of the next 7 that come after a missed day, and the ones that are open.
    let restToMove: [RestToMove]
    let openRest: Set<LocalDate>
    /// The last day that this week's plan has each kind on. `nil` as long as the week is made anew.
    let lastOn: [WorkoutKind: LocalDate]?
    var isNew: Bool { lastOn == nil }
    let hold: WeekHold?
    /// How many days from today on have no lift yet, because of the last one before today.
    let liftRest: Int
    /// What the plan from before today has for the rest of the week.
    var planBefore: [PastPlan.Workout] { past?.week ?? [] }
    private let past: PastPlan?
    /// That was a lift for today, and it is too early for one.
    let isLiftTooEarly: Bool
    /// Today was for nothing else.
    private let isForLiftOnly: Bool
    /// What was missed this week before it had a plan.
    let missedBefore: Mix
    /// The mix as it holds this week.
    let mix: Mix
    let lengths: RunLengths
    let done: DoneWeek
    let owed: Mix
    private let usual: UsualWeeks
    var usualWeek: [PlannedWorkout] { level.week == .normal ? usual.onNormal : usual.onLevel }

    /// The week at a level, with the same one on Normal to compare with. One after the other, because an init inside
    /// the other one would take twice the stack.
    static func at(_ level: LevelToday, _ make: (LevelToday, WeekPlanner?) -> WeekPlanner) -> WeekPlanner {
        make(level, level.week == .normal ? nil : make(LevelToday(), nil))
    }

    /// - Parameters:
    ///   - choice: What the user chose for today. After "Not today" its workout moves by the rules of a missed
    ///     day.
    ///   - planBefore: What today and the days ahead had before today's workout was done, if anything held them,
    ///     or before "Not today".
    ///   - ask: What today allows. A week whose rest day opens has no more than it would have without.
    ///   - normal: The same without a level, from `at`.
    ///   - usual: `nil` works it out.
    convenience init(
        day: LocalDate, log: DayLog, bounds: Bounds, startWeek: Int?, saved: SavedWeek?,
        past: PastPlan? = nil, targets: WeekTargets?, daysOff: Set<LocalDate>, choice: Choice? = nil,
        planBefore: [PastPlan.Workout]? = nil, ask: Ask = Ask(), level: LevelToday = LevelToday(),
        normal: WeekPlanner? = nil, usual: UsualWeeks? = nil, config: Config
    ) {
        let own = config.plan
        let usual = usual ?? UsualWeeks(of: day, level.week, config)
        let rest = log.restToMove(past, saved, on: day, own)
        let kept = daysOff.union(past?.keptRest ?? [])
        // On Relaxed a usual rest day stays one, also after a missed day.
        let open =
            own.daysCanMove && level.week != .relaxed ? rest.filter { !kept.contains($0.day) } : []
        let moved = (saved?.moves ?? []).filter { own.isRestDay($0.to) }
        var opened = config
        opened.plan = own.opening(
            open.filter { $0.day.weekStart == day.weekStart }.map { ($0.day, $0.missed.last) }
                + moved.map { ($0.to, $0.from) })

        let hasMissed =
            choice == .notToday
            || past.map { !log.missed($0, from: day.weekStart, asOf: day, own).isEmpty } ?? false
        // On Aggressive the score opens rest days, so one that was used says nothing about a missed day.
        let hasUsedRest =
            level.week != .aggressive
            && (0...day.days(since: day.weekStart)).contains {
                let date = day.weekStart.adding(days: $0)
                return own.isRestDay(date) && log[date]?.isTraining == true
            }
        // On the day that the week is made it is made anew each time, until something is done or chosen: "Fine"
        // has to bring back what "Tired" took away.
        let isNew =
            past?.madeOn == day && log[day]?.isTraining != true && choice == nil
            && saved?.moves.isEmpty != false
        let lastOn = isNew ? nil : (past?.week ?? []).reduce(into: [:]) { $0[$1.kind] = $1.day }
        // Before the week's first plan only last week's says what a day was for.
        var missedBefore = Mix()
        if let past, past.madeOn == nil || past.madeOn == day {
            for date in log.missed(past, from: day.weekStart, asOf: day, own) {
                for workout in past.training(on: date) { missedBefore[workout.kind] += 1 }
            }
        }
        func planner(_ config: Config, _ hold: WeekHold? = nil) -> WeekPlanner {
            WeekPlanner(
                day: day, log: log, bounds: bounds, startWeek: startWeek, saved: saved, targets: targets,
                level: level, normal: normal, daysOff: daysOff, restToMove: rest,
                openRest: Set(open.map(\.day)), lastOn: lastOn, past: past, hold: hold,
                missedBefore: missedBefore,
                usual: usual, config: config)
        }
        var hold: WeekHold?
        if let planBefore {
            hold = WeekHold(
                planBefore, from: day, keepsDays: !own.daysCanMove,
                isTodayMissed: choice == .notToday && log[day]?.isTraining != true)
            hold?.remove(
                doneToday: DoneWeek(log, on: day, mix: Mix()).kinds(on: day),
                hasTrained: log[day]?.isTraining == true, isRaceSoon: targets?.isRaceSoon(on: day) == true)
        } else if let past, past.madeOn != nil, !isNew,
            hasMissed || hasUsedRest || !moved.isEmpty || !own.daysCanMove
        {
            hold = planner(opened).hold(past.week)
        } else if opened != config {
            // A day of last week was missed. This week has nothing more or longer than with the rest day.
            let closed = planner(config).lay(ask).plan
            hold = WeekHold(closed, from: day, keepsDays: false)
            // The rest day may have a lift from a day that is over by now. That one still counts.
            if let past, !isNew, targets?.isRaceSoon(on: day) != true,
                past.week.hasMoreLifts(than: closed, from: day)
            {
                hold = planner(opened).hold(past.week)
            }
        }
        if level.opensToday, opened.plan.freeDay(day) == nil {
            // Nobody said how much time there is on a day like this, so it is that of the shortest one.
            opened.plan.freeDays.append(
                .init(weekday: day.weekday, minutes: own.freeDays.compactMap(\.minutes).min()))
        }
        self.init(
            day: day, log: log, bounds: bounds, startWeek: startWeek, saved: saved, targets: targets,
            level: level, normal: normal, daysOff: daysOff, restToMove: rest,
            openRest: Set(open.map(\.day)), lastOn: lastOn, past: past, hold: hold,
            missedBefore: missedBefore,
            usual: usual, config: opened)
    }

    private init(
        day: LocalDate, log: DayLog, bounds: Bounds, startWeek: Int?, saved: SavedWeek?,
        targets: WeekTargets?, level: LevelToday, normal: WeekPlanner?, daysOff: Set<LocalDate>,
        restToMove: [RestToMove], openRest: Set<LocalDate>,
        lastOn: [WorkoutKind: LocalDate]?, past: PastPlan?, hold: WeekHold?, missedBefore: Mix,
        owesMissed: Bool = true,
        usual: UsualWeeks, config: Config
    ) {
        self.config = config
        self.usual = usual
        self.restToMove = restToMove
        self.openRest = openRest
        self.lastOn = lastOn
        liftRest = Self.liftRest(on: day, log, saved, past, config.plan)
        self.past = past
        let forToday = (past?.week ?? []).filter { $0.day == day }.map(\.kind)
        isLiftTooEarly = liftRest > 0 && forToday.contains(.lift)
        isForLiftOnly = forToday == [.lift]
        // A lift that would come too early goes to a later day, like one that was missed.
        let hasLifted = log[day]?.lifts ?? 0 > 0
        self.hold = hold?.holdingLifts(
            from: day.adding(days: hasLifted ? config.plan.liftRestDays + 1 : liftRest))
        self.missedBefore = missedBefore
        self.day = day
        self.log = log
        self.bounds = bounds
        self.startWeek = startWeek
        self.saved = saved
        self.targets = targets
        self.level = level
        self.normal = normal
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
        // A rest day that stayed one costs nothing, and one that is still to come can have what was missed.
        let moves = restToMove.filter { openRest.contains($0.day) && $0.day.weekStart == day.weekStart }
        let missed = done.missed(saved, before: day) { [plan = config.plan] in
            !plan.restDays.contains($0.weekday) && !moves.flatMap(\.missed).contains($0)
        }
        for kind in WorkoutKind.allCases {
            owed[kind] = max(0, owed[kind] - missed[kind] - (owesMissed ? 0 : missedBefore[kind]))
        }
        self.owed = hold?.cut(owed) ?? owed
    }

    /// The plan that holds this week in place, without what was done since.
    private func hold(_ plan: [PastPlan.Workout]) -> WeekHold {
        var hold = WeekHold(
            plan.filter { $0.day >= day.weekStart && $0.kind != .race }.with(saved?.moves ?? []), from: day,
            keepsDays: !config.plan.daysCanMove)
        for (date, kinds) in done.byDay.sorted(by: { $0.key < $1.key }) {
            for kind in kinds { hold.remove(kind, doneOn: date) }
        }
        return hold
    }

    private static func liftRest(
        on day: LocalDate, _ log: DayLog, _ saved: SavedWeek?, _ past: PastPlan?, _ plan: PlanConfig
    ) -> Int {
        let most = plan.liftRestDays
        return (1...most).map { ago in
            let date = day.adding(days: -ago)
            let left = most + 1 - ago
            if let seen = log[date] { return seen.lifts > 0 ? left : 0 }
            guard log.isOpen(date) else { return 0 }
            if saved?.latest.contains(where: { $0.day == date && $0.kind == .lift }) == true
                || past?.workouts.contains(where: { $0.day == date && $0.kind == .lift }) == true
            {
                return left
            }
            // Nobody knows what that day was for. Then only the one after it has none.
            return ago == 1 && (date < day.weekStart ? past == nil : saved == nil) ? 1 : 0
        }.max() ?? 0
    }

    /// The same week, held to a plan.
    func holding(_ plan: [PastPlan.Workout]) -> WeekPlanner {
        WeekPlanner(
            day: day, log: log, bounds: bounds, startWeek: startWeek, saved: saved, targets: targets,
            level: level, normal: normal, daysOff: daysOff, restToMove: restToMove, openRest: openRest,
            lastOn: plan.reduce(into: [:]) { $0[$1.kind] = $1.day }, past: past,
            hold: hold(plan),
            missedBefore: missedBefore, usual: usual, config: config)
    }

    /// This week if nothing that was missed in it, or that today can't have, is made up for. `nil` if there is
    /// nothing like that.
    private func withoutMissed(_ today: WeekLayout.Day) -> WeekPlanner? {
        let hold = hold?.withoutMissed { today.fixed?.kinds.contains($0) ?? today.allowed.contains($0) }
        guard config.plan.daysCanMove, hold != nil || self.hold == nil && missedBefore != Mix() else {
            return nil
        }
        return WeekPlanner(
            day: day, log: log, bounds: bounds, startWeek: startWeek, saved: saved, targets: targets,
            level: level, normal: normal, daysOff: daysOff, restToMove: restToMove, openRest: openRest,
            lastOn: lastOn, past: past, hold: hold, missedBefore: missedBefore,
            owesMissed: false, usual: usual,
            config: config)
    }

    /// The same with what the user has today by hand.
    private func hold(_ ask: Ask) -> WeekHold? {
        guard var hold, hold.keepsDays, done.kinds(on: day).isEmpty, let fixed = ask.fixed else {
            return hold
        }
        for one in fixed { hold.remove(one.kind, doneOn: day) }
        return hold
    }

    /// The user's own, with rides in place of runs if they asked for that.
    static func mix(_ plan: PlanConfig) -> Mix {
        var mix = plan.mix.inRange
        if plan.hasNeededLifts { mix.lift = min(mix.lift, 2) }
        if plan.ridesForRuns {
            mix.ride = min(6, mix.ride + mix.runs)
            (mix.long, mix.quality, mix.easy) = (0, 0, 0)
        }
        return mix
    }

    // MARK: The week

    var weekDays: [LocalDate] { (0..<7).map { day.weekStart.adding(days: $0) } }

    func lay(_ ask: Ask = Ask()) -> LaidWeek {
        let layout = layout(ask)
        let best = layout.solve()
        var laid = fill(best.cells, lightLegsOn: best.lightLegsOn, ask)
        laid.madeRoom = layout.madeRoom
        laid.leftOutForLift = layout.leftOutForLift
        return laid
    }

    /// - Parameter protectsHardRuns: Something that was missed never costs a hard run.
    func layout(_ ask: Ask, protectsHardRuns: Bool = true) -> WeekLayout {
        let left = weekDays.filter { $0 >= day }
        let longRunDays = config.plan.longRunDays(among: left.filter { !daysOff.contains($0) })
        var owed = owed(ask)
        if let normal {
            var other = ask
            // With Keep my days it starts from the usual week, and Normal has its own.
            if !ask.kept.isEmpty, ask.kept == usualWeek { other.kept = normal.usualWeek }
            owed.lift = normal.layout(other).solve().cells.count(where: \.hasLift)
        }
        // With the race in it, for the easy days after it.
        var log = log
        let days = left.map { date in
            let made = layoutDay(date, ask, owed, longRunDays: longRunDays, planned: log)
            if made.fixed?.has(.race) == true,
                let race = workout(.race, on: date, Limits(), minutes: nil, log)
            {
                log.add(planned: race, on: date, config: config.training)
            }
            return made
        }
        var layout = WeekLayout(
            days: days,
            maxTrainDays: config.plan.maxTrainDays, maxDaysInRow: config.training.maxDaysInRow,
            liftRestDays: config.plan.liftRestDays)
        layout.owed = owed
        layout.done = done.mix
        layout.hasNeededLifts = config.plan.hasNeededLifts
        if normal != nil { layout.hold(to: level.week, lifts: owed.lift, config) }
        layout.before = before
        if ask.ignoresYesterday {
            layout.before.hasHardRun = false
            layout.before.hasHeavyLegs = false
        }
        if ask.isAfterRest { layout.before = WeekLayout.Before() }
        layout.easyDays = easyDays(before: day, log)
        layout.easyFrom = bounds.easyDays?.from
        layout.trainedDays = weekDays.filter { $0 < day }.count { log[$0]?.usesTrainingDay == true }
        layout.intent = targets?.intent.map { $0 == .target ? .target : .finish } ?? .none
        layout.raceDay = targets?.raceDay
        layout.restDayBetweenRuns = bounds.later.restDayBetweenRuns
        layout.runsPerWeek = bounds.later.runsPerWeek
        layout.qualityPerWeek = bounds.later.qualityPerWeek
        if let room = raceRoom, !isRaceOut(ask) {
            layout.runsToRace = max(0, room.most - 1 - room.runs - room.unknown)
        }
        if protectsHardRuns, !ask.isByHand, let without = withoutMissed(layout.days[0]) {
            let open = layout
            layout.protect(
                without.layout(ask, protectsHardRuns: false), hold?.planned ?? [:],
                canMoveRuns: targets?.isRaceSoon(on: day) != true && saved?.moves.isEmpty != false,
                isLiftOverdue: log.hadNoLift(inTheTwoWeeksBefore: day))
            layout = withRunForLift(layout, ask)
            // A level alone never costs a lift.
            if normal != nil, layout.liftsLeftOut > open.liftsLeftOut { layout = withRunForLift(open, ask) }
        } else if !ask.isByHand {
            layout = withRunForLift(layout, ask)
        }
        return ask.isByHand ? layout : withSwappedLift(layout)
    }

    /// Today's lift is too early and goes to a later day, and a hard run has to go for that. Then today has an easy
    /// run in place of the hard one, if it would have nothing otherwise.
    private func withRunForLift(_ layout: WeekLayout, _ ask: Ask) -> WeekLayout {
        guard isLiftTooEarly, isForLiftOnly, let today = layout.days.first, today.fixed == nil,
            today.done == nil,
            today.isFree
        else { return layout }
        // It wasn't missed, so it comes before a hard run here if it does in a week without a plan.
        var open = layout
        if layout.liftsLeftOut > 0 { open.openHardDaysToLifts() }
        let week = open.solve()
        guard week.cells[0] == Cell(.rest),
            workout(.easy, on: day, ask.limits ?? limits(on: day, log), minutes: minutes(on: day, ask), log)
                != nil
        else { return layout }
        for kind in [WorkoutKind.quality, .long]
        where open.owed[kind] > week.cells.count(where: { $0.has(kind) }) {
            var other = open
            other.owed[kind] -= 1
            other.owed.easy += 1
            other.days[0].allowed.insert(.easy)
            let cells = other.solve().cells
            if cells[0].has(.easy), other.liftsLeftOut <= layout.liftsLeftOut {
                if planBefore.contains(where: { $0.day > day && $0.kind == kind }) {
                    other.leftOutForLift = kind
                }
                return other
            }
        }
        return layout
    }

    /// A missed lift can be too close to the next one on any day that it may have. If nothing else makes room, a day
    /// with a lift and the day of an easy run, a ride or a walk trade places.
    private func withSwappedLift(_ layout: WeekLayout) -> WeekLayout {
        guard hold?.hasMissedLift == true, layout.days.contains(where: { !$0.canSwapLift.isEmpty }),
            layout.liftsLeftOut > 0
        else { return layout }
        var other = layout
        for index in other.days.indices { other.days[index].allowed.formUnion(other.days[index].canSwapLift) }
        let (was, now) = (layout.solve().cells, other.solve().cells)
        func count(_ cells: [Cell], _ isIt: (WorkoutKind) -> Bool) -> Int {
            cells.flatMap(\.kinds).count(where: isIt)
        }
        // Nothing else goes for it.
        return other.liftsLeftOut < layout.liftsLeftOut && count(now, \.isHardRun) >= count(was, \.isHardRun)
            ? other : layout
    }

    /// Until when a long run is less than a week after the last one. It can't go further than that one then, and
    /// before a race it has to grow.
    private var longRunIsSoonBefore: LocalDate? {
        guard targets != nil, hold == nil else { return nil }
        let before = (1...7).map { day.weekStart.adding(days: -$0) }
        return before.first { log[$0]?.kinds[.long] != nil }?.adding(days: 7)
    }

    /// What the days from today on owe. With Keep my days nothing goes to another weekday: what an earlier day
    /// was for is gone, and so is what today rules out, but a hard run is an easy one then.
    func owed(_ ask: Ask) -> Mix {
        guard !config.plan.daysCanMove else { return owed }
        let usual = ask.kept.filter { $0.day >= day }.map { PastPlan.Workout($0.day, $0.kind) }
        guard let hold = hold(ask) ?? (usual.isEmpty ? nil : WeekHold(usual, from: day, keepsDays: true))
        else { return owed }
        var owed = hold.cut(owed)
        if let fixed = ask.fixed {
            // What the user has today by hand takes nothing from the days after it.
            for one in fixed {
                let later = hold.planned.filter { $0.key > day }.values.joined().count { $0 == one.kind }
                if later > 0 { owed[one.kind] = max(owed[one.kind], later + 1) }
            }
        } else if let limits = ask.limits {
            for kind in hold.planned[day] ?? [] where owed[kind] > 0 {
                guard !limits.allows(kind) || kind == .lift && liftRest > 0 else { continue }
                owed[kind] -= 1
                if kind.isHardRun { owed.easy += 1 }
            }
        }
        return owed
    }

    /// Yesterday. A day that hasn't synced may have been a hard one, whatever was seen of it. Once something
    /// was seen, a lift that may be missing doesn't count: that would only put a run in place of today's lift.
    private var before: WeekLayout.Before {
        let yesterday = day.adding(days: -1)
        let row = log.daysInRow(before: day, config: config.training)
        let seen = log[yesterday].map { before($0, row: row) }
        guard log.isOpen(yesterday) else {
            var before = seen ?? WeekLayout.Before()
            before.liftRest = liftRest
            return before
        }
        return WeekLayout.Before(
            hasHardRun: true, hasRun: true, hasHeavyLegs: true,
            liftRest: liftRest, kinds: seen?.kinds ?? [], row: row, trained: true)
    }

    private func before(_ entry: TrainingDay, row: Int) -> WeekLayout.Before {
        WeekLayout.Before(
            hasHardRun: log.hasHardRun(on: entry.day), hasRun: entry.runs > 0,
            hasHeavyLegs: entry.hasHeavyLegs,
            liftRest: entry.lifts > 0 ? config.plan.liftRestDays : 0,
            kinds: Set(entry.kinds.keys).union(
                entry.unnamed.filter { $0.isShort != true }.map { log.look(of: $0, on: entry.day) }),
            row: row,
            trained: entry.usesTrainingDay, isOnlyOther: entry.isOnlyOther == true)
    }

    /// The 7 days up to a race that is still to come, under what someone qualified said of their runs.
    struct RaceRoom {
        let raceDay: LocalDate
        /// The race is one of them.
        let most: Int
        let runs: Int
        /// Days that haven't synced, and may have had one.
        let unknown: Int

        /// Whether the race is one run too many after this many more. Only runs that are known take it away.
        func isOut(after more: Int = 0) -> Bool { runs + more >= most }
    }

    /// `nil` without such a limit, or when something else rules the race out. Also for a race on `day` when that is
    /// tomorrow, in the next week.
    var raceRoom: RaceRoom? {
        guard let most = bounds.runsWithRace, let raceDay = targets?.raceDay, raceDay >= day,
            limits(on: raceDay, log).allows(.race)
        else { return nil }
        let unknown = log.openDays(before: raceDay, asOf: day).count { log[$0]?.runs ?? 0 == 0 }
        return RaceRoom(
            raceDay: raceDay, most: most, runs: log.runsInWeek(on: raceDay, asOf: day) - unknown,
            unknown: unknown)
    }

    /// Whether the race has no room left, with what the user chose for today.
    private func isRaceOut(_ ask: Ask) -> Bool {
        guard let room = raceRoom else { return false }
        let isNear = (1...6).contains(room.raceDay.days(since: day))
        return room.isOut(after: isNear ? ask.fixed?.count(where: \.kind.isRun) ?? 0 : 0)
    }

    /// - Parameter planned: The log with the race, once it is before `date`.
    private func layoutDay(
        _ date: LocalDate, _ ask: Ask, _ owed: Mix, longRunDays: Set<LocalDate>, planned ahead: DayLog
    ) -> WeekLayout.Day {
        let isToday = date == day
        let isRaceSoon = targets?.isRaceSoon(on: day) == true
        // A short run isn't it, and today can still have all that it was for.
        var hasTrained = false
        let free = config.plan.freeDay(date)
        let held = ask.isByHand ? nil : hold(ask)
        var result = WeekLayout.Day(date: date)
        result.isFree =
            !daysOff.contains(date)
            && (free != nil || (isToday && ask.minutes ?? 0 > 0)
                || (ask.isByHand && config.plan.isRestDay(date)))
        result.isLongRunDay = longRunDays.contains(date)
        result.isSoonAfterLongRun = longRunIsSoonBefore.map { date < $0 } ?? false
        result.unusual = config.plan.unusual(on: date)
        result.allowsTwo =
            free?.allowsTwo == true && level.week != .relaxed && held?.hasTwo(on: date) != false
        result.hasCaution = isToday && ask.hasCaution
        result.runsBefore = log.runsInWeek(on: date, asOf: day)
        result.qualityBefore = log.qualityInWeek(on: date, asOf: day)
        if isToday {
            result.fixed = ask.fixed.map { workouts in
                // A ride that isn't part of the mix is the user's own on a day off.
                let kinds = workouts.map(\.kind).filter { $0 != .ride || mix.ride > 0 }
                return Cell(kinds.first ?? .rest, kinds.dropFirst().first)
            }
            // Another sport is none of the week's kinds, but the days after it count it all the same, and a short
            // run too.
            if let entry = log[date] {
                hasTrained = entry.isTraining || !done.kinds(on: date).isEmpty
                if hasTrained || entry.runs > 0 { result.done = before(entry, row: 0) }
            }
        }
        let limits = isToday ? ask.limits ?? self.limits(on: date, log) : self.limits(on: date, ahead)
        if date == targets?.raceDay, result.fixed == nil, limits.allows(.race), !isRaceOut(ask) {
            result.fixed = Cell(.race)
        }
        guard result.isFree else { return result }

        var planned = held.flatMap { $0.kinds(on: date) }
        // Today rules out what it was for, so it can have something else, as in a week without a missed day.
        let hasNoLiftYet = isToday && !ask.isByHand && !ask.isAfterRest && liftRest > 0
        if isToday, held?.keepsDays == false,
            planned?.contains(where: { limits.allows($0) && !($0 == .lift && hasNoLiftYet) }) == false
        {
            planned = nil
        }
        let isForHardRun = planned?.contains(where: \.isHardRun) == true && planned?.contains(.lift) == false
        if held?.owesLift == true, !isRaceSoon { planned?.insert(.lift) }
        result.allowed = Set(
            [WorkoutKind.quality, .long, .easy, .lift, .ride, .walk].filter { kind in
                guard owed[kind] > 0, limits.allows(kind), planned?.contains(kind) != false else {
                    return false
                }
                if !ask.ignoresDeadlines, let last = deadline(kind), date > last { return false }
                // Today it has to be a real one, and so has one that moves to a day without a workout. Later
                // days are close enough.
                let moves = held != nil && planned == nil
                guard isToday || moves else { return true }
                let workout = workout(kind, on: date, limits, minutes: minutes(on: date, ask), log)
                return workout.map { !moves || !isCutShort($0) } ?? false
            })
        if hasNoLiftYet { result.allowed.remove(.lift) }
        if let held, held.hasMissedLift, planned?.contains(.lift) == true,
            held.planned[date]?.contains(where: \.isHardRun) != true
        {
            result.canSwapLift = Set(
                [WorkoutKind.easy, .ride, .walk].filter { kind in
                    owed[kind] > 0 && limits.allows(kind) && !result.allowed.contains(kind)
                        && workout(kind, on: date, limits, minutes: minutes(on: date, ask), log) != nil
                })
        }
        if isToday, ask.hasOne { result.allowsTwo = false }
        if isToday, let only = ask.only { result.allowed.formIntersection(only) }
        if hasTrained {
            result.allowsTwo = false
            result.allowed.subtract(done.kinds(on: date))
        }
        // A lift that was missed never costs a hard run, so that one has to be on another day first.
        if isForHardRun { result.canTakeLift = result.allowed.remove(.lift) != nil }

        for move in saved?.moves ?? [] {
            if move.to == date { result.wished.append(move.kind) }
            if move.from == date { result.unwished.append(move.kind) }
        }
        result.kept = ask.kept.filter { $0.day == date }.map(\.kind)
        // A hard run stays on its day too, if nothing has to go for that.
        if ask.kept.isEmpty, !isRaceSoon, let held, !held.keepsDays {
            result.kept = held.planned[date]?.filter(\.isHardRun) ?? []
        }
        return result
    }

    /// The last day that a quality or long run may still move to.
    private func deadline(_ kind: WorkoutKind) -> LocalDate? {
        guard kind == .quality || kind == .long, let saved, let lastOn else { return nil }
        let planned = saved.first.filter { $0.kind == kind }.map(\.day)
        guard let last = planned.max() else { return nil }
        let moved = saved.moves.filter { $0.kind == kind }.map(\.to).max() ?? last
        let latest = max(last, moved).adding(days: config.plan.keyMoveDays)
        // The rest day that is open after it was missed is its day too.
        let open = restToMove.first { openRest.contains($0.day) && $0.missed.contains(last) }?.day
        // The first pick may have put it on a later day already, with last night's sleep for example.
        return [latest, open, lastOn[kind]].compactMap(\.self).max()
    }

    func minutes(on date: LocalDate, _ ask: Ask) -> Int? {
        date == day ? ask.minutes ?? config.plan.freeDay(date)?.minutes : config.plan.freeDay(date)?.minutes
    }

    // MARK: Limits and lengths

    /// The easy days that are left before a day.
    private func easyDays(before date: LocalDate, _ log: DayLog) -> Int {
        bounds.easyDays.map { max(0, $0.count - log.easyDays(from: $0.from, before: date)) } ?? 0
    }

    /// What a day after today allows, if everything goes as planned until then.
    ///
    /// - Parameter isLaid: The log has the days before it as they are laid out. Before that nobody knows how many of
    ///   them are easy, and the layout itself counts them.
    func limits(on date: LocalDate, _ log: DayLog, isLaid: Bool = false) -> Limits {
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
        if isLaid, easyDays(before: date, log) > 0 { limits.tighten(with: .easy) }
        if isLaid, let km = bounds.firstRunKm, !log.hasRun(from: day, through: date.adding(days: -1)) {
            limits.maxRunKm = Limits.lowest(limits.maxRunKm, km)
        }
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
        let planned = cells.enumerated().flatMap { index, cell in
            cell.kinds.map { PlannedWorkout(day.adding(days: index), $0) }
        }
        let hold = ask.isByHand ? nil : hold(ask)
        var slots = (hold?.slots(for: planned) ?? planned.map { _ in nil })[...]
        for (index, cell) in cells.enumerated() {
            let date = day.adding(days: index)
            let cellSlots = slots.prefix(cell.kinds.count)
            slots = slots.dropFirst(cell.kinds.count)
            log.plan(from: day, through: date)
            let limits =
                date == day
                ? ask.limits ?? self.limits(on: date, log, isLaid: true)
                : self.limits(on: date, log, isLaid: true)
            let fixed = date == day ? ask.fixed : nil
            var workouts = fixed ?? []
            for (kind, slot) in zip(cell.kinds, cellSlots) where kind != .rest && fixed == nil {
                // It stands in for a lift that would have been a light one.
                let isLight =
                    kind == .easy && date == day && isLiftTooEarly && isForLiftOnly && ask.hasCaution
                guard
                    var workout = workout(
                        kind, on: date, limits, minutes: minutes(on: date, ask), isLight: isLight, log)
                else {
                    continue
                }
                if hold != nil, slot == nil, kind != .race { continue }
                if let slot {
                    let minutes = minutes(on: date, ask)
                    guard let less = less(of: workout, than: slot, on: date, limits, minutes: minutes, log)
                    else { continue }
                    workout = less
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
        return eased(fitted(LaidWeek(days: days, lightLegsOn: lightLegsOn, log: log), ask), ask)
    }

    /// On Relaxed the load of a week is at most the usual one: rides and runs get shorter, and go when too little is
    /// left of them. Never a lift, nor the only run or ride. A race has a week of its own.
    private func eased(_ laid: LaidWeek, _ ask: Ask) -> LaidWeek {
        guard level.week == .relaxed, targets == nil, let share = level.week.loadOfUsual,
            let usual = log.usualLoad(inWeekOf: day, config: config.training)
        else { return laid }
        var over =
            laid.log.load(from: day.weekStart, through: day.weekStart.adding(days: 6))
            + log.unseenLoad(from: day.weekStart, before: day, ofWeek: usual) - share * usual
        var left = done.mix.runs + done.mix.ride
        for one in laid.days.flatMap(\.workouts) where one.kind == .ride || one.kind.isRun { left += 1 }
        // The least protected first, and of those the last one.
        var minutes: [LocalDate: [WorkoutKind: Int]] = [:]
        for kind in [WorkoutKind.ride, .easy, .quality, .long] {
            for planned in laid.days.reversed() where over > 1 && (planned.date > day || ask.fixed == nil) {
                guard let workout = planned.workouts.first(where: { $0.kind == kind }),
                    let length = workout.minutes, length > 0
                else { continue }
                let load = workout.load(config.training, usualSets: log.usualLiftSets)
                let least = Int(plan.startRunMinutes)
                var most = min(length, Int(Double(length) * (1 - over / load)))
                if most < least { most = left > 1 ? 0 : min(length, least) }
                if most == 0 { left -= 1 }
                minutes[planned.date, default: [:]][kind] = most
                over -= load * (1 - Double(most) / Double(length))
            }
        }
        guard !minutes.isEmpty else { return laid }
        var (log, days) = (log, laid.days)
        for index in days.indices {
            let date = days[index].date
            log.plan(from: day, through: date)
            let limits =
                date == day
                ? ask.limits ?? self.limits(on: date, log, isLaid: true)
                : self.limits(on: date, log, isLaid: true)
            days[index].workouts = days[index].workouts.compactMap { workout in
                guard workout.kind == .ride || workout.kind.isRun, date > day || ask.fixed == nil else {
                    return workout
                }
                var slot = PastPlan.Workout(date, workout)
                if let most = minutes[date]?[workout.kind] {
                    guard most > 0 else { return nil }
                    slot.minutes = most
                }
                // How far a run may go can follow from the one that is shorter now.
                if let km = workout.run?.km { slot.km = min(km, limits.maxRunKm ?? km) }
                return less(
                    of: workout, than: slot, on: date, limits, minutes: self.minutes(on: date, ask), log)
            }
            for workout in days[index].workouts {
                log.add(planned: workout, on: date, config: config.training)
            }
        }
        return LaidWeek(days: days, lightLegsOn: laid.lightLegsOn, log: log, gaveWayOn: laid.gaveWayOn)
    }

    /// With two quality runs in a week that would grow by more than its step, the second one gets shorter
    /// until the week fits. When too little of it is left, it is an easy run, and in the end none. No other
    /// day gets longer or harder for it.
    private func fitted(_ laid: LaidWeek, _ ask: Ask) -> LaidWeek {
        let last = day.weekStart.adding(days: 6)
        let over = laid.log.km(from: day.weekStart, through: last, races: false) - lengths.mostWeekKm
        let quality = laid.days.filter { $0.workouts.contains { $0.kind == .quality } }.map(\.date)
        guard over > 1e-6, quality.count + done.mix.quality > 1, let second = quality.last,
            second > day || ask.fixed == nil
        else { return laid }
        var (log, days) = (log, laid.days)
        for index in days.indices {
            let date = days[index].date
            log.plan(from: day, through: date)
            if date >= second {
                let limits =
                    date == day
                    ? ask.limits ?? self.limits(on: date, log, isLaid: true)
                    : self.limits(on: date, log, isLaid: true)
                let minutes = minutes(on: date, ask)
                days[index].workouts = days[index].workouts.compactMap { workout in
                    guard let km = workout.run?.km, workout.kind != .race else { return workout }
                    if date == second, workout.kind == .quality {
                        return shorter(workout, km: km - over, on: date, limits, minutes: minutes, log)
                    }
                    // How far a run may go can follow from the one that is shorter now.
                    guard let most = limits.maxRunKm, km > most + 1e-6 else { return workout }
                    var slot = PastPlan.Workout(date, workout)
                    slot.km = most
                    return less(of: workout, than: slot, on: date, limits, minutes: minutes, log)
                }
            }
            for workout in days[index].workouts {
                log.add(planned: workout, on: date, config: config.training)
            }
        }
        return LaidWeek(days: days, lightLegsOn: laid.lightLegsOn, log: log, gaveWayOn: second)
    }

    private func shorter(
        _ workout: Workout, km: Double, on date: LocalDate, _ limits: Limits, minutes: Int?, _ log: DayLog
    ) -> Workout? {
        // A shorter run isn't planned.
        guard km >= plan.runMinutes / lengths.pace else { return nil }
        var room = Limits()
        room.maxRunKm = km
        room.tighten(with: limits)
        if let part = room.maxShareOfWeek { room.maxRunKm = min(room.maxRunKm!, part * lengths.shareOfKm) }
        let time = [minutes, room.maxMinutes].compactMap(\.self).min()
        let run =
            quality(on: date, room, most: room.maxRunKm!, minutes: time, log, inPlaceOf: workout)
            ?? self.workout(.easy, on: date, room, minutes: minutes, log)
        // Rounding can make it a shorter one.
        return run.flatMap { Double($0.minutes ?? 0) < plan.runMinutes ? nil : $0 }
    }

    /// No longer and no harder than the planned one that it takes the place of.
    func less(
        of workout: Workout, than slot: PastPlan.Workout, on date: LocalDate, _ limits: Limits, minutes: Int?,
        _ log: DayLog
    ) -> Workout? {
        guard workout.isMore(than: slot) else { return workout }
        var most = min(minutes ?? .max, slot.minutes ?? .max)
        if let km = slot.km, workout.kind != .quality {
            most = min(most, Int((km * lengths.pace - 1e-6).rounded(.up)))
        }
        let isLight = workout.kind == .lift && slot.isLight == true
        // Another hard session than the planned one may be longer at its shortest. Then it is an easy run.
        return (workout.kind.isRun ? [workout.kind, .easy] : [workout.kind]).lazy
            .compactMap { self.workout($0, on: date, limits, minutes: most, isLight: isLight, log) }
            .first { !$0.isMore(than: slot) }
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
                    km: $0, blocks: steady($0, targets?.walkBreaks, nil).blocks,
                    // Just finishing is an easy effort for the first half.
                    effort: targets?.walkBreaks == nil ? 8 : Int(config.training.longEffort),
                    // No `mostKm`: nothing shortens a race.
                    noHills: limits.noHills)
            }
            return race
        case .lift:
            var lift = Workout(.lift, title: "Lift", minutes: within(config.lifting.minutes))
            var day = LiftDay(limits, isLight: isLight || log.isLiftNew(on: date, config: plan))
            if plan.hasNeededLifts {
                lift.minutes = within(min(config.lifting.minutes, PlanConfig.neededLiftMinutes))
                day.mostSets = plan.neededLiftSets
            }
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
            return quality(on: date, limits, most: most, minutes: minutes, log)
        }
        if limits.isRunWalk {
            guard let run = runWalk(km: km, most: most, minutes: minutes, share: share, on: date) else {
                return nil
            }
            workout.title = kind == .long ? "Long run with walking breaks" : "Run and walk"
            workout.minutes = run.minutes
            workout.run = run.details
            workout.run?.noHills = limits.noHills
            workout.run?.mostKm = most.isFinite ? most : nil
            return workout
        }
        let fitting = rounded(min(km, minutes.map { Double($0) / pace } ?? km))
        guard fitting >= RunLengths.shortestKm else { return nil }
        let breaks = kind == .long ? targets?.walkBreaks : nil
        if breaks != nil { workout.title = "Long run with walking breaks" }
        let steady = steady(fitting, breaks, calmTarget)
        workout.minutes = steady.minutes
        workout.run = RunDetails(
            km: fitting, blocks: steady.blocks,
            effort: kind == .long ? Int(config.training.longEffort) : Int(config.training.easyEffort),
            noHills: limits.noHills, mostKm: most.isFinite ? most : nil)
        if kind == .long, share == 1, hasFastFinish(on: date, limits, log) {
            workout.run = workout.run.map { withFinish($0, on: date, log) }
        }
        return workout
    }

    // MARK: The user's own

    /// A run or a lift that the app doesn't write. The lift is in full, also as one of the first.
    ///
    /// - Parameter most: The furthest that today's limits let a run go. In a run without a plan the watch says so
    ///   once.
    func own(
        _ own: Choice.Own, _ kind: WorkoutKind, on date: LocalDate, _ limits: Limits, most: Double?,
        _ log: DayLog
    ) -> Workout? {
        guard kind.isRun else {
            guard var lift = workout(kind, on: date, limits, minutes: nil, log) else { return nil }
            let day = LiftDay(limits, isLight: false)
            (lift.own, lift.lift, lift.isLight) = (own, day, day.mode == .light)
            // Also when the week has only short ones.
            lift.minutes = min(config.lifting.minutes, limits.maxMinutes ?? config.lifting.minutes)
            return lift
        }
        let km = own.km ?? easyRunKm
        guard km >= RunLengths.shortestKm else { return nil }
        var run = Workout(kind, title: own.km == nil ? "Run" : kind == .long ? "Long run" : "Easy run")
        run.own = own
        run.run = RunDetails(km: km, blocks: [], effort: Int(config.training.easyEffort))
        if own.km == nil {
            run.run?.mostKm = most
        } else {
            let steady = steady(km, nil, .feel)
            run.run?.blocks = steady.blocks
            run.minutes = steady.minutes
        }
        return run
    }

    /// How far an easy run of this week goes.
    var easyRunKm: Double { max(rounded(lengths.easyKm), RunLengths.shortestKm) }

    /// Up to 3 runs of the last two weeks to do again, the newest first and each length once. Not a race or a hard
    /// one: nobody knows its steps. One that nobody named is what it looks like.
    func recentRuns(before date: LocalDate, _ log: DayLog) -> [(kind: WorkoutKind, own: Choice.Own)] {
        var runs: [(kind: WorkoutKind, own: Choice.Own)] = []
        for past in log.days.reversed()
        where (1...14).contains(date.days(since: past.day)) && runs.count < 3 {
            guard past.runs == 1, past.raceKm == 0,
                let kind = past.unnamed.first.map({ log.look(of: $0, on: past.day) })
                    ?? past.kinds.keys.first(where: \.isRun), kind != .quality
            else { continue }
            let km = rounded(past.runKm)
            guard km >= RunLengths.shortestKm, !runs.contains(where: { $0.own.km == km }) else { continue }
            runs.append((kind, Choice.Own(km: km, like: past.day)))
        }
        return runs
    }

    private var plan: PlanConfig { config.plan }

    /// All of `km` at one effort, with a walking break after each stretch if there are any.
    private func steady(
        _ km: Double, _ breaks: PlanConfig.RunWalk?, _ target: RunDetails.Step.Target?
    ) -> (blocks: [RunDetails.Block], minutes: Int) {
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
                            .init(kind: .run, length: .seconds(breaks.run * 60), target: target),
                            .init(kind: .walk, length: .seconds(breaks.walk * 60)),
                        ]))
            }
            rest = ((km - Double(rounds) * round) * 100).rounded() / 100
            minutes = Double(rounds * (breaks.run + breaks.walk))
        }
        if rest > 0 {
            blocks.append(
                .init(repeats: 1, steps: [.init(kind: .run, length: .km(rest), target: target)]))
        }
        return (blocks, Int((minutes + rest * lengths.pace - 1e-9).rounded(.up)))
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
                    since: first, on: day, runs: plan.runsToCount(of: mix), openedOn: [healing.openedOn])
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
                            .init(kind: .run, length: .seconds(pattern.run * 60), target: calmTarget),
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
            for run in entry.unnamed where run.isShort != true {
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
    ///
    /// - Parameter counts: Whether a day counts at all.
    func missed(_ saved: SavedWeek?, before day: LocalDate, counts: (LocalDate) -> Bool) -> Mix {
        var missed = Mix()
        guard let saved else { return missed }
        let planned = saved.latest.filter { $0.day < day && counts($0.day) }.map(\.kind)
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
    public func allows(_ kind: WorkoutKind) -> Bool {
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
        entry.isTraining = workout.isTraining(config)
        entry.isOnlyWalk = entry.isTraining && workout.kind == .walk ? true : nil
        entry.isOnlyOther = entry.isOnlyWalk
        entry.hasHardRun = workout.kind.isHardRun
        entry.load = workout.load(config, usualSets: usualLiftSets)
        if workout.kind.isRun {
            let km = workout.run?.km ?? 0
            entry.runs = 1
            entry.runKm = km
            if workout.kind == .race { entry.raceKm = km } else { entry.longestRunKm = km }
        }
        if workout.kind == .lift {
            entry.lifts = 1
            entry.hasHeavyLegs = workout.lift?.hasLightLegs != true && workout.lift?.mostSets == nil
        }
        if workout.kind == .ride { entry.longestRideMinutes = Double(workout.minutes ?? 0) }
        add(entry)
        if let session = workout.run?.session {
            add(hardRuns: [HardRun(id: "planned \(day)", day: day, kind: session)])
        }
    }
}
