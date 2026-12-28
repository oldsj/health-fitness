import Foundation
import Testing

@testable import Core

/// Many invented training logs, each with the single workouts it was made of. The Rust rules in `core/` have to
/// make the same one. `make core-rust` runs this and then compares them.
@Test(.enabled(if: RustCases.folder != nil))
func writeLogCasesForRust() throws {
    try RustCases.write((0..<1_500).map(LogCase.init), to: "logs")
}

private struct LogCase: Encodable {
    struct Running: Encodable {
        let day: LocalDate
        let before: RunningBefore
        let `break`: DayLog.RunBreak?
    }

    let seed: Int
    let training: TrainingConfig
    let sessions: RandomTraining
    /// Read later, some of it for the second time.
    let more: RandomTraining
    let from: LocalDate?
    let through: LocalDate
    let statedLongestKm: Double?
    let first: DayLog
    let log: DayLog
    let running: [Running]

    init(seed: Int) {
        var random = SeededRandom(seed &+ 3_000_000)
        var config = TrainingConfig()
        if random.chance(0.4) { config.change(&random) }
        let today = LocalDate("2026-03-05")!
        var all = RandomTraining(&random, config, today: today)
        more = all.split(&random)
        let (from, through) = all.known(&random)
        let stated = random.pick([nil, nil, 0, 4, 12.5])
        var log = DayLog(
            runs: all.runs, lifts: all.lifts, rides: all.rides, walks: all.walks, others: all.others,
            from: from,
            through: through, statedLongestKm: stated, config: config)
        first = log
        log.add(
            runs: more.runs, lifts: more.lifts, rides: more.rides, walks: more.walks, others: more.others,
            config: config)
        self.log = log
        running = [0, random.int(-20...0), random.int(-40...3), random.pick([-1, -6, -7, -13])].map {
            let day = today.adding(days: $0)
            return Running(
                day: day, before: log.runningBefore(day, config: config),
                break: log.runBreak(on: day, config: config))
        }
        (self.seed, training, sessions) = (seed, config, all)
        (self.from, self.through, statedLongestKm) = (from, through, stated)
    }
}

/// Invented workouts of every sort from the 90 days up to `today`, which is day 0.
struct RandomTraining: Encodable {
    let today: LocalDate
    var runs: [Run] = []
    var lifts: [Lift] = []
    var rides: [Ride] = []
    var walks: [Walk] = []
    var others: [OtherWorkout] = []

    func day(_ number: Int) -> LocalDate { today.adding(days: number) }

    init(_ random: inout SeededRandom, _ config: TrainingConfig, today: LocalDate) {
        self.today = today
        let often = random.pick([0.15, 0.4, 0.7, 0.95])
        let runs = random.pick([0, 0.3, 0.6, 1])
        // Some never say how it was or what it was for.
        let says = random.pick([0, 0.5, 0.9])
        let usualKm = Double(random.int(3...14))
        for number in -89...0 where random.chance(often) {
            if random.chance(runs) {
                addRun(number, "run\(number)", usualKm, says, &random, config)
                // The first long run after a while can be hours after another one.
                if random.chance(0.08) { addRun(number, "again\(number)", usualKm, says, &random, config) }
            }
            if random.chance(0.5) { addOther(number, says, &random) }
        }
        breaks(&random, config)
        edges(&random, config)
    }

    /// What anyone knows of it: usually all, and often just enough or one day short of what a rule needs.
    func known(_ random: inout SeededRandom) -> (from: LocalDate?, through: LocalDate) {
        let from = random.pick([
            -89, -89, -89, -60, -30, -29, -28, -27, -26, -14, -13, -12, -7, -6, -5, random.int(-40...0), nil,
        ])
        let through = random.pick([0, 0, 0, 0, -1, -2, random.int(-9...0)])
        return (from.map(day), max(day(through), from.map(day) ?? day(through)))
    }

    private static func effort(_ says: Double, _ random: inout SeededRandom) -> Effort? {
        guard random.chance(says) else { return nil }
        return Effort(random.pick([1, 2, 3, 3.5, 4, 6, 6.5, 7, 8, 10]), by: random.pick([.user, .apple]))
    }

