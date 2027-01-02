import BarVideo
import Foundation
import Testing

@testable import Core
@testable import RustRules

// A limit must not get lost on its way to the Rust core without anybody noticing. What the core has more than Swift
// doesn't compile in RulesValues.swift. This is the other way round, and whether each value arrives as it left.

/// What crosses, and what the core does without: each with what happens then.
private let fields: [(value: any Sendable, crosses: String, stays: [String: String])] = [
    (
        DailyInput(
            day: day, log: log, wellbeing: WellbeingLog(), pain: [], hasNewSoreSpot: false, plannedKm: 0),
        """
        day log wellbeing pain hasNewSoreSpot plannedKm plannedLoad recovery isRaceDay isDone riskAccepted daysToRace
        minutesAvailable minutesNeeded daysSinceDerived
        """, [:]
    ),
    (WellbeingLog(), "days", [:]),
    (WellbeingDay(day: day), "day feel ill emergencies", [:]),
    (
        log, "days hardRuns best from through statedLongestKm usualLiftSets hasEmptyStart",
        ["gap": "only while a week is laid out, and the core lays out none"]
    ),
    (
        TrainingDay(day: day),
        """
        day runKm longestRunKm raceKm possibleRaceKm runs hasUnknownKm lifts isTraining isOnlyOther isOnlyWalk hasHardRun
        isHardGuess hasHeavyLegs kinds unnamed steadyKm steadyMinutes load leastLoad sessions
        """,
        [
            "easyRuns": "how long the app makes its own easy runs",
            "longestRideMinutes": "how long the app makes its own rides",
        ]
    ),
    (
        UnnamedRun(km: 1), "km isHard",
        ["isShort": "whether it is one of the week's runs: the core counts it as one, which is stricter"]
    ),
    (
        HardRun(id: "", day: day, kind: .threshold), "day result",
        ["id": "no rule looks at it", "kind": "which hard run the app picks next"]
    ),
    (BestResult(day: day, km: 5, seconds: 1_500), "day km seconds", [:]),
    (
        RecoveryReport(
            at: LocalMoment(Date(timeIntervalSinceReferenceDate: 0), in: .gmt)!, lastNight: nil,
            history: history),
        "day status hoursAsleep cautions",
        ["missedSleep": "the hours are unknown then", "trend": "it is among the cautions"]
    ),
    (PainRecord(issue: issue), "issue checkIns visits", [:]),
    (
        issue,
        "id area side openedOn signs tissueAnswer strainedOn alreadyHad before isShortStrip waitsUntilPainFree",
        [:]
    ),
    (
        PainIssue.AlreadyHad(since: day, trend: .steady, usualDuring: 1, usualMorning: 1),
        "since trend usualDuring usualMorning", [:]
    ),
    (
        RunningBefore(),
        """
        usualWeekKm knownDaysWeekKm hasRunIn90Days twoWeekAverageKm longestKm runDaysLastWeek runDaysWeekBefore
        liftDaysLastWeek liftDaysWeekBefore
        """, [:]
    ),
    (
        PainCheckIn(issueID: "", day: day, moment: .morning, signsAnswered: true),
        "issueID day moment session during thisMorning signsAnswered signs", [:]
    ),
    (PainSession(day: day, kind: .run), "id day kind", [:]),
    (PainLevel(0, at: .now), "value at", [:]),
    (
        Visit(
            id: "", issueID: "", date: day, at: .now, seenBy: .doctor, painThatDay: 0, result: .ok, signs: []),
        "id issueID date at seenBy painThatDay result ridingOK tissue limits signs replaces", [:]
    ),
    (Visit.Limits(), "maxPain longestRunKm runsPerWeek noSpeed noHills avoidExercises until", [:]),
    (Report(at: .now, deviceID: ""), "at deviceID cleared easyOnlySince", [:]),
    (Report.Clearing(.passed, day: day, at: .now), "reason day at", [:]),
    (
        Config(), "training caution pain plan",
        [
            "version": "no rule looks at it", "recovery": "the report is made with it",
            "lifting": "what is in a lift", "race": "the app's own plan to a race",
        ]
    ),
    (
        TrainingConfig(),
        """
        runStep runStepRiskAccepted runCapFloorKm raceAsksAbove raceAsksFromKm minUsualWeekKm joinRunsWithinMinutes acwrHigh
        acwrMinUsualKm loadMinUsual maxDaysInRow restRideMaxMinutes longWalkMinutes easyEffort longEffort qualityEffort
        liftEffort otherEffort hardEffort heavyLegSets minutesPerSet unknownLiftSets liftMaxMinutes otherAppLiftMinutes
        countsFromMinutes startRunsPerWeek breaks races
        """, ["longestRunAsksAgainKm": "when a typed distance is asked about again"]
    ),
    (TrainingConfig.Break(daysOff: 7, share: 1), "daysOff share isRunWalk", [:]),
    (TrainingConfig.RaceRecovery(km: 5, restDays: 1, easyUntilDay: 3), "km restDays easyUntilDay", [:]),
    (CautionConfig(), "easy rest", [:]),
    (
        PainConfig(),
        """
        tendonMax jointMax muscleMax boneEdgeMax ceiling severe settledMax worseDaysToStop watchDaysToStop betterBy
        averageUpToWorse averageUpToWatch settledMornings muscleStrainDays managedAfterDays minCheckIns resolvedAfterDays
        resolvedMax knownMinDays knownMinRuns knownMinLifts knownHoldDays reviewQuietDays reviewExtraPain suggestVisitDays
        deepHipSuggestDays step returnStep timeOffDays watchShare afterWorseShare runsBeforeQuality tendonQuietMax
        jointMaxShareOfWeek boneEdgeWeekShare boneReturnStep boneEdgeQualityAfterDays boneEdgeAfterOverShare
        boneEdgeRunsAfterOver boneStressWeekShare boneStressQualityShare emergencyUndoMinutes
        """, [:]
    ),
    (
        PlanConfig(),
        """
        mix level isMixGuessed longShareMax runWalkWeeks paceMinutes derivedMaxDays weekStep weekStepKm qualityDueWeeks
        liftsBeforeNormal freeDays maxTrainDays ridesForRuns unit
        """,
        [
            "restDays":
                "the days that the user usually rests on aren't among the free days, and the word says so",
            "daysCanMove": "the app's own week after a missed day",
            "ownLifts": "crosses as `lift_rest_days`, which is worked out from it",
            "liked": "a wish", "onlyNeeded": "a wish", "longRunDays": "a wish", "usualDays": "a wish",
            "restActivity": "a wish",
            "easyMaxHeartRate": "shown while running, whatever the run is from",
            "rideMinutes": "the app's own workouts", "walkMinutes": "the app's own workouts",
            "rideStartMinutes": "the app's own workouts", "rideStepMinutes": "the app's own workouts",
            "neededLiftSets": "the app's own workouts", "runMinutes": "the app's own workouts",
            "noLongMaxMinutes": "the app's own workouts", "easyOverUsual": "the app's own workouts",
            "keyMoveDays": "the app's own week after a missed day", "fastFinish": "the app's own workouts",
            "startRunMinutes": "the app's own workouts", "derivedOKDays": "when the page says that it is old",
        ]
    ),
]

