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

    /// Hikes, strolls and jogs that nobody planned, on top of the rest. The week has walks too, mostly long ones.
    mutating func addWalksAndJogs(seed: Int) {
        var random = SeededRandom(seed + 2_000)
        (config.plan.mix.walk, config.plan.walkMinutes) = (random.int(1...4), random.pick([30, 120, 120]))
        for number in -60...day.days(since: RandomHistory.opened) where random.chance(0.2) {
            let day = RandomHistory.day(number)
            let effort = random.pick([nil, 2, 5, 8]).map { Effort($0) }
            if random.chance(0.5) {
                history.walks.append(
                    Walk(id: "walk\(number)", day: day, minutes: random.pick([10, 40, 150]), effort: effort))
            } else {
                history.runs.append(
                    Run(
                        id: "jog\(number)", day: day, start: RandomHistory.moment(number, 20), minutes: 12,
                        km: 2, effort: effort))
            }
        }
    }

    var today: Today {
        var today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
        today.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(feel, at: RandomHistory.start))]
        return today
    }
}

/// The same people with a watch: nights that are good, bad, partial, too few or missing, a day off now and then,
/// and sometimes a warning sign or an illness that is over. Some have runs without a distance, lifts with their sets or
/// without any length, or days that haven't synced.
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

        var unknown = SeededRandom(seed + 90_000)
        Self.hide(from: &person, &today, &unknown)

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

    /// Someone with five steady weeks behind them and a good night, some way into the next week. A level has most to
    /// add on such a day.
    init(steady seed: Int, hidesSome: Bool = true) {
        var random = SeededRandom(seed + 200_000)
        var person = RandomPerson(seed: seed)
        person.feel = .fine
        let day = RandomHistory.opened.adding(days: random.int(0...6))
        person.day = day
        var plan = PlanConfig()
        plan.mix = Mix(
            long: 1, quality: random.int(0...1), easy: random.int(1...2), ride: random.pick([0, 0, 1]),
            lift: 2,
            walk: 0)
        plan.restDays = [random.int(1...3), random.int(4...7)]
        plan.freeDays = (1...7).filter { !plan.restDays.contains($0) }.map {
            PlanConfig.FreeDay(weekday: $0, minutes: random.pick([nil, nil, 90]))
        }
        plan.daysCanMove = random.chance(0.8)
        plan.restActivity = random.pick([.nothing, .nothing, .walk, .ride])
        plan.liked = random.pick([[], [.runs], [.runs], [.rides], [.walks]])
        plan.onlyNeeded = random.pick([[], [], [.lifts]])
        person.config.plan = plan

        var history = History(from: day.adding(days: -60), through: day, timeZone: "UTC")
        let usualKm = Double(random.int(5...12))
        let kinds: [RunKind] = [.long] + (plan.mix.quality > 0 ? [.quality] : []) + [.easy, .easy]
        let free = plan.freeDays.map(\.weekday)
        for number in -45...0 {
            let date = day.adding(days: number)
            guard let place = free.firstIndex(of: date.weekday), number < 0 || random.chance(0.4) else {
                continue
            }
            let at = Date(timeIntervalSinceReferenceDate: 800_000_000 + Double(number) * 86_400)
            if place % 2 == 1 {
                history.lifts.append(
                    Lift(
                        id: "lift\(number)", day: date, minutes: 60, sets: random.int(6...16),
                        legs: .hardSets(random.int(0...8))))
            } else if number < 0 {
                let kind = kinds[place / 2 % kinds.count]
                let km = usualKm * (kind == .long ? 1.6 : 1) * Double(random.int(9...11)) / 10
                history.runs.append(
                    Run(id: "run\(number)", day: date, start: at, minutes: km * 6, km: km, kind: kind))
            }
        }
        // Sometimes more than usual was done in the last days.
        if random.chance(0.5) {
            let number = -random.int(1...6)
            let (date, minutes) = (day.adding(days: number), Double(random.int(3...10) * 20))
            if random.chance(0.5) {
                history.rides.append(Ride(id: "far", day: date, minutes: minutes))
            } else {
                let at = Date(timeIntervalSinceReferenceDate: 800_030_000 + Double(number) * 86_400)
                history.runs.append(
                    Run(id: "far", day: date, start: at, minutes: minutes, km: minutes / 6, kind: .easy))
            }
        }
        person.history = history
        var today = person.today
        var unknown = SeededRandom(seed + 290_000)
        if hidesSome, unknown.chance(0.4) { Self.hide(from: &person, &today, &unknown) }
        var derived = derive(person.history, config: person.config)
        derived.recovery = Self.recovery(nights: 60)
        today.lastNight = NightValues(
            day: day, hoursAsleep: 7.8, rmssd: exp(4.1), sdnn: nil, sleepingHeartRate: 54)
        (self.person, self.derived, self.today) = (person, derived, today)
    }

    /// Takes away some of what is known: the sets or the length of lifts, the distance of runs, and the last days.
    private static func hide(
        from person: inout RandomPerson, _ today: inout Today, _ unknown: inout SeededRandom
    ) {
        if unknown.chance(0.4) {
            for index in person.history.lifts.indices {
                person.history.lifts[index].sets = unknown.pick([nil, 2, 8, 20])
                person.history.lifts[index].minutes = unknown.pick([nil, 45, 45, 180])
            }
        }
        if unknown.chance(0.3) {
            for index in person.history.runs.indices where unknown.chance(0.15) {
                person.history.runs[index].km = 0
            }
        }
        if unknown.chance(0.15) {
            // The phone's day is older, and this device has seen only some of what was done since.
            let last = person.day.adding(days: -unknown.int(1...3))
            (person.history.through, today.trainingThrough) = (last, nil)
            for run in person.history.runs where run.day > last && unknown.chance(0.5) {
                today.runs.append(run)
            }
            for ride in person.history.rides where ride.day > last && unknown.chance(0.5) {
                today.rides.append(ride)
            }
            person.history.runs.removeAll { $0.day > last }
            person.history.rides.removeAll { $0.day > last }
            person.history.lifts.removeAll { $0.day > last }
            person.history.others?.removeAll { $0.day > last }
        }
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
