import Foundation
import Testing

@testable import Core

/// Somebody invented who opens the app every morning, with what the app keeps from one day to the next.
private struct Diary {
    var config = Config()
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
        if kind == .lift { history.lifts.append(Lift(id: "lift \(day)", day: day, minutes: 40, legs: .none)) }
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
        past.week = pick.week.days.flatMap { ahead in
            ahead.workouts.map { .init(ahead.day, $0.kind, minutes: $0.minutes, km: $0.run?.km) }
        }
    }

    /// The end of the day: what was planned for it is done, or not.
    mutating func end(_ pick: Recommendation, isDone: Bool) {
        // What "Not today" took off is what the first pick of the day had.
        let was = pick.isByHand && pick.pick.kind == .rest ? self.pick() : pick
        let now = [was.pick, was.second?.workout].compactMap(\.self).filter { $0.kind != .rest }
        let ahead = pick.week.days.filter { $0.day > day }.flatMap { ahead in
            ahead.workouts.map { PlannedWorkout(ahead.day, $0.kind) }
        }
        let plan = now.map { PlannedWorkout(day, $0.kind) } + ahead
        open(pick)
        let before = week?.latest.filter { $0.day < day } ?? []
        week?.latest = before + plan
        past.workouts += now.map { .init(day, $0.kind, minutes: $0.minutes, km: $0.run?.km) }
        for workout in [pick.pick, pick.second?.workout].compactMap(\.self)
        where isDone && workout.kind != .rest {
            workouts.append(workout)
            if let run = workout.run, let kind = workout.kind.runKind {
                add(kind, km: run.km, minutes: Double(workout.minutes ?? 0), on: day)
            } else {
                add(workout.kind, on: day)
            }
        }
        day = day.adding(days: 1)
        history.through = day
        if day.weekday == 1 {
            past.lastWeek = week?.first ?? []
            (week, first, workouts, past.week) = (nil, nil, [], [])
        }
    }

    /// Up to a day, with everything done but what was planned for `missed`.
    mutating func go(to end: LocalDate, missing missed: Set<LocalDate> = []) {
        while day < end { self.end(pick(), isDone: !missed.contains(day)) }
    }
}

extension WeekDay {
    fileprivate var workouts: [Workout] {
        [main, second?.workout].compactMap(\.self).filter { $0.kind != .rest }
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
/// week, use a day that is never free, or bend a rule of the week. With Keep my days nothing moves at all.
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
    let plan = diary.config.plan
    guard !plan.freeDays.isEmpty else { return }
    var missed: [LocalDate] = []
    /// The same week with everything done, and without what was missed last week.
    var twin = diary

    while diary.day < monday.adding(days: 21) {
        let day = diary.day
        let choice: Choice? = random.chance(0.08) ? .notToday : nil
        let feel: Feel = random.chance(0.1) ? .tired : .fine
        let isFirst = diary.week == nil
        if isFirst {
            twin = diary
            twin.past.workouts = []
        }
        let own = diary.pick(feel: feel)
        diary.open(own)
        let pick = isFirst || choice != nil ? diary.pick(choice, feel: feel) : own
        let asPlanned = twin.pick(feel: feel)
        let ahead = pick.week.days.filter { $0.day >= day }

        // Never two rest days for one missed day, and none with Keep my days.
        let open = ahead.filter { plan.isRestDay($0.day) && !$0.workouts.isEmpty }
        #expect(canMove || open.isEmpty, "\(day)")
        #expect(open.count <= missed.count { $0 >= day.adding(days: -PastPlan.days) }, "\(day)")
        expectWeekRules(pick, on: day, diary.log, diary.config)

        // Against the week as it was planned. For the first pick of a week that is the same week without the
        // rest day that last week's missed one opens.
        let planned = isFirst && choice == nil ? asPlanned : diary.first!
        let atFirst = planned.week.days.flatMap(\.workouts)
        let all = twin.workouts + asPlanned.week.days.filter { $0.day >= day }.flatMap(\.workouts)
        if isFirst || !canMove || missed.contains(where: { $0 >= day.weekStart && !plan.isRestDay($0) }) {
            for one in ahead {
                let was = planned.week[one.day]?.workouts.map(\.kind) ?? []
                if was.isEmpty { #expect(one.workouts.count <= (canMove ? 1 : 0), "\(day): \(one.day)") }
                for workout in one.workouts {
                    func stands(_ kind: WorkoutKind) -> Bool {
                        kind == workout.kind || workout.kind == .easy && kind.isHardRun
                    }
                    #expect(was.isEmpty || was.contains(where: stands), "\(day): \(one.day) \(workout.kind)")
                    #expect(
                        (atFirst + all).contains { stands($0.kind) && !workout.isMore(than: $0) },
                        "\(day): \(one.day) \(workout)")
                }
            }
            func km(_ workouts: [Workout]) -> Double { workouts.reduce(0) { $0 + ($1.run?.km ?? 0) } }
            let week = diary.workouts + ahead.flatMap(\.workouts)
            #expect(km(week) <= max(km(atFirst), km(all)) + 1e-6, "\(day)")
            #expect(week.count <= all.count, "\(day)")
        }

        let isDone = choice == nil && random.chance(0.75)
        if !isDone, pick.pick.kind != .rest || !pick.changes.isEmpty { missed.append(day) }
        diary.end(pick, isDone: isDone)
        twin.end(asPlanned, isDone: true)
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
}
