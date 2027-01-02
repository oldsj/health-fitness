/// One day of a layout: rest, one workout, or two.
struct Cell: Hashable {
    var first: WorkoutKind
    var second: WorkoutKind?

    init(_ first: WorkoutKind, _ second: WorkoutKind? = nil) {
        self.first = first
        self.second = second
    }

    var kinds: [WorkoutKind] { [first] + (second.map { [$0] } ?? []) }
    var trains: Bool { first.isTraining }
    // The search asks these thousands of times, so none of them makes an array.
    var hasHardRun: Bool { first.isHardRun || second?.isHardRun == true }
    var hasRun: Bool { first.isRun || second?.isRun == true }
    var hasLift: Bool { has(.lift) }
    func has(_ kind: WorkoutKind) -> Bool { first == kind || second == kind }
    func isMade(only of: (WorkoutKind) -> Bool) -> Bool { of(first) && second.map(of) ?? true }

    /// In the order that breaks a tie. Two in a day come right before the main one of them alone.
    static let all: [Cell] = [
        Cell(.quality, .lift), Cell(.quality), Cell(.long), Cell(.lift, .easy), Cell(.lift, .ride),
        Cell(.lift),
        Cell(.easy), Cell(.ride), Cell(.walk), Cell(.rest),
    ]
    /// On a day with caution signs, an easy run or ride comes before a lift.
    static let allOnCautionDay: [Cell] = [
        Cell(.quality, .lift), Cell(.quality), Cell(.long), Cell(.easy), Cell(.ride), Cell(.lift, .easy),
        Cell(.lift, .ride), Cell(.lift), Cell(.walk), Cell(.rest),
    ]
}

/// Lays out the days that are left of a week: the rules W1 to W7 of "Placing the sessions" in
/// `docs/recommendation.md`, then the lowest cost.
struct WeekLayout {
    struct Day {
        var date: LocalDate
        /// Rest is always possible.
        var allowed: Set<WorkoutKind> = []
        var isFree = true
        var allowsTwo = false
        var isLongRunDay = false
        /// Less than a week after the last one, where that matters.
        var isSoonAfterLongRun = false
        /// What the user mostly does on other weekdays.
        var unusual: Set<WorkoutKind> = []
        /// Moved here by hand, and moved away from here.
        var wished: [WorkoutKind] = []
        var unwished: [WorkoutKind] = []
        /// What this day has so far, and stays here if it can: everything once the user has moved something, and
        /// the hard runs of a week that a plan holds.
        var kept: [WorkoutKind] = []
        var hasCaution = false
        /// What the user chose, or a race. None of the rules is asked.
        var fixed: Cell?
        /// Runs and quality runs that are done and still count in the 7 days up to this one.
        var runsBefore = 0
        var qualityBefore = 0
        /// What is done already today. It counts for the day after.
        var done: Before?
        /// The hard run that a workout made up for may not take away.
        var hardRun: WorkoutKind?
        /// It is for a hard run, and has room for a lift that was missed once that run is on another day.
        var canTakeLift = false
        /// It is for a lift, and could have one of these if the lift went to the day of it.
        var canSwapLift: Set<WorkoutKind> = []
    }

    /// What the day before means for a day.
    struct Before: Hashable {
        var hasHardRun = false
        var hasRun = false
        /// Every planned lift counts as leg lifting, until the app knows what is in it.
        var hasHeavyLegs = false
        /// How many days after it have no lift yet, because of one on it or before it.
        var liftRest = 0
        var kinds: Set<WorkoutKind> = []
        /// Training days in a row, this one included.
        var row = 0
        /// It is one of the week's training days.
        var trained = false
        /// All of that was another sport or a hard walk.
        var isOnlyOther = false
    }

    enum Intent { case none, finish, target }

