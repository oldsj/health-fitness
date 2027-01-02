import Foundation
import Testing

@testable import Core

/// Somebody invented who opens the app every morning, with what the app keeps from one day to the next.
private struct Diary {
    var config = Config()
    /// "Do your lift days always train legs?"
    var trainsLegs = false
    var history: History
    var day: LocalDate
    var week: SavedWeek?
    var past = PastPlan()
    /// The first pick of this week, with its lengths.
    private(set) var first: Recommendation?
    /// What was done this week.
    private(set) var workouts: [Workout] = []

    /// 8 weeks like the plan, up to the Sunday before `monday`.
    init(from monday: LocalDate, _ change: (inout PlanConfig) -> Void) {
        change(&config.plan)
        day = monday
        history = History(from: monday.adding(days: -80), through: monday, timeZone: "UTC")
        let mix = config.plan.mix
        let days = config.plan.freeDays.map(\.weekday)
        guard !days.isEmpty else { return }
        for week in 1...8 {
            func date(_ index: Int) -> LocalDate {
                monday.adding(days: -7 * week + days[index % days.count] - 1)
            }
            let runs =
                Array(repeating: (RunKind.quality, 6.0), count: mix.quality)
                + Array(repeating: (.easy, 6), count: mix.easy)
                + Array(repeating: (.long, 11), count: mix.long)
            for (index, run) in runs.enumerated() {
                add(run.0, km: run.1, minutes: run.1 * 6, on: date(index))
            }
            for index in 0..<mix.lift { add(.lift, on: date(index + runs.count)) }
            for index in 0..<mix.ride { add(.ride, on: date(index)) }
        }
    }

    var log: DayLog { derive(history, config: config).log }

    private var morning: Date { Date(timeIntervalSinceReferenceDate: 800_000_000) }

    mutating func add(_ kind: RunKind, km: Double, minutes: Double, on day: LocalDate) {
        history.runs.append(
            Run(
                id: "run \(day) \(history.runs.count)", day: day,
                start: morning.addingTimeInterval(Double(history.runs.count) * 86_400), minutes: minutes,
                km: km, kind: kind))
    }

    mutating func add(_ kind: WorkoutKind, on day: LocalDate) {
        if kind == .lift {
            history.lifts.append(
                Lift(id: "lift \(day)", day: day, minutes: 40, legs: trainsLegs ? .trained : .none))
        }
        if kind == .ride {
            history.rides.append(Ride(id: "ride \(day)", day: day, minutes: 45, isPlanned: true))
        }
    }