    private mutating func addRun(
        _ number: Int, _ id: String, _ usualKm: Double, _ says: Double, _ random: inout SeededRandom,
        _ config: TrainingConfig
    ) {
        let start = Date(
            timeIntervalSinceReferenceDate: 800_000_000 + Double(number) * 86_400
                + Double(random.int(0...86_399)))
        func km(_ random: inout SeededRandom) -> Double {
            let km = usualKm * Double(random.int(20...130)) / 100 * (random.chance(0.05) ? 2 : 1)
            return random.chance(0.05) ? 0 : (km * 100).rounded() / 100
        }
        func kind(_ random: inout SeededRandom) -> RunKind? {
            random.chance(max(0.2, says))
                ? random.pick([.easy, .easy, .easy, .long, .quality, random.pick([.race, .easy])]) : nil
        }
        var run = Run(
            id: id, day: day(number), start: start, minutes: Double(random.int(10...120)),
            km: km(&random),
            kind: kind(&random), mayBeRace: random.pick([nil, nil, nil, true, false]),
            effort: Self.effort(says, &random))
        // Too short for a day, or just not, and one whose length nobody knows.
        if random.chance(0.1) {
            let counts = config.countsFromMinutes
            run.minutes = random.pick([0, 5, counts - 1, counts, counts + 1])
        }
        // As fast as anyone can run, or in a car. A saved one can still say so.
        if random.chance(0.05) {
            run.km = (run.minutes / random.pick([2.4, 2.5, 2.6]) * 100).rounded() / 100
        }
        runs.append(run)
        guard random.chance(0.12) else { return }
        // A second part, or the same run from another device. Just close enough to be one, and just not.
        let join = config.joinRunsWithinMinutes
        let gap = random.pick([0, 1, join - 1, join, join + 1, -run.minutes / 2, -run.minutes, 200])
        run.id += "b"
        run.start.addTimeInterval((run.minutes + gap) * 60)
        run.minutes = random.pick([run.minutes, run.minutes, Double(random.int(5...60))])
        run.km = random.pick([run.km, km(&random)])
        run.kind = kind(&random)
        run.mayBeRace = random.pick([nil, true, false])
        run.effort = Self.effort(says, &random)
        runs.append(run)
        if random.chance(0.3) {
            run.id += "c"
            run.start.addTimeInterval(run.minutes * 60 + 300)
            runs.append(run)
        }
    }

    private mutating func addOther(_ number: Int, _ says: Double, _ random: inout SeededRandom) {
        let day = self.day(number)
        let minutes = Double(random.pick([5, 10, 14, 15, 16, 30, 45, 59, 60, 61, 90, 91, 180]))
        let effort = Self.effort(says, &random)
        switch random.int(0...7) {
        case 0...3:
            lifts.append(
                Lift(
                    id: "lift\(number)", day: day, minutes: random.pick([nil, 10, 19, 20, 21, 60, 180]),
                    sets: random.pick([nil, nil, 0, 1, 6, 12, 13, 25]), effort: effort,
                    legs: random.pick([.unknown, .none, .trained, .hardSets(random.int(0...8))]),
                    isFromOtherApp: random.chance(0.4)))
        case 4...5:
            rides.append(
                Ride(
                    id: "ride\(number)", day: day, minutes: minutes, effort: effort,
                    isPlanned: random.chance(0.4)))
        case 6:
            walks.append(
                Walk(
                    id: "walk\(number)", day: day, minutes: minutes, effort: effort,
                    isPlanned: random.chance(0.3)))
        default:
            others.append(OtherWorkout(id: "other\(number)", day: day, minutes: minutes, effort: effort))
        }
    }

    /// Time off that is just long enough for one of the rules or just not, and up to today or a few days back.
    private mutating func breaks(_ random: inout SeededRandom, _ config: TrainingConfig) {
        guard random.chance(0.5) else { return }
        let days = random.pick(config.breaks.map(\.daysOff) + [28, 7]) + random.int(-1...1)
        let last = random.pick([0, 0, -1, -2, -5, -6, -7, -8, -14, -20])
        runs.removeAll { (last - days..<last).contains($0.day.days(since: today)) }
        guard random.chance(0.6) else { return }
        // The run before and the one after it.
        for number in [last - days - 1, last] where number >= -89 && number <= 0 && random.chance(0.8) {
            let start = Date(timeIntervalSinceReferenceDate: 800_000_000 + Double(number) * 86_400)
            runs.append(
                Run(id: "back\(number)", day: day(number), start: start, minutes: 30, km: 5, kind: .easy)
            )
        }
    }