    var days: [Day]
    /// What is still owed.
    var owed = Mix()
    /// What is done of the same mix.
    var done = Mix()
    var before = Before()
    /// Days of this week that trained, before the first of `days`.
    var trainedDays = 0
    var intent = Intent.none
    /// Also one early in the next week.
    var raceDay: LocalDate?
    var maxTrainDays: Int
    var maxDaysInRow: Int
    /// How many days without a lift come between two.
    var liftRestDays: Int
    /// Lifts are only what's needed: the second one gives way first, and none is heavy on the legs.
    var hasNeededLifts = false
    /// What a level asks for. `nil` on Normal.
    var wants: Wants?
    /// How many days of training without a hard run come before one, and the first day that counts as one.
    var easyDays = 0
    var easyFrom: LocalDate?
    var restDayBetweenRuns = false
    var runsPerWeek: Int?
    var qualityPerWeek: Int?
    /// How many runs the 6 days before the race still have room for, so that it is no run too many itself. `nil`
    /// without such a limit.
    var runsToRace: Int?
    /// The hard run that `protect` moved or left out for a lift.
    private(set) var madeRoom: WorkoutChange?
    var leftOutForLift: WorkoutKind?

    /// What a level asks for on top of the rules. It comes before runs and rides, and after lifts.
    struct Wants {
        var trainDays: Int
        var daysInRow: Int
        var hasHardDaysApart: Bool
    }

    /// A level alone never changes how many lifts there are, so what it asks for comes after them.
    ///
    /// - Parameter lifts: How many the same days have on Normal.
    mutating func hold(to level: TrainingLevel, lifts: Int, _ config: Config) {
        owed.lift = min(owed.lift, lifts)
        let days = level.trainDays(config.plan.maxTrainDays)
        maxTrainDays = max(maxTrainDays, days)
        wants = Wants(
            trainDays: days, daysInRow: level.daysInRow ?? config.training.maxDaysInRow,
            hasHardDaysApart: level == .relaxed)
    }

    struct Result {
        var cells: [Cell]
        /// Sessions dropped, most protected first.
        var dropped: [Int]
        /// The week's only lift is the day before a hard run, with its leg exercises light.
        var lightLegsOn: LocalDate?
    }

    /// Always finds one, because rest is always possible.
    func solve() -> Result {
        var search = Search(self, allowsLightLegs: false)
        return solve(&search)
    }

    /// As a week that comes after one like itself: its Monday comes after its own Sunday.
    func solveRepeated() -> Result {
        // What starts a week isn't part of what the search knows, so the second time costs next to nothing.
        var search = Search(self, allowsLightLegs: false)
        var layout = self
        layout.before = before(after: solve(&search).cells)
        return layout.solve(&search)
    }

    private func solve(_ search: inout Search) -> Result {
        guard let best = search.best(after: before) else {
            return Result(cells: days.map { _ in Cell(.rest) }, dropped: [])
        }
        // The week's only lift would be dropped: it may go before a hard run, with light legs.
        guard owed.lift + done.lift > 0, best.dropped[0] > 0 else { return best }
        var second = Search(self, allowsLightLegs: true)
        guard let other = second.best(after: before), other.dropped[0] == 0 else { return best }
        return other
    }

    /// How many of the lifts that are owed have no day.
    var liftsLeftOut: Int { owed.lift - solve().cells.count(where: \.hasLift) }

    /// Something that was missed never costs a hard run that the week has without it. A missed lift doesn't go to
    /// the day before one either, not even with light legs.
    ///
    /// The hard runs stay on their own days. Only if a lift has no day then, they go as early as they can, and that
    /// only if it makes room for the lift.
    ///
    /// - Parameters:
    ///   - without: The days without what was missed.
    ///   - planned: What they were for.
    ///   - canMoveRuns: Not for a lift in race week, or once the user has moved something.
    ///   - isLiftOverdue: There was no lift for two weeks. Then this week's first one is the last thing to go, as in
    ///     a week that is too full: one hard run gives way if nothing else makes room, the quality run first.
    mutating func protect(
        _ without: WeekLayout, _ planned: [LocalDate: [WorkoutKind]], canMoveRuns: Bool, isLiftOverdue: Bool
    ) {
        let open = self
        let cells = without.solve().cells
        protect(cells, planned)
        guard canMoveRuns else { return }
        let left = liftsLeftOut
        guard left > 0 else { return }
        var early = without
        for index in early.days.indices { early.days[index].kept = [] }
        var other = open
        other.protect(early.solve().cells, planned)
        if other.liftsLeftOut < left {
            self = other
            madeRoom = movedRun(planned)
            return
        }
        guard isLiftOverdue, done.lift == 0, left == owed.lift else { return }
        for kind in [WorkoutKind.quality, .long] {
            for index in cells.indices where cells[index].has(kind) && days[index].fixed == nil {
                var fewer = cells
                fewer[index] = Cell(.rest)
                other = open
                for hard in [WorkoutKind.quality, .long] { other.owed[hard] = fewer.count { $0.has(hard) } }
                other.protect(fewer, planned, gaveWay: index)
                if other.liftsLeftOut < left {
                    self = other
                    madeRoom = WorkoutChange(kind: kind, from: days[index].date)
                    return
                }
            }
        }
    }

