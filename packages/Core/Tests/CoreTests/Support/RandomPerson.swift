import Foundation

@testable import Core

/// An invented person and their last 60 days, with settings that differ a lot.
struct RandomPerson {
    var config = Config()
    var history: History
    var day: LocalDate
    var feel: Feel

    init(seed: Int) {
        var random = SeededRandom(seed)
        var spot = RandomHistory(seed: seed, days: 8...30)
        day = spot.day
        var plan = config.plan
        repeat {
            plan.mix = Mix(
                long: random.int(0...1), quality: random.int(0...2), easy: random.int(0...4),
                ride: random.pick([0, 0, 1, 3]), lift: random.int(0...3), walk: random.pick([0, 0, 2]))
        } while plan.mix == Mix()
        plan.freeDays = (1...7).filter { _ in random.chance(0.8) }.map {
            PlanConfig.FreeDay(
                weekday: $0, minutes: random.pick([nil, nil, 30]), allowsTwo: random.chance(0.3))
        }
        plan.maxTrainDays = random.int(3...6)
        config.plan = plan

        // Half of them have a sore spot, some have never run.
        if random.chance(0.3) {
            spot.runs = []
            spot.checkIns = []
        }
        history = History(from: RandomHistory.day(-60), through: day, timeZone: "UTC")
        history.runs = spot.runs
        history.lifts = spot.lifts
        history.rides = spot.rides
        var sport = SeededRandom(seed + 1_000)
        if sport.chance(0.4) {
            history.others = (-60...0).filter { _ in sport.chance(0.2) }.map {
                OtherWorkout(
                    id: "other\($0)", day: spot.day.adding(days: $0), minutes: sport.pick([10, 30, 90]),
                    effort: sport.pick([nil, 2, 5, 8]).map { Effort($0) })
            }
        }
        if random.chance(0.5) { history.pain = [spot.record] }
        if random.chance(0.2) {
            history.targets = WeekTargets(
                random.pick([.finish, .target]), raceDay: day.adding(days: random.int(1...9)), raceKm: 10)
        }
        feel = random.pick([.fine, .fine, .fine, .tired, .ill])

        // Some have usual rest days, and a plan of the last two weeks that they didn't always follow.
        guard random.chance(0.6) else { return }
        plan.restDays = (1...7).filter { day in
            !plan.freeDays.contains { $0.weekday == day } && random.chance(0.7)
        }
        plan.daysCanMove = random.chance(0.6)
        config.plan = plan
        let kinds = WorkoutKind.allCases.filter { plan.mix[$0] > 0 }
        func planned(from first: LocalDate, _ count: Int) -> [PlannedWorkout] {
            (0..<count).map { first.adding(days: $0) }
                .filter { plan.freeDay($0) != nil && random.chance(0.7) }
                .map { PlannedWorkout($0, random.pick(kinds)) }
        }
        let week = planned(from: day.weekStart, 7)
        let before = planned(from: day.weekStart.adding(days: -7), 7)
        history.week = SavedWeek(start: day.weekStart, first: week, latest: week)
        history.past = PastPlan(
            workouts: (before + week).filter { $0.day < day }.map { .init($0.day, $0.kind) },
            lastWeek: before)
    }

    var today: Today {
        var today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
        today.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(feel, at: RandomHistory.start))]
        return today
    }
}

/// The same people with a watch: nights that are good, bad, partial, too few or missing, a day off now and then,
/// and sometimes a warning sign or an illness that is over.
struct RandomDay {
    var person: RandomPerson
    var derived: Derived
    var today: Today

    /// - Parameters:
    ///   - isFine: Nothing is sore, they feel fine and the night was a good one. The rest stays as random.
    ///   - change: To the settings, before the history is read with them.
    init(seed: Int, isFine: Bool = false, _ change: (inout PlanConfig) -> Void = { _ in }) {
        var person = RandomPerson(seed: seed)
        if isFine { (person.history.pain, person.feel) = ([], .fine) }
        var random = SeededRandom(seed + 50_000)
        var plan = person.config.plan
        // Usual rest days for most, and often today is one.
        if plan.restDays.isEmpty, random.chance(0.6) {
            plan.freeDays.removeAll { $0.weekday == person.day.weekday }
            plan.restDays = (1...7).filter { day in !plan.freeDays.contains { $0.weekday == day } }
        }
        plan.restActivity = random.pick([.nothing, .walk, .ride])
        change(&plan)
        person.config.plan = plan

        var today = person.today
        if person.feel != .ill { today.wellbeing[0].feel = random.pick([nil, today.wellbeing[0].feel]) }
        if random.chance(0.05) {
            let sign = Report(
                at: RandomHistory.start, deviceID: "phone",
                cleared: random.chance(0.7)
                    ? .init(.doctor, day: person.day.adding(days: -1), at: RandomHistory.start) : nil)
            today.wellbeing.append(
                WellbeingDay(
                    day: person.day.adding(days: -random.int(0...4)), emergencies: [.fainted: [sign]]))
        }
        today.moment = LocalMoment(day: person.day, hour: random.pick([7, 13]))
        if random.chance(0.1) { today.daysOff = [person.day.adding(days: random.int(0...2))] }

        var derived = derive(person.history, config: person.config)
        if random.chance(0.95) {
            let count = random.pick([60, 60, 60, 60, 20, 5])
            derived.recovery = Self.recovery(nights: count)
            // Better or worse than usual, in standard deviations.
            let night = Double(random.int(-25...20)) / 10
            if random.chance(0.85) {
                today.lastNight = NightValues(
                    day: person.day, hoursAsleep: random.chance(0.9) ? 7.5 + min(0, night) * 0.6 : nil,
                    rmssd: random.chance(0.9) ? exp(4 + night * 0.2) : nil, sdnn: nil,
                    sleepingHeartRate: random.chance(0.9) ? 55 - night * 2 : nil)
            }
        }
        if isFine {
            today.wellbeing = person.today.wellbeing
            derived.recovery = Self.recovery(nights: 60)
            today.lastNight = NightValues(
                day: person.day, hoursAsleep: 7.8, rmssd: exp(4.1), sdnn: nil, sleepingHeartRate: 54)
        }
        self.person = person
        self.derived = derived
        self.today = today
    }

    static func recovery(nights: Int) -> RecoveryHistory {
        RecoveryHistory(
            baselines: RecoveryBaselines(
                rmssd: Baseline(mean: 4, sd: 0.2, nights: nights), sdnn: nil,
                heartRate: Baseline(mean: 55, sd: 2, nights: nights),
                sleep: Baseline(mean: 7.5, sd: 0.6, nights: nights)), recentNights: [], recentScores: [])
    }

    func decide() -> Recommendation { Core.decide(derived, today, config: person.config) }
}
