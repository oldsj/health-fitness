import Foundation
import Testing

@testable import Core

/// An invented person and their last 60 days, with settings that differ a lot.
private struct RandomPerson {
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
        if random.chance(0.5) { history.pain = [spot.record] }
        if random.chance(0.2) {
            history.targets = WeekTargets(
                random.pick([.finish, .target]), raceDay: day.adding(days: random.int(1...9)), raceKm: 10)
        }
        feel = random.pick([.fine, .fine, .fine, .tired, .ill])
    }

    var today: Today {
        var today = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
        today.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(feel, at: RandomHistory.start))]
        return today
    }
}

/// "Never broken", for random people: the seven rules of the week, only kinds from the mix, and
/// nothing outside today's limits, also when chosen by hand.
@Test(arguments: 1...40)
func neverBroken(seed: Int) throws {
    let person = RandomPerson(seed: seed)
    let config = person.config
    let derived = derive(person.history, config: config)
    let pick = decide(derived, person.today, config: config)
    let days = pick.week.days
    #expect(days.map(\.day) == (0..<7).map { person.day.weekStart.adding(days: $0) })

    var log = derived.log
    var trained = days.count { $0.day < person.day && log[$0.day]?.isTraining == true }
    for day in days where day.day >= person.day {
        log.through = max(log.through, day.day)
        let kinds = [day.main.kind, day.second?.workout.kind].compactMap(\.self).filter { $0 != .rest }
        guard !kinds.isEmpty else { continue }
        let place = "\(day.day), \(kinds)"
        let before = log[day.day.adding(days: -1)]!
        let isHard = kinds.contains { $0.isHardRun }
        let isRace = kinds == [.race]
        for kind in kinds where !isRace {
            #expect(config.plan.mix[kind] > 0 || (kind == .easy && config.plan.mix.runs > 0), "\(place)")
        }
        if isHard, !isRace {
            #expect(!before.hasHardRun, "W1 \(place)")
            let isException =
                day.day > person.day
                && days.first { $0.day == before.day }?.main.lift?.hasLightLegs == true
            #expect(!before.hasHeavyLegs || isException, "W2 \(place)")
        }
        if kinds.contains(.lift) {
            #expect(before.lifts == 0, "W3 \(place)")
            #expect(!kinds.contains(.long), "W4 \(place)")
            if let race = person.history.targets?.raceDay {
                #expect(!(0...2).contains(race.days(since: day.day)), "W6 \(place)")
            }
        }
        if kinds.contains(where: \.isTraining), !isRace, log[day.day]?.isTraining != true {
            #expect(log.daysInRow(through: before.day) < config.training.maxDaysInRow, "W5 \(place)")
            #expect(trained < config.plan.maxTrainDays, "W5 \(place)")
            trained += 1
        }
        if !isRace {
            let free = try #require(config.plan.freeDay(day.day), "W7 \(place)")
            #expect(day.main.minutes ?? 0 <= free.minutes ?? .max, "\(place)")
            #expect(kinds.count == 1 || free.allowsTwo, "\(place)")
        }
        for kind in kinds {
            var entry = TrainingDay(day: day.day)
            entry.isTraining = kind.isTraining
            entry.hasHardRun = kind.isHardRun
            entry.hasHeavyLegs = kind == .lift
            entry.lifts = kind == .lift ? 1 : 0
            log.add(entry)
        }
    }

    // The last check, on what comes out.
    #expect(pick.limits.allows(pick.pick))
    if config.plan.mix.runs == 0, !days.contains(where: { $0.done.contains(where: \.isRun) }),
        person.history.targets == nil
    {
        #expect(!pick.reason.text.contains("run"))
    }
    for kind in WorkoutKind.allCases {
        var today = person.today
        today.choice = Choice(kind, isLight: seed.isMultiple(of: 2))
        let chosen = decide(derived, today, config: config)
        #expect(chosen.limits.allows(chosen.pick, isOptional: chosen.isByHand), "\(kind) by hand")
        #expect(!chosen.isByHand || chosen.pick.kind == kind)
        if kind.isRun, chosen.isByHand, kind != .race {
            let states = chosen.pain.filter { $0.area.affectsRunning }.map(\.state)
            #expect(!states.contains(.stop), "a run by hand in stop")
            #expect(chosen.pick.run?.km ?? .infinity <= max(log.runCapKm(on: person.day), 0))
        }
    }
}

