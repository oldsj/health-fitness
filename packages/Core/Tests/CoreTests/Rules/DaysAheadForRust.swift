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
        for number in 0..<10 {
            let date = input.day.adding(days: number)
            log.plan(from: input.day, through: date)
            let limits = number == 0 ? rules.limits : planner.limits(on: date, log, isLaid: true)
            let workouts = planned(date, limits)
            for workout in workouts { log.add(planned: workout, on: date, config: config.training) }
            days.append(Day(day: date, limits: limits, workouts: workouts.map(PlannedForRust.init)))
        }
        // The days before are the same as in the input, which is in the file already.
        log.forget(before: input.day)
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