    func pick(_ choice: Choice? = nil, feel: Feel = .fine, knownThrough: LocalDate? = nil) -> Recommendation {
        var history = history
        history.through = knownThrough ?? day
        (history.week, history.past) = (week, past)
        var today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: knownThrough ?? day)
        today.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(feel, at: morning))]
        today.choice = choice
        return decide(derive(history, config: config), today, config: config)
    }

    /// The first pick of a week makes its plan, before the user chooses anything.
    mutating func open(_ pick: Recommendation) {
        guard week == nil else { return }
        first = pick
        let plan = pick.week.days.filter { $0.day >= day }.flatMap { ahead in
            ahead.workouts.map { PlannedWorkout(ahead.day, $0.kind) }
        }
        week = SavedWeek(start: day.weekStart, first: plan, latest: plan)
        (past.week, past.madeOn) = (PastPlan.ahead(pick.week, from: day), day)
    }

    /// The end of the day: what was planned for it is done, or not. Returns the day's last pick. That is the one
    /// the app goes on with, and after a workout it says "Done for today".
    @discardableResult
    mutating func end(
        _ pick: Recommendation, choice: Choice? = nil, feel: Feel = .fine, isDone: Bool
    ) -> Recommendation {
        let own = choice == nil ? pick : self.pick(feel: feel)
        // What "Not today" took off is what the app's own pick had.
        let was = pick.isByHand && pick.pick.kind == .rest ? own : pick
        let now = [was.pick, was.second?.workout].compactMap(\.self).filter { $0.kind != .rest }
        open(own)
        for workout in [pick.pick, pick.second?.workout].compactMap(\.self)
        where isDone && workout.kind != .rest {
            workouts.append(workout)
            if let run = workout.run, let kind = workout.kind.runKind {
                add(kind, km: run.km, minutes: Double(workout.minutes ?? 0), on: day)
            } else {
                add(workout.kind, on: day)
            }
        }
        let last = isDone ? self.pick(choice, feel: feel) : pick
        let ahead = last.week.days.filter { $0.day > day }.flatMap { ahead in
            ahead.workouts.map { PlannedWorkout(ahead.day, $0.kind) }
        }
        let before = week?.latest.filter { $0.day < day } ?? []
        week?.latest = before + now.map { PlannedWorkout(day, $0.kind) } + ahead
        past.workouts += now.map { .init(day, $0) }
        // With Keep my days it is what the app itself had on the first day.
        if config.plan.daysCanMove {
            // "Not today" is held to what the app showed before the tap, like a day that was simply missed.
            let kept = choice == .notToday ? own : last
            (past.week, past.madeRoom) = (PastPlan.ahead(kept.week, from: day), kept.madeRoom)
        } else if past.madeOn == day {
            past.week = PastPlan.ahead(own.week, from: day)
        }
        day = day.adding(days: 1)
        history.through = day
        if day.weekday == 1 {
            past.lastWeek = week?.first ?? []
            (week, first, workouts, past.week, past.madeOn) = (nil, nil, [], [], nil)
        }
        return last
    }

    /// Up to a day, with everything done but what was planned for `missed`.
    mutating func go(to end: LocalDate, missing missed: Set<LocalDate> = []) {
        while day < end { self.end(pick(), isDone: !missed.contains(day)) }
    }
}

private let monday = LocalDate("2026-03-02")!
private func on(_ weekday: Int, week: Int = 0) -> LocalDate { monday.adding(days: weekday - 1 + 7 * week) }

/// The Running mix. Tuesday is the usual rest day, and on Thursday nothing is possible.
private func runner(canMove: Bool = true) -> Diary {
    Diary(from: monday) {
        $0.freeDays = [1, 3, 5, 6, 7].map { PlanConfig.FreeDay(weekday: $0) }
        ($0.restDays, $0.daysCanMove) = ([2], canMove)
    }
}