/// Deriving through today, or some days ago with the days since as new events, gives the same pick.
/// Also after the snapshot went to the watch.
@Test(arguments: [3, 4, 7, 8], [1, 5, 9, 14, 23, 31])
func splitGivesTheSamePick(daysOld: Int, seed: Int) throws {
    let person = RandomPerson(seed: seed)
    let (config, day, all) = (person.config, person.day, person.history)
    let then = day.adding(days: -daysOld)
    var old = all
    old.through = then
    old.runs = all.runs.filter { $0.day <= then }
    old.lifts = all.lifts.filter { $0.day <= then }
    old.rides = all.rides.filter { $0.day <= then }
    old.pain = all.pain.filter { $0.issue.openedOn <= then }.map { record in
        PainRecord(
            issue: record.issue, checkIns: record.checkIns.filter { $0.day <= then },
            visits: record.visits.filter { $0.date <= then })
    }
    guard old.pain.count == all.pain.count else { return }

    var today = person.today
    let whole = decide(derive(all, config: config), today, config: config)
    today.runs = all.runs
    today.lifts = all.lifts
    today.rides = all.rides
    today.checkIns = all.pain.flatMap(\.checkIns)
    today.visits = all.pain.flatMap(\.visits)
    let sent = try JSONEncoder().encode(DaySnapshot(derive(old, config: config), config: config))
    let split = try JSONDecoder().decode(DaySnapshot.self, from: sent).decide(today)

    if daysOld <= 7 {
        #expect(split.pick == whole.pick && split.second == whole.second)
        #expect(split.week == whole.week && split.reason == whole.reason && split.limits == whole.limits)
        #expect(daysOld <= 3 ? split.confidence == whole.confidence : true)
    } else {
        // Too old for anything but an easy day.
        #expect(split.confidence == .low && !split.pick.kind.isHardRun)
        #expect(split.rulesFired.contains { $0.rule == .oldData } && split.limits.lift != .normal)
    }
}

/// Four weeks of the Running mix, done as planned, up to the day before `today`, a Friday.
private func steadyRunner(through: LocalDate = today) -> History {
    var history = History(from: today.adding(days: -80), through: through, timeZone: "UTC")
    for week in 0..<8 {
        for (weekday, km, kind) in [(2, 6.0, RunKind.quality), (4, 6, .easy), (7, 10, .long)] {
            let ago = today.weekday - weekday + 7 * week
            if ago > 0 { history.runs.append(run(ago, km, kind)) }
        }
        for weekday in [3, 5] where today.weekday - weekday + 7 * week > 0 {
            history.lifts.append(lift(today.weekday - weekday + 7 * week, .unknown))
        }
    }
    history.runs.removeAll { $0.day > through }
    history.lifts.removeAll { $0.day > through }
    return history
}

private func fine(_ day: LocalDate = today) -> Today {
    var now = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
    now.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(.fine, at: at("2026-02-20 07:00")))]
    return now
}

