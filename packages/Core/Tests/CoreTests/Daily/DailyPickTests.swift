import Foundation
import Testing

@testable import Core

/// The seven rules of the week, and only kinds from the mix.
func expectWeekRules(
    _ pick: Recommendation, on today: LocalDate, _ log: DayLog, _ config: Config, raceDay: LocalDate? = nil
) {
    let days = pick.week.days
    #expect(days.map(\.day) == (0..<7).map { today.weekStart.adding(days: $0) })

    var log = log
    var trained = days.count { $0.day < today && log[$0.day]?.usesTrainingDay == true }
    for day in days where day.day >= today {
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
                day.day > today
                && days.first { $0.day == before.day }?.main.lift?.hasLightLegs == true
            #expect(!before.hasHeavyLegs || isException, "W2 \(place)")
        }
        if kinds.contains(.lift) {
            let rest = config.plan.liftRestDays
            let isFarEnough = (1...rest).allSatisfy { log[day.day.adding(days: -$0)]?.lifts ?? 0 == 0 }
            #expect(isFarEnough || day.day == today && pick.isByHand, "W3 \(place)")
            #expect(!kinds.contains(.long), "W4 \(place)")
            if let race = raceDay {
                #expect(!(0...2).contains(race.days(since: day.day)), "W6 \(place)")
            }
        }
        if kinds.contains(where: \.isTraining), !isRace, log[day.day]?.usesTrainingDay != true {
            #expect(log.daysInRow(through: before.day) < config.training.maxDaysInRow, "W5 \(place)")
            #expect(trained < config.plan.maxTrainDays, "W5 \(place)")
            trained += 1
        }
        if !isRace {
            // A usual rest day only after a missed day, and by hand when the days stay where they are.
            let free = config.plan.freeDay(day.day)
            let canOpen = config.plan.daysCanMove || pick.isByHand && day.day == today
            #expect(free != nil || config.plan.isRestDay(day.day) && canOpen, "W7 \(place)")
            #expect(day.main.minutes ?? 0 <= free?.minutes ?? .max, "\(place)")
            #expect(kinds.count == 1 || free?.allowsTwo == true, "\(place)")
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
}

/// "Never broken", for random people: the seven rules of the week, only kinds from the mix, and
/// nothing outside today's limits, also when chosen by hand.
@Test(arguments: 1...40, [false, true])
func neverBroken(seed: Int, walksAndJogs: Bool) throws {
    var person = RandomPerson(seed: seed)
    if walksAndJogs { person.addWalksAndJogs(seed: seed) }
    let config = person.config
    let derived = derive(person.history, config: config)
    let pick = decide(derived, person.today, config: config)
    expectWeekRules(pick, on: person.day, derived.log, config, raceDay: person.history.targets?.raceDay)
    let days = pick.week.days
    var log = derived.log
    log.through = max(log.through, person.day)
    if let race = person.history.targets?.raceDay, race > person.day, person.history.past != nil {
        var history = person.history
        (history.week, history.past) = (nil, nil)
        let other = decide(derive(history, config: config), person.today, config: config)
        #expect(
            (pick.week[race]?.main.kind == .race) == (other.week[race]?.main.kind == .race),
            "A missed day keeps the race")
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
            // What the recorder holds the run to is today's limit, never more.
            let most = try #require(chosen.pick.run?.mostKm)
            #expect(chosen.pick.run!.km <= most && most <= chosen.limits.maxRunKm ?? .infinity)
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
        for (weekday, km, kind) in [(3, 6.0, RunKind.quality), (4, 6, .easy), (7, 10, .long)] {
            let ago = today.weekday - weekday + 7 * week
            if ago > 0 { history.runs.append(run(ago, km, kind)) }
        }
        for weekday in [2, 5] where today.weekday - weekday + 7 * week > 0 {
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

    /// The app itself never offers a longer one there.
    @Test func aWalkOnADayOffStaysShort() {
        var config = Config()
        (config.plan.restActivity, config.plan.walkMinutes) = (.walk, 120)
        let pick = decide(derive(steadyRunner(), config: config), fine(), config: config)
        let rest = pick.week.days.filter { $0.day >= today && $0.main.kind == .rest }
        #expect(!rest.isEmpty && rest.allSatisfy { $0.optional?.minutes == 60 })
    }

    /// Today's lift stays, but the run that was chosen by hand is over, and so is the easy day after an emergency.
    @Test func aShortJogEndsOnlyWhatItWasFor() {
        let jog = run(0, 1.5, nil, minutes: 10, effort: Effort(3))
        var history = steadyRunner()
        #expect(pick(history).pick.kind == .lift)
        history.runs.append(jog)
        #expect(pick(history).pick.kind == .lift && !pick(history).isDone)
        #expect(pick(history).week[today]?.done.isEmpty == true)

        var (back, now) = backFromFainting()
        #expect(!pick(back, nil, now).isDone)
        back.runs.append(jog)
        let after = pick(back, nil, now)
        #expect(after.isDone && after.pick.kind == .rest && after.second == nil)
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

    // MARK: What holds by hand, and on race day

    /// One sore spot, with a check-in every morning since it was opened, about a run without pain.
    private func spot(
        _ area: BodyArea, _ answer: TissueAnswer = .no, signs: Set<PainSign> = [], strainedAgo: Int? = nil,
        openedAgo: Int = 0, mornings: Int? = nil, visit: Visit? = nil, in history: History
    ) -> PainRecord {
        let opened = today.adding(days: -openedAgo)
        let morning = at("2026-02-20 06:30")
        let log = derive(history, config: Config()).log
        return PainRecord(
            issue: PainIssue(
                id: "spot", area: area, openedOn: opened, signs: reports(signs, at: at("2026-01-02 06:00")),
                tissueAnswer: answer, strainedOn: strainedAgo.map { today.adding(days: -$0) },
                before: log.runningBefore(opened)),
            checkIns: mornings.map { level in
                (0...openedAgo).map { ago in
                    let when = morning.addingTimeInterval(Double(-ago) * 86_400)
                    return PainCheckIn(
                        issueID: "spot", day: today.adding(days: -ago), moment: .morning,
                        session: PainSession(day: today.adding(days: -ago - 1), kind: .run),
                        during: PainLevel(0, at: when), thisMorning: PainLevel(level, at: when),
                        signsAnswered: true)
                }
            } ?? [], visits: visit.map { [$0] } ?? [])
    }

    private func visit(ago: Int, _ limits: Visit.Limits? = nil, signs: Set<PainSign> = []) -> Visit {
        Visit(
            id: "visit", issueID: "spot", date: today.adding(days: -ago),
            at: at("2026-02-20 05:00").addingTimeInterval(Double(-ago) * 86_400), seenBy: .doctor,
            painThatDay: 0, result: .ok, limits: limits, signs: signs)
    }

    private func pick(_ history: History, _ kind: WorkoutKind? = nil, _ now: Today = fine()) -> Recommendation
    {
        var now = now
        now.choice = kind.map { Choice($0) }
        return decide(derive(history, config: Config()), now, config: Config())
    }

    @Test func aShortRunByHandWithASoreSpotThatGotWorse() {
        var history = steadyRunner()
        func chosen(_ kind: WorkoutKind, _ spot: PainRecord) -> Recommendation {
            history.pain = [spot]
            return pick(history, kind)
        }
        let swollen = spot(.knee, signs: [.swelling], in: history)
        let short = chosen(.easy, swollen)
        #expect(short.isByHand && short.pick.run?.km ?? 9 <= 3 && short.reason.rule == .daily(.gettingWorse))
        #expect(!chosen(.long, swollen).isByHand)
        #expect(!chosen(.easy, spot(.knee, signs: [.walkingHurts], in: history)).isByHand)
        #expect(!chosen(.easy, spot(.knee, signs: [.limpRunning], in: history)).isByHand)
        let bone = chosen(.easy, spot(.foot, signs: [.oneSpotOnBone], in: history))
        #expect(!bone.isByHand, "stop")
        #expect(!bone.somethingElse.contains { $0.choice.kind.isRun })
    }

    @Test func noRunByHandRightAfterAStrain() {
        var history = steadyRunner()
        for morning in [1, 4] {
            history.pain = [spot(.calf, strainedAgo: 1, openedAgo: 1, mornings: morning, in: history)]
            #expect(pick(history).pain.map(\.state) == [.worse])
            #expect(!pick(history, .easy).isByHand, "morning pain \(morning)")
        }
    }

    @Test func whatADoctorSaidHoldsByHandWhenItGetsWorse() throws {
        var history = steadyRunner()
        // Cleared a week ago, and swollen since this morning.
        func run(_ runsPerWeek: Int) -> Recommendation {
            var knee = spot(
                .knee, openedAgo: 10, mornings: 0,
                visit: visit(ago: 7, .init(runsPerWeek: runsPerWeek, noHills: true)), in: history)
            knee.add(checkIns: [
                PainCheckIn(
                    issueID: "spot", day: today, moment: .morning,
                    thisMorning: PainLevel(0, at: at("2026-02-20 06:45")),
                    signsAnswered: true, signs: reports([.swelling], at: at("2026-02-20 06:45")))
            ])
            history.pain = [knee]
            return pick(history, .easy)
        }
        let fourth = run(4)
        #expect(fourth.pain[0].state == .worse && fourth.isByHand)
        #expect(try #require(fourth.pick.run).noHills)
        #expect(!run(3).isByHand, "the week has had its three")
    }

    /// Told to run at most so many times in 7 days, for a knee that is fine otherwise. Runs on Sunday and Tuesday,
    /// and one on Thursday that may not have synced.
    private func told(
        _ runsPerWeek: Int, _ kind: WorkoutKind? = .easy, through: LocalDate = today,
        _ change: (inout History) -> Void = { _ in }
    ) -> Recommendation {
        var history = steadyRunner(through: through)
        change(&history)
        history.pain = [
            spot(
                .knee, openedAgo: 10, mornings: 0, visit: visit(ago: 7, .init(runsPerWeek: runsPerWeek)),
                in: history)
        ]
        var now = fine()
        now.trainingThrough = through
        return pick(history, kind, now)
    }

    /// Unknown is not zero.
    @Test func aDayThatHasNotSyncedMayHaveHadARun() {
        let wednesday = today.adding(days: -2)
        let missing = told(3, through: wednesday)
        #expect(missing.limits.allowsNoRun && !missing.isByHand)
        let most = "You were told to run at most 3 times a week"
        #expect(missing.reason.text.hasPrefix("\(most), and yesterday hasn't synced yet"))
        let full = told(3)
        #expect(full.limits.allowsNoRun)
        #expect(full.leftOut?.first?.reason.text.hasSuffix("\(most), and you have.") == true)
        // With room for it, or once it is known that there was none, the run stays.
        #expect(told(4, through: wednesday).isByHand)
        #expect(told(3) { $0.runs.removeAll { $0.day == today.adding(days: -1) } }.isByHand)
        // The same for the one quality run of a bone.
        func quality(_ through: LocalDate) -> Int {
            derive(steadyRunner(through: through), config: Config()).log.qualityInWeek(on: today)
        }
        #expect(quality(today) == 1 && quality(wednesday) == 2)
    }

    /// A real goal of 5 km today or later this week, with Tuesday's run done.
    private func raceWeek(
        _ runsPerWeek: Int, _ kind: WorkoutKind? = nil, raceIn days: Int,
        _ change: (inout History) -> Void = { _ in }
    ) -> Recommendation {
        told(runsPerWeek, kind) {
            $0.race = RaceGoal(km: 5, day: today.adding(days: days), setOn: today.adding(days: -40))
            $0.race?.mix = Mix(easy: 4)
            $0.runs.removeAll { [1, 5].contains(today.days(since: $0.day)) }
            change(&$0)
        }
    }

    /// The runs from today on, the race among them, in days from today.
    private func runsAhead(_ pick: Recommendation) -> [Int] {
        pick.week.days.filter { $0.day >= today && $0.main.kind.isRun }.map { $0.day.days(since: today) }
    }

    @Test func aRaceIsOneOfTheRunsOfAWeek() {
        // The day after it is for rest. Sunday would be the third run in 7 days.
        #expect(runsAhead(raceWeek(3, raceIn: 0)) == [0, 2])
        #expect(runsAhead(raceWeek(2, raceIn: 0)) == [0])
    }

    @Test func aRaceKeepsItsPlaceInTheWeek() {
        // Another run before Sunday would rule it out. That stays the user's choice.
        #expect(runsAhead(raceWeek(2, raceIn: 2)) == [2] && raceWeek(2, .easy, raceIn: 2).isByHand)
        #expect(runsAhead(raceWeek(3, raceIn: 2)).count == 2)
    }

    @Test func aRunThatCostsTheRaceSaysSoAndThenTheRaceIsOut() {
        let cost = "Your race on Sunday would be one run too many then."
        func hasCost(_ pick: Recommendation) -> Bool {
            (pick.alternatives + pick.somethingElse + (pick.yourOwn ?? [])).contains {
                $0.choice.kind.isRun && $0.note?.text.contains(cost) == true
            }
        }
        #expect(hasCost(raceWeek(2, raceIn: 2)) && !hasCost(raceWeek(3, raceIn: 2)))
        // Chosen, and then done. The choice can be taken back, and so can what it costs.
        let chosen = raceWeek(2, .easy, raceIn: 2)
        #expect(chosen.isByHand && chosen.reason.text.contains(cost) && runsAhead(chosen) == [0])
        let done = raceWeek(2, raceIn: 2) { $0.runs.append(run(0, 5)) }
        let why = "No race on Sunday. You were told to run at most 2 times a week, and you have."
        #expect(done.leftOut?.first?.reason.text == why && !runsAhead(done).contains(2))
    }

    @Test func afterARaceTheWeekHasRestAndThenOnlyEasyRuns() {
        var history = steadyRunner()
        history.targets = WeekTargets(.finish, raceDay: today, raceKm: 5)
        let week = pick(history).week
        #expect(week[today]?.main.kind == .race && week[today.adding(days: 1)]?.main.kind == .rest)
        #expect(week[today.adding(days: 2)]?.main.kind.isHardRun == false)
    }

    @Test func aBoneGetsOneLightQualityRunAWeekAlsoByHand() {
        // The quality run was on Wednesday, so Friday would be the second one. No run on Thursday, because a
        // bone needs a day between runs too.
        var history = steadyRunner()
        history.runs.removeAll { $0.day == today.adding(days: -1) }
        history.targets = WeekTargets(.target, raceDay: today.adding(days: 30), raceKm: 10)
        history.pain = [spot(.shin, .yes, openedAgo: 40, mornings: 2, in: history)]
        #expect(pick(history).pain[0].tissue == .boneEdge && pick(history).pain[0].state == .managed)
        #expect(!pick(history, .quality).isByHand)
        // Without it there is room for one, and the race doesn't make it a hard one.
        history.runs.removeAll { $0.day == today.adding(days: -2) }
        let one = pick(history, .quality)
        #expect(one.isByHand && one.pick.run?.effort == QualitySession.light.effort)
    }

    @Test func onRaceDayOnlyTheRaceIsFreeOfTheRules() {
        var history = steadyRunner()
        history.targets = WeekTargets(.target, raceDay: today, raceKm: 21.1)
        history.pain = [spot(.knee, in: history)]
        #expect(pick(history).pick.run?.km == 21.1)
        // Any other run is a run like on any other day.
        let long = pick(history, .long)
        #expect(!long.isByHand && long.pick.kind == .race)
        let easy = pick(history, .easy)
        #expect(easy.isByHand && easy.pick.run?.km ?? 99 <= easy.limits.maxRunKm ?? 0)

        // The day after being ill there is no race, unless they want it.
        history.runs.removeAll { $0.day == today.adding(days: -1) }
        history.lifts = []
        var after = fine()
        after.wellbeing.append(
            WellbeingDay(
                day: today.adding(days: -1),
                ill: [
                    Report(
                        at: at("2026-02-19 07:00"), deviceID: "phone",
                        cleared: .init(.passed, day: today, at: at("2026-02-20 06:00")))
                ]))
        let ruledOut = pick(history, nil, after)
        #expect(ruledOut.pick.kind == .easy && ruledOut.reason.rule == .daily(.ill))
        #expect(ruledOut.pick.run?.km ?? 99 <= ruledOut.limits.maxRunKm ?? 0)
        #expect(pick(history, .race, after).pick.run?.km == 21.1)
    }

    @Test func aRaceByHandKeepsAHealingBoneAndWhatADoctorSaid() {
        var history = steadyRunner()
        history.targets = WeekTargets(.target, raceDay: today, raceKm: 10)
        func race(_ area: BodyArea, _ signs: Set<PainSign>, _ limits: Visit.Limits?) -> Recommendation {
            history.pain = [
                spot(
                    area, signs: signs, openedAgo: 12, mornings: 0,
                    visit: visit(ago: 10, limits, signs: signs), in: history)
            ]
            return pick(history, .race)
        }
        #expect(race(.knee, [.gaveWay], nil).isByHand)
        #expect(!race(.shin, [.oneSpotOnBone], nil).isByHand)
        #expect(!race(.knee, [.gaveWay], .init(longestRunKm: 5)).isByHand)
        #expect(!race(.knee, [.gaveWay], .init(noSpeed: true)).isByHand)
    }

    /// Fainted on Tuesday, with a doctor's OK that evening. No training since.
    private func backFromFainting(ill: [Report] = []) -> (history: History, now: Today) {
        var history = steadyRunner(through: today.adding(days: -3))
        history.through = today
        var now = fine()
        now.wellbeing[0].ill = ill
        now.wellbeing.append(
            WellbeingDay(
                day: today.adding(days: -3),
                emergencies: [
                    .fainted: [
                        Report(
                            at: at("2026-02-17 07:00"), deviceID: "phone",
                            cleared: .init(
                                .doctor, day: today.adding(days: -3), at: at("2026-02-17 17:00")))
                    ]
                ]))
        return (history, now)
    }

    @Test func illOnTheEasyDayAfterAnEmergency() {
        for passed in [nil, Report.Clearing(.passed, day: today, at: at("2026-02-20 06:50"))] {
            let ill = Report(at: at("2026-02-20 06:00"), deviceID: "phone", cleared: passed)
            let (history, now) = backFromFainting(ill: [ill])
            #expect(!pick(history, .quality, now).isByHand && !pick(history, .long, now).isByHand)
            #expect(pick(history, .easy, now).isByHand)
        }
    }

    @Test func noRaceOnTheEasyDayAfterAnEmergency() {
        var (history, now) = backFromFainting()
        history.targets = WeekTargets(.finish, raceDay: today, raceKm: 10)
        let race = pick(history, .race, now)
        #expect(!race.isByHand && race.pick.kind != .race && race.reason.rule == .daily(.ill))
        #expect(!race.somethingElse.contains { $0.choice.kind == .race })
        // The day after that easy day it is on again.
        history.runs.append(run(1, 4))
        now.choice = nil
        #expect(pick(history, nil, now).pick.kind == .race)
    }

    @Test func aLongRunWithLittleLeftOfItIsAnEasyRun() {
        var config = Config()
        config.plan.longRunDays = [today.weekday]
        var history = steadyRunner()
        let isLong = decide(derive(history, config: config), fine(), config: config)
        #expect(isLong.pick.kind == .long)
        history.pain = [
            spot(
                .knee, openedAgo: 12, mornings: 0, visit: visit(ago: 10, .init(longestRunKm: 3)), in: history)
        ]
        let cut = decide(derive(history, config: config), fine(), config: config)
        #expect(cut.pick.kind == .easy && cut.pick.run?.km == 3)
        #expect(cut.reason.rule == .daily(.painLimits))
    }

    // MARK: A plain history from Health

    @Test func runsWithoutAKindCountForWhatTheyLookLike() {
        let named = steadyRunner()
        var plain = named
        plain.runs = named.runs.map { run in
            var run = run
            run.effort = Effort(run.kind == .quality ? 8 : run.kind == .long ? 5 : 3, by: .apple)
            run.kind = nil
            return run
        }
        for ago in 0..<14 {
            let day = today.adding(days: -ago)
            func pick(_ history: History) -> Recommendation {
                decide(derive(history.morning(of: day), config: Config()), fine(day), config: Config())
            }
            #expect(
                pick(plain).week == pick(named).week && pick(plain).reason == pick(named).reason, "\(day)")
        }
        // Without an effort it may have been hard: for the day after, and for a bone.
        let unrated = DayLog(
            runs: [run(1, 6, nil)], from: today.adding(days: -30), through: today, config: TrainingConfig())
        #expect(unrated.hasHardRun(on: today.adding(days: -1)) && unrated.qualityInWeek(on: today) == 1)
    }

    /// Five runs a week until now, and three in the mix.
    @Test func anEasyRunDoesNotTakeAllThatIsLeft() {
        var history = steadyRunner()
        history.runs = (1...60).compactMap { ago -> Run? in
            switch today.adding(days: -ago).weekday {
            case 1, 3, 5: run(ago, 6)
            case 2: run(ago, 7, .quality)
            case 7: run(ago, 13, .long)
            default: nil
            }
        }
        let monday = today.weekStart
        history = history.morning(of: monday)
        func easyKm(upTo times: Double) -> Double {
            var config = Config()
            config.plan.easyOverUsual = times
            let week = decide(derive(history, config: config), fine(monday), config: config).week
            return week.days.first { $0.main.kind == .easy }?.main.run?.km ?? 0
        }
        #expect(easyKm(upTo: 1.15) == 6.5 && easyKm(upTo: 100) > 10)
        // A race sets the distance of its weeks.
        history.targets = WeekTargets(.finish)
        history.targets?.weekKm = 38
        #expect(easyKm(upTo: 1.15) > 10)
    }

    @Test func someoneWhoSaidTheyAreTiredHasAnswered() {
        let tuesday = today.adding(days: -3)
        var now = fine(tuesday)
        now.wellbeing[0].feel?.feel = .tired
        let pick = decide(
            derive(steadyRunner(through: tuesday.adding(days: -1)), config: Config()), now, config: Config())
        #expect(pick.reason.rule == .daily(.takeItEasy) && pick.reason.text.contains("tired"))
        #expect(!pick.wouldChange.contains { $0.contains("feel fine") })
    }
}