/// What a missed day may never do, over many invented weeks: make another day longer or harder, add to the
/// week, use a day that is never free, cost a planned hard run, or bend a rule of the week. A workout that is
/// done after it adds nothing either. With Keep my days nothing moves at all.
@Test(arguments: 1...12)
func aMissedDayNeverAddsAnything(seed: Int) throws {
    var random = SeededRandom(seed)
    let canMove = random.chance(0.6)
    var diary = Diary(from: monday) { plan in
        repeat {
            plan.mix = Mix(
                long: random.int(0...1), quality: random.int(0...2), easy: random.int(0...3),
                ride: random.pick([0, 0, 1, 2]), lift: random.int(0...3))
        } while plan.mix == Mix()
        let days = (1...7).map { _ in random.pick([0, 0, 0, 0, 1, 2]) }
        plan.freeDays = days.enumerated().filter { $0.element == 0 }.map {
            PlanConfig.FreeDay(
                weekday: $0.offset + 1, minutes: random.pick([nil, nil, 40]), allowsTwo: random.chance(0.2))
        }
        plan.restDays = days.enumerated().filter { $0.element == 1 }.map { $0.offset + 1 }
        plan.maxTrainDays = random.int(3...6)
        plan.daysCanMove = canMove
    }
    diary.trainsLegs = random.chance(0.7)
    let plan = diary.config.plan
    guard !plan.freeDays.isEmpty else { return }
    var missed: [LocalDate] = []
    /// This week as it last stood, from the day of that pick on: nothing may be more than one of these.
    var stood: [LocalDate: [Workout]] = [:]
    /// All of this week on the morning of its first missed day. With Keep my days, on its first day.
    var most: (count: Int, km: Double)?

    func days(_ week: WeekPlan, from day: LocalDate) -> [LocalDate: [Workout]] {
        Dictionary(uniqueKeysWithValues: week.days.filter { $0.day >= day }.map { ($0.day, $0.workouts) })
    }
    func total(_ ahead: [LocalDate: [Workout]]) -> (count: Int, km: Double) {
        let all = diary.workouts + ahead.values.joined()
        return (all.count, all.reduce(0) { $0 + ($1.run?.km ?? 0) })
    }

    /// Every day has what it had, or less, and the week has no more than it had.
    func expectNoMore(_ pick: Recommendation, extra: MissedDay? = nil) throws {
        let day = pick.day
        var ahead = days(pick.week, from: day)
        let (now, most) = (total(ahead), try #require(most))
        #expect(now.count <= most.count && now.km <= most.km + 1e-6, "\(day)")
        if let extra {
            // It is the missed one, or less of it.
            let was = diary.past.training(on: extra.rested).first { $0.kind == pick.pick.kind }
            #expect(try !pick.pick.isMore(than: #require(was)), "\(day): \(pick.pick)")
            ahead[day] = nil
        }
        let missedBefore = day.adding(days: pick.isByHand ? 1 : 0)
        let hasMissedLift =
            canMove && stood.contains { $0.key < missedBefore && $0.value.contains { $0.kind == .lift } }
        for (date, workouts) in ahead {
            let was = stood[date] ?? []
            #expect(workouts.count <= max(was.count, canMove ? 1 : 0), "\(day): \(date)")
            for workout in workouts {
                func stands(_ kind: WorkoutKind) -> Bool {
                    kind == workout.kind || workout.kind == .easy && kind.isHardRun
                }
                // Also the day of a hard run, once that is on another one.
                let givesWay =
                    hasMissedLift && workout.kind == .lift && !workouts.contains { $0.kind.isHardRun }
                // A missed lift and the next one would be too close, so that one and an easy workout trade places.
                let isSwapped =
                    hasMissedLift && [.easy, .ride, .walk].contains(workout.kind)
                    && was.contains { $0.kind == .lift }
                #expect(
                    was.isEmpty || givesWay || isSwapped || was.contains { stands($0.kind) },
                    "\(day): \(date) \(workout.kind)")
                #expect(
                    stood.values.joined().contains {
                        stands($0.kind) && !workout.isMore(than: .init(day, $0))
                    }, "\(day): \(date) \(workout)")
            }
        }
    }

    /// What was missed goes where there is room. It never costs a hard run that the week has without it, and a
    /// lift never goes to the day before one.
    func expectHardRuns(_ pick: Recommendation, as without: Recommendation, from first: LocalDate) {
        let ahead = pick.week.days.filter { $0.day >= first }
        for kind in [WorkoutKind.long, .quality] {
            let kept = without.week.days.filter { $0.day >= first }.flatMap(\.workouts)
            #expect(
                ahead.flatMap(\.workouts).count { $0.kind == kind } >= kept.count { $0.kind == kind },
                "\(pick.day): \(kind)")
        }
        for (day, next) in zip(ahead, ahead.dropFirst()) where next.workouts.contains(where: \.kind.isHardRun)
        {
            guard day.workouts.contains(where: { $0.kind == .lift }) else { continue }
            let wasThere =
                without.week[day.day]?.workouts.contains { $0.kind == .lift } == true
                || diary.past.week.contains { $0.day == day.day && $0.kind == .lift }
            #expect(wasThere, "\(pick.day): \(day.day)")
        }
    }

    /// All that is ahead after a workout was ahead before it, once and no more than it was.
    func expectNothingNew(_ evening: Recommendation, after pick: Recommendation) {
        var left = pick.week.days.filter { $0.day > pick.day }.flatMap(\.workouts)
        let ahead = evening.week.days.filter { $0.day > pick.day }.flatMap(\.workouts)
        for workout in ahead.sorted(by: { $0.run?.km ?? 0 > $1.run?.km ?? 0 }) {
            let same = left.firstIndex {
                $0.kind == workout.kind && !workout.isMore(than: .init(pick.day, $0))
            }
            let other = left.firstIndex {
                workout.kind == .easy && $0.kind.isRun && !workout.isMore(than: .init(pick.day, $0))
            }
            #expect((same ?? other).map { left.remove(at: $0) } != nil, "\(pick.day): \(workout)")
        }
    }

    while diary.day < monday.adding(days: 21) {
        let day = diary.day
        var choice: Choice? = random.chance(0.08) ? .notToday : nil
        let feel: Feel = random.chance(0.1) ? .tired : .fine
        let isFirst = diary.week == nil
        let own = diary.pick(feel: feel)
        if isFirst {
            // The same week without what was missed last week. With the rest day closed it has as much.
            var closed = diary
            closed.past.workouts = []
            stood = days(closed.pick(feel: feel).week, from: day)
            most = total(stood)
        }
        diary.open(own)
        #expect(diary.pick(feel: feel).week == own.week, "\(day): opened twice")
        let hasMissed = missed.contains { $0 >= day.weekStart && !plan.isRestDay($0) }
        if isFirst || !canMove || hasMissed {
            try expectNoMore(own)
        } else {
            most = total(days(own.week, from: day))
        }
        if isFirst || canMove && !hasMissed { stood = days(own.week, from: day) }
        if canMove, !isFirst, hasMissed {
            var without = diary
            without.past.week.removeAll { $0.day < day }
            expectHardRuns(own, as: without.pick(feel: feel), from: day)
        }

        // "Not today" is a missed day that they say themselves. The extra is a missed day made good.
        let extra = own.missedDay.flatMap { $0.extra == nil || random.chance(0.4) ? nil : $0 }
        if let extra { choice = extra.extra }
        let pick = choice == nil ? own : diary.pick(choice, feel: feel)
        // It goes by what the app showed before the tap.
        if canMove, choice == .notToday { stood = days(own.week, from: day) }
        if choice != nil { try expectNoMore(pick, extra: extra) }
        if canMove, choice == .notToday { expectHardRuns(pick, as: own, from: day.adding(days: 1)) }
        if let extra {
            // Only the one that it says it takes the place of is gone.
            for ahead in own.week.days where ahead.day > day {
                var kinds = ahead.workouts.map(\.kind)
                if ahead.day == extra.insteadOf { kinds.removeAll { $0 == pick.pick.kind } }
                #expect(pick.week[ahead.day]?.workouts.map(\.kind) == kinds, "\(day): \(ahead.day)")
            }
        }

        // Never two rest days for one missed day, and none with Keep my days.
        let open = pick.week.days.filter {
            $0.day >= day && plan.isRestDay($0.day) && !$0.workouts.isEmpty
        }
        #expect(canMove || open.allSatisfy { extra?.restDay == $0.day }, "\(day)")
        #expect(open.count <= missed.count { $0 >= day.adding(days: -PastPlan.days) }, "\(day)")
        expectWeekRules(pick, on: day, diary.log, diary.config)

        let isDone = choice != .notToday && random.chance(0.75)
        if !isDone, own.week[day]?.workouts.contains(where: { $0.kind.isTraining }) == true {
            missed.append(day)
        }
        let evening = diary.end(pick, choice: choice, feel: feel, isDone: isDone)
        if isDone, hasMissed || !canMove { expectNothingNew(evening, after: pick) }
        if canMove, choice != .notToday { stood = days(evening.week, from: day) }
        if diary.week == nil { stood = [:] }
    }
}