private let day = LocalDate("2026-03-18")!
private let history = RecoveryHistory(for: day, nights: [])
private let log = DayLog(from: day, through: day, config: TrainingConfig())
private let issue = PainIssue(
    id: "", area: .knee, openedOn: day, signs: [:], tissueAnswer: .yes, before: RunningBefore())

@Test func everyFieldCrossesOrStaysOnPurpose() {
    for (value, crosses, stays) in fields {
        // What is wrapped has a name such as "_signs".
        let has = Set(
            Mirror(reflecting: value).children.compactMap(\.label).map { $0.trimmingPrefix("_") }.map(
                String.init))
        let known = Set(crosses.split(whereSeparator: \.isWhitespace).map(String.init)).union(stays.keys)
        #expect(
            has == known,
            "\(type(of: value)): say in RulesValues.swift where it goes, or here what the core does without it"
        )
    }
}

/// With a value in each field that isn't the usual one, and no two alike.
@Test func whatIsKnownOfADayArrivesAsItLeft() {
    var one = TrainingDay(day: day)
    (one.runKm, one.longestRunKm, one.raceKm, one.possibleRaceKm) = (9, 8, 7, 6)
    (one.runs, one.lifts, one.sessions) = (4, 3, ["b", "a"])
    (one.steadyKm, one.steadyMinutes, one.load, one.leastLoad) = (5, 31, 200, 100)
    one.unnamed = [UnnamedRun(km: 2)]
    (one.hasUnknownKm, one.isOnlyOther, one.isOnlyWalk, one.isHardGuess) = (true, true, true, true)
    (one.isTraining, one.hasHardRun, one.hasHeavyLegs) = (true, true, true)
    #expect(changed(one, RulesTrainingDay(one)) == [])

    var log = DayLog(from: day.adding(days: -9), through: day, statedLongestKm: 7, config: TrainingConfig())
    log.hasEmptyStart = true
    #expect(changed(log, RulesDayLog(log)) == [])

    let config = Config()
    #expect(changed(config, RulesConfig(config, isMixGuessed: config.plan.isMixGuessed)) == [])
}

