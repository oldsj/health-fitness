import Foundation
import Testing
import Vectors

@testable import Core

/// Many invented days with what these rules allow on them, the examples of `vectors/days.json` among them. The Rust
/// rules in `core/` have to say the same. `make core-rust` runs this and then compares them.
@Test(.enabled(if: RustCases.folder != nil))
func writeLimitCasesForRust() throws {
    var cases = try dayStories().map { story in
        let inputs = try story.inputs()
        return LimitCase("example \(story.id)", inputs.snapshot.derived, inputs.today, inputs.snapshot.config)
    }
    for seed in 0..<120 {
        let level = TrainingLevel.allCases[seed % 3]
        for (name, day) in [
            ("person", RandomDay(seed: seed) { $0.level = level }),
            ("steady person", RandomDay(steady: seed)),
        ] {
            var config = day.person.config
            config.plan.level = level
            cases.append(LimitCase("\(name) \(seed)", day.derived, day.today, config))
        }
    }
    cases += (0..<1_500).map(LimitCase.init)
    try RustCases.write(cases, to: "limits")
}

private struct LimitCase: Encodable {
    let place: String
    let log: DayLog
    let pain: [PainRecord]
    let wellbeing: [WellbeingDay]
    var questions: [Question] = []

    struct Question: Encodable {
        let training: TrainingConfig
        let pain: PainConfig
        let caution: CautionConfig
        let plan: PlanConfig

        let day: LocalDate
        let hasNewSoreSpot: Bool
        let plannedKm: Double
        let plannedLoad: Double
        let recovery: RecoveryReport?
        let isRaceDay: Bool
        let isDone: Bool
        let riskAccepted: Bool
        let daysToRace: Int?
        let minutesAvailable: Int?
        let minutesNeeded: Int?
        let daysSinceDerived: Int

        let rules: DailyRules
        /// Once the plan knows how long the week is.
        let weekKm: Double
        let leastKm: Double
        let rulesInWeek: DailyRules
        let workouts: [Asked]
        let distances: [Rounded]
        let ahead: DaysAhead
        let session: SessionForRust?

        /// - Parameter planned: What the days from this one on hold, each asked with its limits.
        init(
            _ input: DailyInput, _ config: Config, weekKm: Double, leastKm: Double, _ workouts: [Workout],
            session: SessionForRust? = nil, planned: (LocalDate, Limits) -> [Workout]
        ) {
            (training, pain, caution, plan) = (config.training, config.pain, config.caution, config.plan)
            day = input.day
            hasNewSoreSpot = input.hasNewSoreSpot
            (plannedKm, plannedLoad) = (input.plannedKm, input.plannedLoad)
            recovery = input.recovery
            (isRaceDay, isDone, riskAccepted) = (input.isRaceDay, input.isDone, input.riskAccepted)
            daysToRace = input.daysToRace
            (minutesAvailable, minutesNeeded) = (input.minutesAvailable, input.minutesNeeded)
            daysSinceDerived = input.daysSinceDerived
            rules = DailyRules(input, config: config)
            (self.weekKm, self.leastKm) = (weekKm, leastKm)
            var inWeek = rules
            inWeek.setWeek(km: weekKm, least: leastKm)
            rulesInWeek = inWeek
            self.workouts = workouts.map { Asked($0, inWeek, workouts) }
            distances = [rules.runCapKm, weekKm].flatMap { km in
                [DistanceUnit.km, .miles].flatMap { [Rounded(km, $0, false), Rounded(km, $0, true)] }
            }
            ahead = DaysAhead(input, inWeek, config, planned)
            self.session = session
        }
    }

    struct Rounded: Encodable {
        let km: Double
        let unit: DistanceUnit
        let isGrowing: Bool
        let rounded: Double

        init(_ km: Double, _ unit: DistanceUnit, _ isGrowing: Bool) {
            (self.km, self.unit, self.isGrowing) = (km, unit, isGrowing)
            rounded = unit.roundedDown(km: km, isGrowing: isGrowing)
        }
    }

    /// A workout, and whether it passes the last check. Only what a limit is about.
    struct Asked: Encodable {
        let workout: PlannedForRust
        let isAllowed: Bool
        let isAllowedByHand: Bool
        /// Planned before, and whether this one is longer or harder.
        let earlier: [PastPlan.Workout]
        let isMore: [Bool]