@Suite struct MissedDays {
    @Test func aMissedSaturdayOpensTheRestDayOfTheNextWeek() throws {
        var diary = runner()
        diary.go(to: on(6))
        #expect(diary.pick().pick.kind.isTraining)
        #expect(diary.pick().missedDay == nil, "Today isn't over")
        var asPlanned = diary
        diary.end(diary.pick(), isDone: false)
        // Sunday already says so, for a day of the next week.
        let open = MissedDay(rested: on(6), restDay: on(2, week: 1), isOpen: true)
        #expect(diary.pick().missedDay == open)
        // A long hike that day was no rest. A stroll was.
        for (minutes, missed) in [(300.0, nil), (90, open)] {
            var walked = diary
            walked.history.walks = [Walk(id: "walk", day: on(6), minutes: minutes)]
            #expect(walked.pick().missedDay == missed)
        }

        diary.go(to: on(1, week: 1))
        let pick = diary.pick()
        #expect(pick.missedDay == open)
        #expect(pick.week[on(2, week: 1)]?.workouts.count == 1)
        #expect(pick.week[on(4, week: 1)]?.workouts.isEmpty == true, "I can't")

        // Kept as a rest day with one tap.
        diary.past.keptRest = [on(2, week: 1)]
        #expect(diary.pick().missedDay?.isOpen == false)
        #expect(diary.pick().week[on(2, week: 1)]?.workouts.isEmpty == true)

        asPlanned.go(to: on(1, week: 1))
        #expect(asPlanned.pick().missedDay == nil)
        #expect(asPlanned.pick().week[on(2, week: 1)]?.workouts.isEmpty == true)
    }