/// What isn't the same on the other side, by its name. What has no counterpart there has to be listed above.
func changed(_ here: Any, _ there: Any, _ path: String = "") -> [String] {
    guard let here = unwrapped(here) else {
        // For a mark, not there is the same as no.
        return unwrapped(there).map { $0 as? Bool == false ? [] : [path] } ?? []
    }
    guard let there = unwrapped(there) else { return [path] }
    if let text = text(here) { return text == RustRulesTests.text(there) ? [] : [path] }
    let (from, to) = (Mirror(reflecting: here), Mirror(reflecting: there))
    switch from.displayStyle {
    case .collection, .set:
        let (ours, theirs) = (from.children.map(\.value), to.children.map(\.value))
        guard ours.count == theirs.count else { return [path] }
        let sorted = from.displayStyle == .set ? ours.sorted { "\($0)" < "\($1)" } : ours
        return zip(sorted, theirs).flatMap { changed($0, $1, path) }
    case .dictionary: return from.children.count == to.children.count ? [] : [path]
    case .enum: return name("\(here)") == name("\(there)") ? [] : [path]
    default:
        // A list with a type of its own, such as `WellbeingLog`.
        if to.displayStyle == .collection {
            return from.children.first.map { changed($0.value, there, path) } ?? [path]
        }
        return from.children.flatMap { child -> [String] in
            let label = String(child.label!.trimmingPrefix("_"))
            if elsewhere.contains(label) || fields.contains(where: { $0.stays.keys.contains(label) }) {
                return []
            }
            let same = to.children.first { $0.label!.lowercased() == label.lowercased() }
            return same.map { changed(child.value, $0.value, path + "." + label) } ?? [path + "." + label]
        }
    }
}

/// Under another name or in another place there. WordTests and MorningTests see them.
private let elsewhere: Set = [
    "mix", "runWalkWeeks", "freeDays", "maxTrainDays", "ridesForRuns", "unit", "kinds", "best", "hardRuns",
    "status", "hoursAsleep", "cautions",
]

private func unwrapped(_ value: Any) -> Any? {
    let it = Mirror(reflecting: value)
    return it.displayStyle == .optional ? it.children.first.flatMap { unwrapped($0.value) } : value
}

private func text(_ value: Any) -> String? {
    switch value {
    case let it as LocalDate: it.text
    case let it as Date: "\(it.timeIntervalSinceReferenceDate)"
    case let it as String: it
    case let it as Bool: "\(it)"
    case let it as Double: "\(it)"
    case let it as any BinaryInteger: "\(Double(it))"
    default: nil
    }
}

/// Without what an enum's case holds.
private func name(_ text: String) -> Substring { text.prefix { $0 != "(" } }