    /// A lift may take the day of a hard run, and the order of what goes first decides.
    mutating func openHardDaysToLifts() {
        for index in days.indices where days[index].canTakeLift {
            days[index].allowed.insert(.lift)
            days[index].hardRun = nil
        }
    }

    /// A hard run that isn't on the day it was planned for.
    private func movedRun(_ planned: [LocalDate: [WorkoutKind]]) -> WorkoutChange? {
        let week = zip(days.map(\.date), solve().cells)
        func has(_ kind: WorkoutKind, _ date: LocalDate) -> Bool { planned[date]?.contains(kind) == true }
        for (date, cell) in week {
            for kind in planned[date] ?? [] where kind.isHardRun && !cell.has(kind) {
                if let to = week.first(where: { $0.1.has(kind) && !has(kind, $0.0) })?.0 {
                    return WorkoutChange(kind: kind, from: date, to: to)
                }
            }
        }
        return nil
    }

    /// - Parameter gaveWay: The day whose hard run is left out for a lift.
    private mutating func protect(
        _ cells: [Cell], _ planned: [LocalDate: [WorkoutKind]], gaveWay: Int? = nil
    ) {
        var isOpened = false
        for (index, cell) in cells.enumerated() {
            days[index].hardRun = cell.kinds.first(where: \.isHardRun)
            let plan = planned[days[index].date] ?? []
            let isLiftDay = cell.hasLift || plan.contains(.lift)
            if days[index].canTakeLift, !cell.hasHardRun {
                days[index].allowed.insert(.lift)
                isOpened = true
            }
            if index + 1 < cells.count, cells[index + 1].hasHardRun, !isLiftDay {
                days[index].allowed.remove(.lift)
            }
        }
        guard isOpened else { return }
        // A day whose run has no other day stays as easy as that makes it, for example after being sick.
        let week = solve().cells
        func isLeftOut(_ kind: WorkoutKind) -> Bool {
            kind.isHardRun && week.count { $0.has(kind) } < planned.values.joined().count { $0 == kind }
        }
        for index in days.indices where days[index].canTakeLift && index != gaveWay {
            if planned[days[index].date]?.contains(where: isLeftOut) == true {
                days[index].allowed.remove(.lift)
            }
        }
    }

    /// Whether a workout of this kind may be today's, as far as the week's own rules go.
    func fitsToday(_ kind: WorkoutKind) -> Bool {
        !days.isEmpty
            && problems(Cell(kind), on: 0, after: start).isEmpty
    }

    struct Broken: Hashable {
        var rule: WeekRule
        /// Where in `days`.
        var index: Int
    }

    /// The rules that a week breaks, in their order. For telling why a move doesn't fit.
    func brokenRules(_ cells: [Cell]) -> [Broken] {
        var state = start
        var broken: [Broken] = []
        for (index, cell) in cells.enumerated() {
            if days[index].fixed == nil {
                broken += problems(cell, on: index, after: state).map { Broken(rule: $0, index: index) }
                if cell.second != nil, !days[index].allowsTwo {
                    broken.append(Broken(rule: .freeDays, index: index))
                }
            }
            state = next(cell, on: index, after: state)
        }
        return broken.sorted { ($0.rule.rawValue, $0.index) < ($1.rule.rawValue, $1.index) }
    }