    /// 95 minutes each evening, for as long as the app looks back: the week still has all its runs and lifts.
    @Test func aLongWalkEveryDayTakesNothingFromTheWeek() {
        var diary = runner()
        let start = diary.day
        for ago in 1...80 {
            diary.history.walks.append(Walk(id: "before \(ago)", day: start.adding(days: -ago), minutes: 95))
        }
        for week in 1...3 {
            var done: [WorkoutKind] = []
            for _ in 1...7 {
                let (day, pick) = (diary.day, diary.pick())
                if pick.pick.kind.isTraining { done.append(pick.pick.kind) }
                diary.end(pick, isDone: true)
                diary.history.walks.append(Walk(id: "walk \(day)", day: day, minutes: 95))
            }
            #expect(done.count(where: \.isRun) == 3 && done.contains(.long), "week \(week): \(done)")
            #expect(done.count { $0 == .lift } == 2, "week \(week): \(done)")
        }
    }

    @Test func aDayThatNobodyKnowsIsNoRest() {
        var diary = runner()
        diary.go(to: on(1, week: 1), missing: [on(6)])
        #expect(diary.pick(knownThrough: on(5)).missedDay == nil)
        #expect(diary.pick().missedDay != nil)
        // The workout comes in later.
        diary.add(.easy, km: 5, minutes: 30, on: on(6))
        #expect(diary.pick().missedDay == nil)
        #expect(diary.pick().week[on(2, week: 1)]?.workouts.isEmpty == true)
    }

    @Test func keepMyDaysMovesNothing() throws {
        var diary = runner(canMove: false)
        diary.config.plan.maxTrainDays = 6
        diary.go(to: on(7, week: 1), missing: [on(6, week: 1)])
        let first = try #require(diary.first).week.days.map(\.main.kind)
        #expect(diary.pick().week.days.last?.main.kind == first.last)
        diary.go(to: on(1, week: 2))
        let next = diary.pick()
        #expect(next.missedDay == nil)
        #expect(next.week.days.map(\.main.kind) == first, "The same weekdays")

        // On the usual rest day the missed one is there as an extra, and the pick is still rest.
        diary.go(to: on(2, week: 2))
        let rest = diary.pick()
        #expect(rest.pick.kind == .rest)
        let extra = try #require(rest.missedDay?.extra)
        #expect(rest.alternatives.first?.choice == extra)
        #expect(rest.week.days.suffix(5).map(\.main.kind) == first.suffix(5))
    }

    /// One that is done early takes the place of the next one of its kind, and only of that one, also on the days
    /// after it.
    @Test func oneDoneEarlyCostsOnlyTheNextOne() throws {
        var diary = Diary(from: monday) {
            $0.mix = Mix(lift: 3)
            $0.freeDays = [2, 4, 6].map { PlanConfig.FreeDay(weekday: $0) }
            ($0.restDays, $0.daysCanMove) = ([1], false)
        }
        func lifts(_ pick: Recommendation) -> [LocalDate] {
            pick.week.days.filter { $0.day > diary.day && $0.workouts.contains { $0.kind == .lift } }
                .map(\.day)
        }
        try #require(lifts(diary.pick()) == [on(2), on(4), on(6)])
        let lift = Choice(.lift)
        diary.end(diary.pick(lift), choice: lift, isDone: true)
        diary.go(to: on(3))
        #expect(lifts(diary.pick()) == [on(4), on(6)])
        diary.go(to: on(5))
        #expect(lifts(diary.pick()) == [on(6)])
        #expect(diary.workouts.count == 2, "Monday and Thursday")
    }
}