        init(_ workout: Workout, _ rules: DailyRules, _ others: [Workout]) {
            self.workout = PlannedForRust(workout)
            isAllowed = rules.limits.allows(workout)
            isAllowedByHand = rules.byHand.allows(workout, isOptional: true)
            // One of the same kind, or an older one that says nothing.
            earlier =
                others.filter { $0.kind == workout.kind || $0.kind.isRun && workout.kind.isRun }
                .map { PastPlan.Workout(rules.day, $0) } + [PastPlan.Workout(rules.day, workout.kind)]
            isMore = earlier.map(workout.isMore)
        }
    }

    /// The rules of a whole pick, on the day and with the plan that it worked out itself.
    init(_ place: String, _ derived: Derived, _ today: Today, _ config: Config) {
        let decision = Decision(derived, today, config)
        (self.place, log, pain) = (place, decision.log, decision.pain)
        wellbeing = derived.wellbeing.days + today.wellbeing
        // As `Decision` makes it.
        var input = DailyInput(
            day: decision.day, log: log, wellbeing: WellbeingLog(days: wellbeing), pain: pain,
            hasNewSoreSpot: today.hasNewSoreSpot,
            plannedKm: decision.planned.first { $0.kind.isRun }?.run?.km ?? 0)
        input.plannedLoad = decision.planned.reduce(0) { [log] in
            $0 + $1.load(decision.config.training, usualSets: log.usualLiftSets)
        }
        input.recovery = decision.recovery
        input.isDone = decision.isDone
        input.riskAccepted = decision.targets?.isBestEffort == true
        input.daysToRace = decision.targets?.raceDay?.days(since: decision.day)
        input.minutesAvailable = decision.minutes
        input.minutesNeeded = decision.planned.compactMap(\.minutes).max()
        input.daysSinceDerived = decision.age

        let pick = decision.recommendation()
        let workouts =
            [pick.pick] + (pick.optional.map { [$0] } ?? [])
            + (pick.alternatives + pick.somethingElse).map(\.workout)
        let laid = decision.planner.lay(decision.ask)
        func ask(_ input: DailyInput) -> Question {
            Question(
                input, decision.config, weekKm: decision.planner.lengths.shareOfKm,
                leastKm: decision.planner.mix.runs > 0 ? 0 : decision.config.training.runCapFloorKm, workouts,
                planned: { date, _ in laid.days.first { $0.date == date }?.workouts ?? [] })
        }
        let question = ask(input)
        #expect(question.rulesInWeek == decision.normalRules, "\(place)")
        // The days after it are asked the way that the planner does.
        var log = log
        for day in question.ahead.days {
            log.plan(from: input.day, through: day.day)
            if day.day > input.day {
                let limits = decision.planner.limits(on: day.day, log, isLaid: true)
                #expect(day.limits == limits, "\(place) on \(day.day)")
            }
            for workout in laid.days.first(where: { $0.date == day.day })?.workouts ?? [] {
                log.add(planned: workout, on: day.day, config: decision.config.training)
            }
            if day.day == laid.days.last?.date { #expect(log == laid.log, "\(place)") }
        }
        questions.append(question)
        if decision.isRaceDay {
            input.isRaceDay = true
            let question = ask(input)
            #expect(question.rules == decision.raceRules, "\(place)")
            questions.append(question)
        }
    }

    /// Everything at random, and much of it just at a limit.
    init(seed: Int) {
        var random = SeededRandom(seed &+ 4_000_000)
        var config = Config()
        if random.chance(0.4) { config.change(&random) }
        config.plan.level = random.pick(TrainingLevel.allCases)

        let last = random.pick([0, 3, 12, 20, 45])
        let today = RandomHistory.day(last)
        var training = RandomTraining(&random, config.training, today: today)
        var spots: [RandomHistory] = []
        for number in 0..<random.pick([0, 1, 1, 2, 2]) {
            // Often in the same place, or on a bone, which has the most rules.
            let area = random.pick([nil, spots.first?.issue.area, .shin, .foot])
            var spot = RandomHistory(seed: seed &* 2 &+ number &+ 70_000, area: area, days: last...last)
            if random.chance(0.5) {
                spot.loseTrainingData(&random)
                spot.openWithMore(&random)
                spot.correct(&random)
            }
            if number == 0, random.chance(0.6) {
                // What was said is about these.
                (training.runs, training.rides) = (spot.runs, spot.rides)
            }
            if number == 1 { spot.rename("other") }
            spots.append(spot)
        }
        let (from, through) = training.known(&random)
        var log = DayLog(
            runs: training.runs, lifts: training.lifts, rides: training.rides, walks: training.walks,
            others: training.others, from: from, through: through,
            statedLongestKm: random.pick([nil, nil, 0, 4, 12.5]), config: config.training)
        if random.chance(0.05) { log.hasEmptyStart = true }
        for index in spots.indices where random.chance(0.9) {
            spots[index].issue.before = log.runningBefore(RandomHistory.opened, config: config.training)
        }
        if random.chance(0.5) { spots.reverse() }

        // Of its own, so that the days ahead don't change the day itself.
        var later = SeededRandom(seed &+ 9_000_000)
        var week = SeededRandom(seed &+ 12_000_000)
        place = "seed \(seed)"
        self.log = log
        pain = spots.map(\.record)
        wellbeing = Self.wellbeing(&random, today)
        for _ in 0..<2 {
            var config = config
            if random.chance(0.3) { config.plan.level = random.pick(TrainingLevel.allCases) }
            config.plan.maxTrainDays = week.int(3...6)
            config.plan.freeDays = (1...7).filter { _ in week.chance(0.9) }.map {
                PlanConfig.FreeDay(weekday: $0, minutes: nil, allowsTwo: week.chance(0.5))
            }
            let day = random.pick([today, today, today, today.adding(days: random.int(-3...4))])
            var input = DailyInput(
                day: day, log: log, wellbeing: WellbeingLog(days: wellbeing), pain: pain,
                hasNewSoreSpot: random.chance(0.05), plannedKm: random.pick([0, 5, 10, 18.5]))
            input.plannedLoad = random.pick([0, 150, 400])
            input.recovery = Self.recovery(&random, day)
            input.isRaceDay = random.chance(0.1)
            input.isDone = random.chance(0.05)
            input.riskAccepted = random.chance(0.2)
            input.daysToRace = random.pick([nil, nil, random.int(-1...9)])
            input.minutesAvailable = random.pick([nil, 20, 45])
            input.minutesNeeded = random.pick([nil, 44, 45, 46])
            input.daysSinceDerived = random.pick([0, 0, 0, config.plan.derivedMaxDays + random.int(0...1)])
            let limits = DailyRules(input, config: config).limits
            questions.append(
                Question(
                    input, config, weekKm: Double(random.int(0...600)) / 10,
                    leastKm: random.pick([0, config.training.runCapFloorKm]),
                    Self.workouts(&random, limits),
                    session: SessionForRust(&week, log, on: day, config.plan),
                    planned: { Self.planned(&later, $1, config.training) }))
        }
    }

    private static func wellbeing(_ random: inout SeededRandom, _ today: LocalDate) -> [WellbeingDay] {
        func moment(_ day: Int, _ hour: Double = 7) -> Date {
            RandomHistory.start.addingTimeInterval(Double(day) * 86_400 + hour * 3_600)
        }
        func reports(_ day: Int, _ random: inout SeededRandom) -> [Report] {
            (0..<random.int(1...2)).map { number in
                let at = moment(day)
                let cleared = random.int(day...max(day, 1))
                let clearing = random.pick([
                    nil, Report.Clearing(.passed, day: today.adding(days: cleared), at: moment(cleared, 9)),
                    Report.Clearing(.doctor, day: today.adding(days: cleared), at: moment(cleared, 9)),
                    // Within the minutes that a mis-tap can be taken back, or not.
                    Report.Clearing(
                        .mistake, day: today.adding(days: day),
                        at: at.addingTimeInterval(random.pick([0, 599, 600, 601, 4_000]))),
                ])
                return Report(at: at, deviceID: ["phone", "watch"][number], cleared: clearing)
            }
        }
        var days: [WellbeingDay] = []
        if random.chance(0.8) {
            let feel = random.pick([Feel.fine, .fine, .fine, .tired, .ill])
            days.append(WellbeingDay(day: today, feel: FeelAnswer(feel, at: moment(0))))
        }
        if random.chance(0.1) {
            // The other device asked at the same moment, or a little later.
            let at = moment(0, random.pick([7, 8]))
            days.append(
                WellbeingDay(day: today, feel: FeelAnswer(random.pick([.fine, .tired, .ill]), at: at)))
        }
        if random.chance(0.12) {
            let day = -random.int(0...6)
            let feel = random.pick([nil, FeelAnswer(.ill, at: moment(day))])
            days.append(
                WellbeingDay(
                    day: today.adding(days: day), feel: feel,
                    ill: random.chance(0.8) ? reports(day, &random) : []))
        }
        if random.chance(0.12) {
            let day = -random.int(0...6)
            let sign = random.pick(EmergencySign.allCases)
            var said = reports(day, &random)
            for index in said.indices where random.chance(0.4) {
                said[index].easyOnlySince = today.adding(days: random.int(day...1))
            }
            days.append(WellbeingDay(day: today.adding(days: day), emergencies: [sign: said]))
            if random.chance(0.3) {
                // The other device may know less.
                days.append(days.last!)
                if random.chance(0.5) { days[days.count - 1].emergencies[sign]?[0].easyOnlySince = nil }
            }
        }
        if random.chance(0.15) {
            // Sick for a few days, not all of them said, and over since then or not yet.
            let last = -random.pick([0, 1, 2, 3, 6, 27, 28, random.int(0...100)])
            let end = last + random.int(0...2)
            let cleared = Report.Clearing(.passed, day: today.adding(days: end), at: moment(end, 9))
            for day in (last - random.int(0...9))...last where random.chance(0.6) {
                let feel = random.pick([nil, Feel.ill, .ill, .ill, .tired, .fine])
                let report = Report(
                    at: moment(day), deviceID: "phone", cleared: random.pick([cleared, cleared, nil]))
                days.append(
                    WellbeingDay(
                        day: today.adding(days: day), feel: feel.map { FeelAnswer($0, at: moment(day)) },
                        ill: random.chance(0.6) ? [report] : []))
            }
        }
        return days
    }

    private static func recovery(_ random: inout SeededRandom, _ day: LocalDate) -> RecoveryReport? {
        guard random.chance(0.9) else { return nil }
        let history = RandomDay.recovery(nights: random.pick([60, 60, 60, 20, 5]))
        // Better or worse than usual, in standard deviations.
        let off = Double(random.int(-25...10)) / 10
        let night = NightValues(
            // Now and then only the one before it is there.
            day: day.adding(days: random.chance(0.1) ? -1 : 0),
            hoursAsleep: random.chance(0.9) ? 7.5 + min(0, off) * 0.6 : nil,
            rmssd: random.chance(0.8) ? exp(4 + off * 0.2) : nil, sdnn: nil,
            sleepingHeartRate: random.chance(0.8) ? 55 - off * 2 : nil)
        return RecoveryReport(
            at: LocalMoment(
                day: random.chance(0.05) ? day.adding(days: -1) : day, hour: random.pick([6, 13])),
            lastNight: night, history: history)
    }

    /// One of each kind, as close to a limit as it gets.
    private static func workouts(_ random: inout SeededRandom, _ limits: Limits) -> [Workout] {
        WorkoutKind.allCases.map { kind in
            let most = limits.maxMinutes ?? 45
            var workout = Workout(kind, title: "", minutes: random.pick([nil, most, most, most + 1]))
            workout.isLight = random.chance(0.5)
            if kind.isRun, random.chance(0.95) {
                let km = limits.maxRunKm ?? 8
                let step = RunDetails.Step(kind: random.pick([.run, .run, .walk]), length: .tap)
                workout.run = RunDetails(
                    km: random.pick([km, km, km, km / 2, km + 1e-7, km + 2e-6, km + 0.5, 0]),
                    blocks: [.init(repeats: 1, steps: [step])], effort: random.int(2...8),
                    noHills: random.chance(0.6))
            }
            if kind == .lift, random.chance(0.95) {
                var day = LiftDay(limits, isLight: random.chance(0.3))
                if random.chance(0.2) { day.avoid = [] }
                if random.chance(0.2) { day.goEasy = [] }
                if random.chance(0.1) { day.mode = .normal }
                workout.lift = day
            }
            return workout
        }
    }

    /// Nothing, one or two of them for a day ahead, with what only counts for the days after it.
    private static func planned(
        _ random: inout SeededRandom, _ limits: Limits, _ config: TrainingConfig
    ) -> [Workout] {
        let all = workouts(&random, limits)
        return (0..<random.pick([0, 1, 1, 1, 2])).map { _ in
            // A race takes the days after it, so not too many.
            var workout = random.pick(all.filter { $0.kind != .race || random.chance(0.2) })
            workout.lift?.hasLightLegs = random.chance(0.2)
            workout.lift?.mostSets = random.pick([nil, nil, 6])
            if workout.kind == .race {
                workout.run?.km = random.pick([3, 5, 5.25, 5.3, 10, 21.1, 42.2, 50])
            }
            if workout.kind == .walk {
                let long = Int(config.longWalkMinutes)
                workout.minutes = random.pick([nil, 30, long, long + 1])
            }
            return workout
        }
    }
}

extension RandomHistory {
    /// The same record as that of another sore spot.
    fileprivate mutating func rename(_ id: String) {
        issue.id = id
        for index in checkIns.indices { checkIns[index].issueID = id }
        for index in visits.indices {
            visits[index].issueID = id
            visits[index].id = id + visits[index].id
            visits[index].replaces = visits[index].replaces.map { id + $0 }
        }
    }
}