    // MARK: Rules

    fileprivate struct State: Hashable {
        var remaining: Mix
        var before: Before
        var trained: Int
        var easyDays: Int
        /// Of these days so far. Also what the week doesn't owe: a race, and what the user chose for today.
        var runs = 0
        var quality = 0
        /// Of `runs`, the ones in the 6 days before the race.
        var toRace = 0
        var usedLightLegs = false
    }

    fileprivate var start: State {
        State(remaining: owed, before: before, trained: trainedDays, easyDays: easyDays)
    }

    private func problems(_ cell: Cell, on index: Int, after state: State) -> [WeekRule] {
        let day = days[index]
        var broken: [WeekRule] = []
        let toRace = raceDay.map { $0.days(since: day.date) }
        if cell.hasHardRun, state.before.hasHardRun || toRace == 1 { broken.append(.hardRunsApart) }
        if cell.hasHardRun, state.before.hasHeavyLegs { broken.append(.freshLegs) }
        if cell.hasHardRun, state.easyDays > 0 { broken.append(.dailyRules) }
        if cell.hasLift, state.before.liftRest > 0 { broken.append(.liftsApart) }
        if cell.hasLift, cell.has(.long) { broken.append(.noLiftOnLongRun) }
        if cell.trains, day.done?.trained != true {
            if state.before.row >= maxDaysInRow || state.trained >= maxTrainDays { broken.append(.restDays) }
        }
        if cell.hasLift, let toRace, (0...2).contains(toRace) { broken.append(.beforeRace) }
        // Not a free day, or a daily rule.
        if !cell.isMade(only: { $0 == .rest || day.allowed.contains($0) }) {
            broken.append(day.isFree ? .dailyRules : .freeDays)
        }
        if let hardRun = day.hardRun, !cell.has(hardRun) { broken.append(.hardRunsApart) }
        if cell.hasRun {
            if restDayBetweenRuns, state.before.hasRun { broken.append(.dailyRules) }
            if let runsPerWeek, day.runsBefore + state.runs >= runsPerWeek { broken.append(.dailyRules) }
            if let runsToRace, isInWeekToRace(day.date), state.toRace >= runsToRace {
                broken.append(.dailyRules)
            }
        }
        if cell.has(.quality), let qualityPerWeek, day.qualityBefore + state.quality >= qualityPerWeek {
            broken.append(.dailyRules)
        }
        return broken
    }

    private func isInWeekToRace(_ date: LocalDate) -> Bool {
        raceDay.map { (1...6).contains($0.days(since: date)) } ?? false
    }

    private func next(_ cell: Cell, on index: Int, after state: State) -> State {
        var state = state
        let done = days[index].done
        var kinds = done?.kinds ?? []
        func add(_ kind: WorkoutKind) {
            guard kind != .rest else { return }
            state.remaining[kind] = max(0, state.remaining[kind] - 1)
            if kind.isRun { state.runs += 1 }
            if kind.isRun, isInWeekToRace(days[index].date) { state.toRace += 1 }
            if kind == .quality { state.quality += 1 }
            kinds.insert(kind)
        }
        add(cell.first)
        if let second = cell.second { add(second) }
        let trained = cell.trains || done?.trained == true
        if trained { state.trained += 1 }
        let isEasyDay = cell.trains || done?.trained == true && done?.isOnlyOther != true
        if isEasyDay, !cell.hasHardRun, done?.hasHardRun != true,
            easyFrom.map({ $0 <= days[index].date }) ?? true
        {
            state.easyDays = max(0, state.easyDays - 1)
        }
        state.before = Before(
            hasHardRun: cell.hasHardRun || done?.hasHardRun == true,
            hasRun: cell.hasRun || done?.hasRun == true,
            hasHeavyLegs: cell.hasLift && !hasNeededLifts || done?.hasHeavyLegs == true,
            liftRest: cell.hasLift || done?.liftRest ?? 0 > 0
                ? liftRestDays : max(0, state.before.liftRest - 1),
            kinds: kinds, row: trained ? state.before.row + 1 : 0, trained: trained)
        return state
    }