    /// Long runs, races and days in a row that end just when a rule does, or one day before or after it.
    private mutating func edges(_ random: inout SeededRandom, _ config: TrainingConfig) {
        func run(_ id: String, _ number: Int, _ km: Double, _ kind: RunKind?) -> Run {
            Run(
                id: id, day: day(number),
                start: Date(timeIntervalSinceReferenceDate: 800_050_000 + Double(number) * 86_400),
                minutes: km * 6, km: km, kind: kind)
        }
        if random.chance(0.3) {
            let most = runs.map(\.km).max() ?? 5
            runs.append(run("far", -random.pick([0, 1, 5, 6, 7, 8, 28, 29, 30]), most * 1.2, .easy))
        }
        if random.chance(0.25), let race = config.races.randomElement(using: &random) {
            let days = random.pick([race.restDays, race.easyUntilDay]) + random.int(-1...1)
            // The distance itself, 5% over, and more than that.
            let km = race.km * random.pick([0.99, 1, 1.05, 1.06])
            runs.append(run("race", -max(0, days), km, random.pick([.race, .race, nil])))
        }
        // A walk just long enough to be training or just not, that the user or only Apple called hard.
        if random.chance(0.25) {
            let minutes = config.longWalkMinutes + random.pick([-10, 0, 1])
            let effort = Effort(config.hardEffort, by: random.pick([.user, .apple]))
            walks.append(Walk(id: "hike", day: day(-random.int(0...3)), minutes: minutes, effort: effort))
        }
        if random.chance(0.25) {
            let row = config.maxDaysInRow + random.int(-1...1)
            for ago in 0..<max(1, row) where random.chance(0.98) {
                lifts.append(Lift(id: "row\(ago)", day: day(-1 - ago), minutes: 45, sets: 8, legs: .none))
            }
            let before = day(-1 - row)
            runs.removeAll { $0.day == before }
            lifts.removeAll { $0.day == before }
            rides.removeAll { $0.day == before }
            others.removeAll { $0.day == before }
        }
    }

    /// Takes out some of it, mostly the last days, and leaves a few in both.
    mutating func split(_ random: inout SeededRandom) -> RandomTraining {
        var more = self
        let first = random.pick([0, -1, -3, -10, -40])
        let start = day(first)
        func isLater(_ day: LocalDate) -> Bool { day >= start }
        let both = random.pick([0, 0.5])
        runs.removeAll { isLater($0.day) && !random.chance(both) }
        lifts.removeAll { isLater($0.day) && !random.chance(both) }
        rides.removeAll { isLater($0.day) && !random.chance(both) }
        walks.removeAll { isLater($0.day) && !random.chance(both) }
        others.removeAll { isLater($0.day) && !random.chance(both) }
        more.runs.removeAll { !isLater($0.day) }
        more.lifts.removeAll { !isLater($0.day) }
        more.rides.removeAll { !isLater($0.day) }
        more.walks.removeAll { !isLater($0.day) }
        more.others.removeAll { !isLater($0.day) }
        return more
    }
}

extension TrainingConfig {
    /// Other numbers for all that a log and its limits use. Not all of them are ones that the app would accept.
    mutating func change(_ random: inout SeededRandom) {
        func share(_ random: inout SeededRandom) -> Double { Double(random.int(1...19)) / 20 }
        runStep = share(&random)
        runStepRiskAccepted = share(&random)
        runCapFloorKm = Double(random.int(2...5)) + share(&random)
        raceAsksAbove = 1 + share(&random)
        raceAsksFromKm = Double(random.int(2...9))
        minUsualWeekKm = Double(random.int(0...12))
        joinRunsWithinMinutes = Double(random.int(5...30))
        acwrHigh = 1 + share(&random)
        acwrMinUsualKm = Double(random.int(1...20))
        loadMinUsual = Double(random.int(10...600))
        maxDaysInRow = random.int(1...7)
        restRideMaxMinutes = Double(random.pick([14, 30, 45, 60, 90]))
        longWalkMinutes = Double(random.pick([30, 60, 90, 120]))
        easyEffort = random.pick([2, 3, 4])
        longEffort = random.pick([3, 4, 5])
        qualityEffort = random.pick([6, 7, 8])
        liftEffort = random.pick([4, 5, 6])
        otherEffort = random.pick([4, 5, 6])
        hardEffort = random.pick([6, 7, 8])
        heavyLegSets = random.int(1...6)
        minutesPerSet = Double(random.int(4...9)) / 2
        unknownLiftSets = random.int(5...25)
        liftMaxMinutes = Double(random.int(20...80))
        otherAppLiftMinutes = Double(random.pick([10, 20, 30]))
        countsFromMinutes = Double(random.pick([10, 15, 30]))
        startRunsPerWeek = random.int(1...4)
        let shortest = random.int(5...12)
        breaks = [
            .init(daysOff: shortest, share: share(&random), isRunWalk: random.chance(0.2)),
            .init(daysOff: 2 * shortest, share: share(&random), isRunWalk: random.chance(0.5)),
        ]
        var days = 0
        races = [5, 10, 21.1, 42.2].map { km in
            days += random.int(0...3)
            return RaceRecovery(km: km, restDays: days, easyUntilDay: days + random.int(0...12))
        }
    }
}
