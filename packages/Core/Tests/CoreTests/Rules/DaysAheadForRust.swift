import Foundation

@testable import Core

/// The days after one, each with its limits as if what is planned before it had been done. The way that
/// `WeekPlanner.fill` goes from day to day.
struct DaysAhead: Encodable {
    struct Day: Encodable {
        let day: LocalDate
        /// Of a day after the first one. That one has its own.
        let limits: Limits
        let workouts: [PlannedForRust]
        /// The rules of the week that they break.
        var broken: [WeekRule] = []
    }

    var days: [Day] = []
    /// From the first of these days on, with all that was planned.
    var log: DayLog

    /// - Parameter planned: What a day holds, asked with its limits.
    init(
        _ input: DailyInput, _ rules: DailyRules, _ config: Config,
        _ planned: (LocalDate, Limits) -> [Workout]
    ) {
        var targets = WeekTargets(nil, raceDay: input.daysToRace.map(input.day.adding))
        targets.isBestEffort = input.riskAccepted
        let planner = WeekPlanner(
            day: input.day, log: input.log, bounds: Decision.bounds(rules, input.pain, input.log, config),
            startWeek: rules.startWeek, saved: nil, targets: targets, daysOff: [], config: config)
        log = input.log
        var all: [[Workout]] = []
        for number in 0..<10 {
            let date = input.day.adding(days: number)
            log.plan(from: input.day, through: date)
            let limits = number == 0 ? rules.limits : planner.limits(on: date, log, isLaid: true)
            let workouts = planned(date, limits)
            for workout in workouts { log.add(planned: workout, on: date, config: config.training) }
            days.append(Day(day: date, limits: limits, workouts: workouts.map(PlannedForRust.init)))
            all.append(workouts)
        }
        for (index, broken) in Self.broken(all, planner, input).enumerated() { days[index].broken = broken }
        // The days before are the same as in the input, which is in the file already.
        log.forget(before: input.day)
    }

    /// Asked the way that a move is, and a week at a time as the layout has it. What a kind may do on a day is
    /// in the limits already, so here every kind may be on a day that is free.
    private static func broken(
        _ all: [[Workout]], _ planner: WeekPlanner, _ input: DailyInput
    ) -> [[WeekRule]] {
        let config = planner.config
        var log = input.log
        var before = planner.before
        var broken: [[WeekRule]] = []
        while broken.count < all.count {
            let first = input.day.adding(days: broken.count)
            let dates = (0..<7).map(first.adding).filter { $0.weekStart == first.weekStart }
            let workouts = all.dropFirst(broken.count).prefix(dates.count)
            // A cell looks only at its first workout to see whether the day trains.
            let cells = workouts.map { day in
                let kinds = day.map(\.kind).filter { $0 != .rest }
                let sorted = kinds.filter(\.isTraining) + kinds.filter { !$0.isTraining }
                return Cell(sorted.first ?? .rest, sorted.dropFirst().first)
            }
            var races = 0
            let days = zip(dates, cells).map { date, cell in
                let free = config.plan.freeDay(date)
                var day = WeekLayout.Day(date: date)
                day.isFree = free != nil || date == input.day && input.minutesAvailable ?? 0 > 0
                day.allowed = day.isFree ? Set(WorkoutKind.allCases) : []
                day.allowsTwo = free?.allowsTwo == true
                for done in log.days where (0...6).contains(date.days(since: done.day)) {
                    day.runsBefore += done.runs
                }
                // The mix has no races, so the layout doesn't count them.
                day.runsBefore += races
                races += cell.kinds.count { $0 == .race }
                day.qualityBefore = log.qualityInWeek(on: date)
                if date == input.day, let entry = log[date], entry.isTraining || entry.runs > 0 {
                    day.done = planner.before(entry, row: 0)
                }
                return day
            }
            var layout = WeekLayout(
                days: days, maxTrainDays: config.plan.maxTrainDays,
                maxDaysInRow: config.training.maxDaysInRow)
            // All of it, or the runs past what is owed wouldn't count.
            for kind in cells.flatMap(\.kinds) { layout.owed[kind] += 1 }
            layout.before = before
            if first == input.day {
                let earlier = (0..<7).map(first.weekStart.adding).filter { $0 < first }
                layout.trainedDays = earlier.count { log[$0]?.usesTrainingDay == true }
            }
            layout.raceDay = input.daysToRace.map(input.day.adding)
            layout.restDayBetweenRuns = planner.bounds.later.restDayBetweenRuns
            layout.runsPerWeek = planner.bounds.later.runsPerWeek
            layout.qualityPerWeek = planner.bounds.later.qualityPerWeek
            let found = layout.brokenRules(cells)
            broken += cells.indices.map { index in
                Set(found.filter { $0.index == index }.map(\.rule)).sorted { $0.rawValue < $1.rawValue }
            }
            before = layout.before(after: cells)
            for (date, workouts) in zip(dates, workouts) {
                log.plan(from: input.day, through: date)
                for workout in workouts { log.add(planned: workout, on: date, config: config.training) }
            }
        }
        return broken
    }
}