    /// What these days leave for the day after them.
    func before(after cells: [Cell]) -> Before {
        cells.enumerated().reduce(start) {
            next($1.element, on: $1.offset, after: $0)
        }.before
    }

    // MARK: Cost

    /// How many sessions are dropped, most protected first.
    private func dropped(_ remaining: Mix) -> [Int] {
        // Which ones of a kind there are in the end. The first lift is the last one to go.
        func missing(_ kind: WorkoutKind, number: Int) -> Int {
            let all = owed[kind] + done[kind]
            return all >= number && all - remaining[kind] < number ? 1 : 0
        }
        let cardio = owed.runs + owed.ride
        let hasNoCardio =
            cardio > 0 && done.runs + done.ride == 0 && remaining.runs + remaining.ride == cardio
        let lifts = (1...3).map { missing(.lift, number: $0) }
        let quality = (1...2).map { missing(.quality, number: $0) }
        if hasNeededLifts {
            let long =
                owed.long + done.long > 0 || intent == .none ? remaining.long : missing(.easy, number: 1)
            let middle =
                intent == .finish
                ? [long, remaining.easy, quality[0], quality[1], remaining.ride]
                : intent == .target
                    ? [long, quality[0], remaining.easy, quality[1], remaining.ride]
                    : [hasNoCardio ? 1 : 0, long, quality[0], remaining.easy, remaining.ride, quality[1]]
            return [lifts[0]] + middle + [lifts[1], remaining.walk]
        }
        switch intent {
        case .none:
            return [
                lifts[0], hasNoCardio ? 1 : 0, lifts[1], remaining.long, quality[0], remaining.easy,
                remaining.ride, quality[1], lifts[2], remaining.walk,
            ]
        case .finish, .target:
            // Without a long run, the longest easy one takes its place.
            let long = owed.long + done.long > 0 ? remaining.long : missing(.easy, number: 1)
            let middle =
                intent == .finish
                ? [lifts[1], remaining.easy, quality[0]] : [quality[0], lifts[1], remaining.easy]
            return [lifts[0], long] + middle + [quality[1], remaining.ride, lifts[2], remaining.walk]
        }
    }

    /// Compared from the first number to the last: what the level asks for, sessions dropped, a week arranged by
    /// hand that isn't kept, hard days in a row on Relaxed, days with two, long runs on another day than wished,
    /// workouts on another weekday than usual, the same kind on two days in a row, and then day by day the order of
    /// `Cell.all`.
    private struct Cost: Comparable {
        /// Lifts that Normal has, and days over what the level has. Both 0 on Normal.
        var level = [0, 0]
        var dropped: [Int] = []
        var daily = [0, 0, 0, 0, 0, 0, 0]
        var ranks: [Int] = []

        static func < (a: Cost, b: Cost) -> Bool {
            if a.level != b.level { return a.level.lexicographicallyPrecedes(b.level) }
            if a.dropped != b.dropped { return a.dropped.lexicographicallyPrecedes(b.dropped) }
            if a.daily != b.daily { return a.daily.lexicographicallyPrecedes(b.daily) }
            return a.ranks.lexicographicallyPrecedes(b.ranks)
        }
    }

    /// Tries every allowed arrangement, from the last day back. Days that start alike share one answer.
    private struct Search {
        struct Key: Hashable {
            var index: Int
            var state: State
        }

        let layout: WeekLayout
        let allowsLightLegs: Bool
        private let options: [[(rank: Int, cell: Cell)]]
        private var known: [Key: (cost: Cost, cells: [Cell], lightLegsOn: LocalDate?)?] = [:]

        init(_ layout: WeekLayout, allowsLightLegs: Bool) {
            self.layout = layout
            self.allowsLightLegs = allowsLightLegs
            options = layout.days.map(Self.options)
        }

        mutating func best(after before: Before) -> Result? {
            var state = layout.start
            state.before = before
            return best(from: 0, state).map {
                Result(cells: $0.cells, dropped: $0.cost.dropped, lightLegsOn: $0.lightLegsOn)
            }
        }