@Suite struct DailyPick {
    @Test func aMoveSaysWhatElseMovesOrWhatStopsIt() {
        // Friday: the lift is today, the long run on Sunday.
        let derived = derive(steadyRunner(), config: Config())
        let (friday, saturday, sunday) = (today, today.adding(days: 1), today.adding(days: 2))
        let now = decide(derived, fine(), config: Config())
        #expect(now.week.days.suffix(3).map(\.main.kind) == [.lift, .rest, .long])

        guard
            case .stopped(let rule, let text) = check(
                WeekMove(.lift, from: friday, to: saturday), derived, fine(), config: Config())
        else { return #expect(Bool(false), "a lift the day before the long run") }
        #expect(rule == .freshLegs && text.contains("long run") && text.contains("Sunday"))

        // Lift and long run swap places, and the app says so.
        let result = check(WeekMove(.long, from: sunday, to: friday), derived, fine(), config: Config())
        guard case .fits(let week, let also, _) = result else { return #expect(Bool(false), "\(result)") }
        #expect(week[friday]?.main.kind == .long)
        #expect(also == [WorkoutChange(kind: .lift, from: friday, to: sunday)])

        // Saved, it stays there.
        var today = fine()
        let latest = week.days.filter { $0.main.kind != .rest }.map { PlannedWorkout($0.day, $0.main.kind) }
        today.week = SavedWeek(
            start: friday.weekStart, first: latest, latest: latest,
            moves: [WeekMove(.long, from: sunday, to: friday)])
        #expect(decide(derived, today, config: Config()).week == week)
    }

    @Test func twoOnADayAndWhatIsLeftOfThem() {
        var config = Config()
        config.plan.mix = Mix(easy: 3, lift: 3)
        config.plan.freeDays = [1, 3, 5].map { PlanConfig.FreeDay(weekday: $0, allowsTwo: true) }
        var history = steadyRunner(through: today.adding(days: -5))
        history.through = today
        var now = fine()
        let pick = decide(derive(history, config: config), now, config: config)
        #expect(pick.pick.kind == .lift && pick.second?.workout.kind == .easy)
        #expect(pick.week[today]?.second == pick.second)

        // The lift is done: the run is left, and then nothing.
        now.week = SavedWeek(
            start: today.weekStart, first: [],
            latest: [PlannedWorkout(today, .lift), PlannedWorkout(today, .easy)])
        now.lifts = [lift(0, .unknown)]
        let after = decide(derive(history, config: config), now, config: config)
        #expect(after.pick.kind == .easy && !after.isDone)
        now.runs = [run(0, 5)]
        #expect(decide(derive(history, config: config), now, config: config).isDone)
        // What was chosen this morning doesn't come back once it is done.
        now.week = nil
        now.choice = Choice(.easy)
        #expect(decide(derive(history, config: config), now, config: config).isDone)
    }

    @Test func aWalkOrRideOnADayOffIsStillRest() {
        var config = Config()
        config.plan.restActivity = .ride
        config.plan.maxTrainDays = 6
        var history = steadyRunner()
        // An easy ride of 45 minutes on the only day off.
        history.rides = [Ride(id: "ride", day: today.adding(days: -4), minutes: 45)]
        let pick = decide(derive(history, config: config), fine(), config: config)
        #expect(derive(history, config: config).log[today.adding(days: -4)]?.isTraining == false)
        let rest = pick.week.days.filter { $0.day >= today && $0.main.kind == .rest }
        #expect(!rest.isEmpty && rest.allSatisfy { $0.optional?.kind == .ride })
    }

    @Test func aPastMorningNeedsOnlyWhatWasKnown() {
        let history = steadyRunner()
        for ago in 1...30 {
            let day = today.adding(days: -ago)
            let past = history.morning(of: day)
            #expect(past.runs.allSatisfy { $0.day < day } && past.nights == nil)
            let pick = decide(derive(past, config: Config()), fine(day), config: Config())
            #expect(pick.day == day && !pick.missing.contains(.recoveryScore))
            // A steady week comes out as it was.
            if day.weekday == 2 { #expect(pick.pick.kind == .quality) }
        }
    }

    // MARK: Left over from step 2

    @Test func runWalkStart() {
        var config = Config()
        config.plan.mix = Mix(easy: 3, lift: 1)
        var history = History(from: today.adding(days: -80), through: today, timeZone: "UTC")
        func first(_ history: History, on day: LocalDate) -> RunDetails? {
            var today = fine(day)
            today.choice = Choice(.easy)
            return decide(derive(history, config: config), today, config: config).pick.run
        }
        func pattern(_ run: RunDetails?) -> [Int] {
            guard let block = run?.blocks.first else { return [] }
            return [block.repeats]
                + block.steps.map { if case .seconds(let seconds) = $0.length { seconds / 60 } else { 0 } }
        }
        #expect(pattern(first(history, on: today)) == [7, 1, 2])
        // Two runs a week, on Mondays and Wednesdays. The next week begins on a Monday.
        let monday = today.weekStart
        var seen: [[Int]] = []
        for week in 0..<5 {
            let day = monday.adding(days: 7 * week)
            history.through = day
            seen.append(pattern(first(history, on: day)))
            for offset in [0, 2] {
                history.runs.append(run(today.days(since: day) - offset, 2.2, minutes: 21))
            }
        }
        #expect(seen.prefix(4) == [[7, 1, 2], [10, 1, 1], [7, 2, 1], [4, 4, 1]])
        #expect(seen[4] == [1, 0], "easy runs from the fifth week on")
        // A week with one run doesn't count.
        history.runs.removeAll { $0.day == monday.adding(days: 9) }
        history.through = monday.adding(days: 14)
        history.runs.removeAll { $0.day >= monday.adding(days: 14) }
        #expect(pattern(first(history, on: monday.adding(days: 14))) == [10, 1, 1])
    }

    @Test func withoutAUsualWeekThreeFullRunsAreTooMany() {
        // Says the longest run was 8 km. Two runs of that, and the third one is what is left of 13.3.
        var input = DailyInput(day: today, log: log([run(4, 6), run(2, 5)], known: 10, stated: 8))
        input.wellbeing.days = fine().wellbeing
        let left = DailyRules(input).limits.maxRunKm ?? .infinity
        #expect(abs(left - (8 / 0.6 - 11)) < 1e-9)
    }

    @Test func aBoneEdgeAfterALongLayoffStartsFromTheWeekThatWasRun() {
        // 40 km a week, then 5 weeks off, then two weeks back at 6 and 8 km.
        let old = (6...10).flatMap { week in [1, 3, 5].map { run(7 * week + $0, 13.3) } }
        let days = log(old + [run(12, 3), run(9, 3), run(6, 4), run(3, 4)], known: 85)
        let opened = today.adding(days: -8)
        let issue = PainIssue(
            id: "shin", area: .shin, openedOn: opened, signs: [:], tissueAnswer: .yes,
            before: days.runningBefore(opened))
        let checkIns = (1...8).map { day in
            PainCheckIn(
                issueID: "shin", day: opened.adding(days: day), moment: .morning,
                during: PainLevel(1, at: at("2026-02-20 07:00")),
                thisMorning: PainLevel(0, at: at("2026-02-20 07:00")), signsAnswered: true)
        }
        let status = PainRecord(issue: issue, checkIns: checkIns).status(on: today, log: days)
        #expect(status.tissue == .boneEdge && status.limits.maxWeekKm ?? .infinity <= 11.01, "not half of 40")
    }

    @Test func aPhoneThatHasNotSyncedDoesNotMeanRestForever() {
        let history = steadyRunner(through: today.adding(days: -7))
        var now = fine()
        now.trainingThrough = nil
        let pick = decide(derive(history, config: Config()), now, config: Config())
        #expect(!pick.rulesFired.contains { $0.rule == .restDue })
        #expect(!pick.pick.kind.isHardRun, "yesterday may have been a hard day")
    }

    @Test func aShortRunByHandWithASoreSpotThatGotWorse() {
        var history = steadyRunner()
        func chosen(_ kind: WorkoutKind, _ area: BodyArea, _ signs: Set<PainSign>) -> Recommendation {
            history.pain = [
                PainRecord(
                    issue: PainIssue(
                        id: "spot", area: area, openedOn: today,
                        signs: reports(signs, at: at("2026-02-20 06:00")),
                        tissueAnswer: .no, before: derive(history, config: Config()).log.runningBefore(today))
                )
            ]
            var now = fine()
            now.choice = Choice(kind)
            return decide(derive(history, config: Config()), now, config: Config())
        }
        let short = chosen(.easy, .knee, [.swelling])
        #expect(short.isByHand && short.pick.run?.km ?? 9 <= 3 && short.reason.rule == .daily(.gettingWorse))
        #expect(!chosen(.long, .knee, [.swelling]).isByHand)
        #expect(!chosen(.easy, .knee, [.walkingHurts]).isByHand)
        #expect(!chosen(.easy, .foot, [.oneSpotOnBone]).isByHand, "stop")
        #expect(!chosen(.easy, .foot, [.oneSpotOnBone]).somethingElse.contains { $0.choice.kind.isRun })
    }
}