/// How far a hard session goes, with the easy minutes before and after, and what that follows from.
struct SessionForRust: Encodable {
    let best: BestResult?
    let hardRuns: [HardRun]
    /// `nil` as long as only the plan has one.
    let usualPace: Double?
    let isThreshold: Bool
    let sets: [QualitySession.Repeats]
    /// Without a pace of their own it goes by the one of the plan.
    let km: Double

    init(_ random: inout SeededRandom, _ log: DayLog, on day: LocalDate, _ config: PlanConfig) {
        var log = log
        if random.chance(0.8) {
            let km = random.pick([1.5, 1.61, 3, 5, 10, 16.1, 21.1])
            let ago = random.pick([0, 1, 20, 60, 83, 84])
            log.best = BestResult(
                day: day.adding(days: -ago), km: km, seconds: km * Double(random.int(120...600)))
        }
        let runs = (0..<random.int(0...9)).map { number in
            HardRun(
                id: "hard \(number)", day: day.adding(days: -random.int(0...60)), kind: .short,
                result: random.pick([nil, .tooHard, .onTarget, .onTarget, .onTarget, .between]))
        }
        log.add(hardRuns: runs)
        (best, hardRuns) = (log.best, log.hardRuns ?? [])
        var other = config
        other.paceMinutes += 1
        let pace = log.paceMinutes(on: day, config: config)
        usualPace = pace == log.paceMinutes(on: day, config: other) ? pace : nil

        let byDistance = QualitySession([.init(4, .km(1), easySeconds: 90)], effort: 8)
        let session = random.pick([
            .light, .short, .long, .pyramid, .steady(minutes: 15), .threshold(minutes: 10), byDistance,
        ])
        isThreshold = session.kind == .steady || session.kind == .threshold
        sets = session.sets
        km = session.runKm(pace: pace, hardPace: log.hardPace(for: session.kind, on: day))
    }
}

/// What the Rust rules know of a workout: only what a limit is about.
struct PlannedForRust: Encodable {
    struct Run: Encodable {
        let km: Double
        let effort: Int
        let noHills: Bool
        let isRunWalk: Bool
    }
    struct Lift: Encodable {
        let isLight: Bool
        let avoid: [BodyArea]
        let goEasy: [BodyArea]
        let hasLightLegs: Bool
        let mostSets: Int?
    }

    let kind: WorkoutKind
    let minutes: Int?
    let isLight: Bool
    let run: Run?
    let lift: Lift?

    init(_ workout: Workout) {
        (kind, minutes, isLight) = (workout.kind, workout.minutes, workout.isLight)
        run = workout.run.map {
            Run(km: $0.km, effort: $0.effort, noHills: $0.noHills, isRunWalk: $0.isRunWalk)
        }
        lift = workout.lift.map {
            Lift(
                isLight: $0.mode == .light, avoid: $0.avoid, goEasy: $0.goEasy,
                hasLightLegs: $0.hasLightLegs, mostSets: $0.mostSets)
        }
    }
}