        private mutating func best(from index: Int, _ state: State)
            -> (cost: Cost, cells: [Cell], lightLegsOn: LocalDate?)?
        {
            guard index < layout.days.count else {
                let lifts = layout.wants == nil ? 0 : state.remaining.lift
                return (Cost(level: [lifts, 0], dropped: layout.dropped(state.remaining)), [], nil)
            }
            let key = Key(index: index, state: state)
            if let known = known[key] { return known }
            let day = layout.days[index]
            var best: (cost: Cost, cells: [Cell], lightLegsOn: LocalDate?)?
            for (rank, cell) in options[index] {
                guard let step = step(cell, on: index, after: state),
                    let rest = self.best(from: index + 1, step.state)
                else { continue }
                let cost = cost(of: cell, rank: rank, on: day, after: step.before, and: rest.cost)
                if best.map({ cost < $0.cost }) ?? true {
                    best = (cost, [cell] + rest.cells, step.lightLegsOn ?? rest.lightLegsOn)
                }
            }
            known[key] = best
            return best
        }

        private struct Step {
            /// Before the day, and after it.
            var before: State
            var state: State
            var lightLegsOn: LocalDate?
        }

        /// What a day comes to with this cell, or `nil` if a rule is against it. By itself, as `cost` is.
        private func step(_ cell: Cell, on index: Int, after state: State) -> Step? {
            var state = state
            var lightLegsOn: LocalDate?
            if layout.days[index].fixed == nil {
                guard cell.isMade(only: { $0 == .rest || state.remaining[$0] > 0 }) else { return nil }
                var problems = layout.problems(cell, on: index, after: state)
                if allowsLightLegs, problems == [.freshLegs], index > 0, !state.usedLightLegs,
                    layout.done.lift == 0, state.remaining.lift == layout.owed.lift - 1
                {
                    problems = []
                    state.usedLightLegs = true
                    lightLegsOn = layout.days[index - 1].date
                }
                // Then it is the week's only one.
                if state.usedLightLegs, cell.hasLift { return nil }
                guard problems.isEmpty else { return nil }
            }
            return Step(
                before: state, state: layout.next(cell, on: index, after: state), lightLegsOn: lightLegsOn)
        }

        /// By itself, so that it takes no stack while the days after it are tried.
        private func cost(of cell: Cell, rank: Int, on day: Day, after state: State, and rest: Cost) -> Cost {
            var cost = rest
            cost.daily[0] +=
                day.wished.count { !cell.has($0) } + day.unwished.count(where: cell.has)
            cost.daily[1] += day.kept.count { !cell.has($0) }
            if let wants = layout.wants, cell.trains, day.done?.trained != true {
                cost.level[1] += state.trained >= wants.trainDays ? 1 : 0
                cost.level[1] += state.before.row >= wants.daysInRow ? 1 : 0
                let isHard = cell.hasHardRun || cell.hasLift && !layout.hasNeededLifts
                let isAfterHard = state.before.hasHardRun || state.before.hasHeavyLegs
                cost.daily[2] += wants.hasHardDaysApart && isHard && isAfterHard ? 1 : 0
            }
            cost.daily[3] += cell.second == nil ? 0 : 1
            if cell.first == .long {
                cost.daily[4] += (day.isLongRunDay ? 0 : 2) + (day.isSoonAfterLongRun ? 1 : 0)
            }
            cost.daily[5] += day.unusual.count(where: cell.has)
            cost.daily[6] += state.before.kinds.count(where: cell.has)
            cost.ranks.insert(rank, at: 0)
            return cost
        }

        /// By day: what may be on it at all, each with its place in the order.
        private static func options(_ day: Day) -> [(rank: Int, cell: Cell)] {
            if let fixed = day.fixed { return [(0, fixed)] }
            return (day.hasCaution ? Cell.allOnCautionDay : Cell.all).enumerated().map {
                ($0.offset, $0.element)
            }
            .filter { _, cell in
                (day.allowsTwo || cell.second == nil)
                    && cell.isMade(only: { $0 == .rest || day.allowed.contains($0) })
            }
        }
    }
}