/// A lift that was missed isn't lost while a day that suits it stays empty.
@Suite struct MissedLifts {
    /// What today and the days after it are for.
    private func ahead(_ diary: Diary) -> [WorkoutKind] {
        let pick = diary.pick()
        return pick.week.days.filter { $0.day >= pick.day }.map(\.main.kind)
    }

    /// The long run is on Sunday. Wednesday and Saturday are usual rest days.
    private func runner(free: [Int], easy: Int) -> Diary {
        Diary(from: monday) {
            ($0.mix.easy, $0.mix.lift) = (easy, 1)
            $0.freeDays = free.map { PlanConfig.FreeDay(weekday: $0) }
            $0.restDays = [3, 6]
            $0.usualDays = [.lift: [4]]
        }
    }

    /// Thursday's lift was missed, so Saturday opens. That is no reason for the long run to leave Sunday: the lift
    /// couldn't be on Friday then, and Sunday would stay empty.
    @Test func theLongRunStaysOnItsDay() {
        var diary = runner(free: [1, 2, 4, 5, 7], easy: 2)
        diary.go(to: on(4))
        #expect(ahead(diary) == [.lift, .easy, .rest, .long])
        diary.go(to: on(5), missing: [on(4)])
        #expect(ahead(diary) == [.lift, .easy, .long])
    }

    /// Nobody can train on Friday, and the day before the long run is no day for a lift. So that run takes Saturday,
    /// and the lift has its Sunday.
    @Test func theLongRunMakesRoom() {
        var diary = runner(free: [1, 2, 4, 7], easy: 1)
        diary.go(to: on(4))
        #expect(ahead(diary) == [.lift, .rest, .rest, .long])
        diary.go(to: on(5), missing: [on(4)])
        #expect(ahead(diary) == [.rest, .long, .lift])
    }

    /// Monday's lift was missed. Tuesday and Thursday are too close for two, so Thursday has the easy run and Friday
    /// the lift.
    @Test func aMissedLiftTradesPlacesWithAnEasyRun() {
        var diary = Diary(from: monday) {
            $0.mix = Mix(easy: 2, lift: 2)
            $0.freeDays = [1, 2, 4, 5].map { PlanConfig.FreeDay(weekday: $0) }
        }
        #expect(ahead(diary) == [.lift, .easy, .rest, .lift, .easy, .rest, .rest])
        diary.go(to: on(2), missing: [on(1)])
        #expect(ahead(diary) == [.lift, .rest, .easy, .lift, .rest, .rest])
    }

    /// Last week's Sunday opens this Thursday, and the lift goes there. It is still there on Tuesday morning, when the
    /// day it would have had without that is over.
    @Test func theLiftOnAnOpenedRestDayStays() {
        var diary = Diary(from: monday) {
            $0.mix = Mix(easy: 1, lift: 2)
            $0.freeDays = [1, 2, 7].map { PlanConfig.FreeDay(weekday: $0) }
            $0.restDays = [4, 5]
        }
        diary.go(to: on(1, week: 1), missing: [on(1), on(7)])
        #expect(ahead(diary) == [.lift, .easy, .rest, .lift, .rest, .rest, .rest])
        diary.go(to: on(2, week: 1))
        #expect(ahead(diary) == [.easy, .rest, .lift, .rest, .rest, .rest])
    }

    /// Tuesday's run was missed, and there was a ride instead of Friday's lift. That one moves like a missed one, so it
    /// takes the place of Sunday's easy run.
    @Test func somethingElseOnItsDayDoesNotCostTheLift() {
        var diary = Diary(from: monday) {
            $0.mix = Mix(easy: 2, lift: 1)
            $0.freeDays = [2, 5, 7].map { PlanConfig.FreeDay(weekday: $0) }
            $0.usualDays = [.lift: [5]]
        }
        diary.go(to: on(5), missing: [on(2)])
        #expect(ahead(diary) == [.lift, .rest, .easy])
        diary.add(.ride, on: on(5))
        #expect(ahead(diary).last == .lift)
    }

    /// Every day left has a hard run. Only after two whole weeks without a lift does one of them give way.
    @Test(arguments: [false, true]) func theFirstLiftInTwoWeeksComesFirst(isOverdue: Bool) {
        var diary = Diary(from: monday) {
            $0.mix = Mix(long: 1, quality: 1, easy: 0, lift: 1)
            $0.freeDays = [1, 3, 5].map { PlanConfig.FreeDay(weekday: $0) }
            $0.usualDays = [.lift: [1]]
        }
        if isOverdue { diary.history.lifts.removeAll { $0.day >= monday.adding(days: -14) } }
        #expect(ahead(diary) == [.lift, .rest, .quality, .rest, .long, .rest, .rest])
        diary.go(to: on(2), missing: [monday])
        #expect(ahead(diary) == [.rest, isOverdue ? .lift : .quality, .rest, .long, .rest, .rest])
        // The app names the run that gave way, until the user moves something by hand.
        let run = WorkoutChange(kind: .quality, from: on(3))
        #expect(diary.pick().madeRoom == (isOverdue ? run : nil))
        diary.go(to: on(3))
        #expect(diary.pick().madeRoom == (isOverdue ? run : nil))
        diary.week?.moves = [WeekMove(.long, from: on(5), to: on(6))]
        #expect(diary.pick().madeRoom == nil)
    }

    /// A day that nobody has read may have had one.
    @Test func anUnknownDayIsNoDayWithoutALift() {
        var diary = Diary(from: monday) { $0.mix = Mix(easy: 3, lift: 2) }
        diary.history.lifts = []
        #expect(diary.log.hadNoLift(inTheTwoWeeksBefore: on(3)))
        diary.history.from = on(1, week: -2).adding(days: 1)
        #expect(!diary.log.hadNoLift(inTheTwoWeeksBefore: on(3)))
    }
}

/// "Not today" on a lift is the same as simply missing it: every morning after it has the same week. And right after
/// the tap no lift is gone that the next morning has.
@Test(arguments: 1...40)
func notTodayOnALiftIsLikeMissingIt(seed: Int) throws {
    var random = SeededRandom(seed)
    var diary = Diary(from: monday) { plan in
        plan.mix = Mix(
            long: random.int(0...1), quality: random.int(0...1), easy: random.int(1...3),
            ride: random.pick([0, 0, 1]), lift: random.int(1...3))
        let days = (1...7).map { _ in random.pick([0, 0, 0, 0, 1, 2]) }
        plan.freeDays = days.enumerated().filter { $0.element == 0 }.map {
            PlanConfig.FreeDay(weekday: $0.offset + 1)
        }
        plan.restDays = days.enumerated().filter { $0.element == 1 }.map { $0.offset + 1 }
        plan.maxTrainDays = random.int(4...6)
        plan.daysCanMove = random.chance(0.8)
    }
    diary.trainsLegs = random.chance(0.5)
    func lifts(_ pick: Recommendation, after day: LocalDate) -> Int {
        pick.week.days.filter { $0.day > day }.flatMap(\.workouts).count { $0.kind == .lift }
    }
    while diary.day < monday.adding(days: 7) {
        let (day, pick) = (diary.day, diary.pick())
        if pick.pick.kind == .lift {
            var (missed, notToday) = (diary, diary)
            missed.end(pick, isDone: false)
            notToday.open(pick)
            let tapped = notToday.pick(.notToday)
            notToday.end(tapped, choice: .notToday, isDone: false)
            // A usual rest day opens only once the day is over.
            if day.weekday < 7, diary.config.plan.restDays.isEmpty {
                #expect(lifts(tapped, after: day) == lifts(missed.pick(), after: day), "\(day)")
            }
            while missed.day < monday.adding(days: 14) {
                let (one, other) = (missed.pick(), notToday.pick())
                try #require(one.week == other.week, "Not on \(day), seen on \(missed.day)")
                missed.end(one, isDone: true)
                notToday.end(other, isDone: true)
            }
        }
        diary.end(pick, isDone: true)
    }
}
