import AppLogic
import BarVideo
import Core

/// The core's reasons as the page shows them, with the daily rule behind each and the group that it is shared with.
///
/// **No `default` anywhere:** a new reason doesn't compile until somebody has said what it means and whether it is private.
struct Reasons {
    private let rules: RulesToday
    private let today: LocalDate
    private let unit: DistanceUnit
    /// What makes today an easy day or a day of rest, as the daily rules see it.
    private let cautionToday: ClaudeGroup?
    private let hasSoreSpot: Bool
    /// A sore spot makes the longest run grow in smaller steps.
    private let hasPainStep: Bool
    /// They are sick, or reported a warning sign, and it isn't over.
    private let isIll: Bool

    init(_ rules: RulesToday) {
        let daily = DailyRules(rules.input, config: rules.config)
        (self.rules, today, unit) = (rules, rules.input.day, rules.config.plan.unit)
        // Every sign, also one that is too little by itself: the suggested day can add another to it.
        let easy = daily.fired.filter { [.takeItEasy, .runDown].contains($0.rule) }.flatMap(\.reasons)
        let groups = Set((easy + [.caution(points: 0, daily.caution.signs)]).flatMap(Self.groups))
        // The more private one of two. Claude then hears nothing about the other one.
        cautionToday = [ClaudeGroup.painAndIllness, .weightAndFood, .sleepAndHeart].first(
            where: groups.contains)
        hasSoreSpot = rules.input.hasNewSoreSpot || daily.pain.contains { $0.state != .resolved }
        hasPainStep = daily.pain.contains { $0.limits.runStep != nil }
        isIll = daily.fired.contains { [.emergency, .ill].contains($0.rule) }
    }

    /// Each line once.
    func all(_ why: [RulesWhy], on day: LocalDate) -> [DayReason] {
        why.reduce(into: []) { all, why in
            let reason = reason(why, on: day)
            if !all.contains(reason) { all.append(reason) }
        }
    }

    private func reason(_ why: RulesWhy, on day: LocalDate) -> DayReason {
        switch why {
        case .day(let rule, let outside):
            let rule = RuleID(rule)
            return DayReason(
                "\(text(outside)), because \(text(rule, on: day)).", rule: rule, group: group(rule, on: day))
        case .week(let rule):
            // No rule for what only the week says. The user was told of that, and not of what the daily rule about the
            // same may find on the day, such as a hard run the day before.
            return switch rule {
            case .hardDaysApart: DayReason("It comes right after a hard day, or right before one.")
            case .freshLegs:
                DayReason("It's a hard run on legs that are tired from the day before.", rule: .spacing)
            case .liftsApart: DayReason("It makes two days of lifting in a row.")
            case .noLiftOnLongRun: DayReason("It puts a lift on the day of a long run.")
            case .restDays: DayReason("It leaves too few rest days in that week.")
            case .freeDays: DayReason("It's more than you have free that day.")
            }
        case .noDistance: return DayReason("The app can't tell how far this run goes.")
        case .tooMany: return DayReason("That's a lot of workouts for one day.")
        case .tooLong(let minutes): return DayReason("You have \(minutes) minutes that day.", rule: .time)
        case .moreThanUsual(let km?):
            return DayReason(
                "That week would have more than \(text(km: km)) of running, which is a big step up.")
        case .moreThanUsual(nil): return DayReason("That week would be a lot more than your usual one.")
        case .tooEarly: return DayReason("It's early for this. A few regular weeks come first.")
        case .raceDay: return DayReason("It's the day of your race.")
        case .raceWeek: return DayReason("Runs should be short in the last week before your race.")
        case .costsRace:
            return DayReason(
                "Your race would be one run more than you were told to do.", group: .painAndIllness)
        case .alreadyTrained: return DayReason("You already trained that day.", rule: .alreadyTrained)
        case .checkIn:
            return DayReason(
                day == today
                    ? "It fits if nothing hurts this morning."
                    : "It fits if nothing hurts on all the mornings until then.", group: .painAndIllness)
        case .notKnown:
            // On a later day also because nobody knows how long they will be sick, or how a sore spot will be.
            return DayReason(
                "It depends on something that the app doesn't know yet.",
                group: isIll || hasSoreSpot ? .painAndIllness : nil)
        }
    }

    // MARK: The line

    /// What of the workout is over a limit.
    private func text(_ outside: RulesOutside) -> String {
        switch outside {
        case .anyRun: "No run"
        case .kind(let kind):
            switch kind {
            case .easy: "No easy run"
            case .long: "No long run"
            case .quality: "No hard run"
            case .race: "No race"
            }
        case .tooFar(let km): "At most \(text(km: km))"
        case .runsInWeek(let most): "At most \(most == 1 ? "1 run" : "\(most) runs") in 7 days"
        case .dayBetweenRuns: "No runs on two days in a row"
        case .shareOfWeek(let km): "At most \(text(km: km)) in one run of that week"
        case .weekGrows(let km): "At most \(text(km: km)) of running in that week"
        case .walkingBreaks: "Only a run with walking breaks"
        case .areBreaksEnough: "Only a run with enough walking breaks"
        case .isShareKept(let share): "Only about \(Int((share * 100).rounded()))% of the usual"
        case .ride: "No ride"
        case .onlyByChoice: "Only a ride if you feel like one"
        case .walk: "No walk"
        case .lift: "No lift"
        case .onlyLightLift: "Only a light lift"
        case .liftSparesArea: "Only a lift that spares the sore area"
        }
    }

    private func text(_ rule: RuleID, on day: LocalDate) -> String {
        switch rule {
        case .emergency: "you reported a warning sign"
        case .ill: illness(on: day)
        case .stop: "a sore spot has to rest"
        case .alreadyTrained: "you already trained"
        case .gettingWorse:
            rules.input.hasNewSoreSpot
                ? "you have a new sore spot that isn't described on your phone yet" : "a sore spot got worse"
        case .afterRace: "your race was only just before"
        case .restDue: "it's time for a rest day"
        case .runDown: "your body needs rest"
        case .takeItEasy: "it should be an easy day"
        case .spacing: "it comes right after a hard day"
        case .painLimits: "of a sore spot"
        case .distanceCap: "your longest run grows in small steps"
        case .backFromBreak: "you're still building up"
        case .raceWeek: "your race is close"
        case .time: "there isn't more time"
        case .oldData: "the app hasn't seen your latest workouts"
        }
    }

    /// The rule about being sick is also the one for the days after a warning sign.
    private func illness(on day: LocalDate) -> String {
        let it = rules.input.wellbeing.status(
            on: day, training: rules.input.log, config: rules.config.pain)
        if it.isIll { return "you're sick, or just were" }
        if it.isEasyOnly { return "your doctor said only easy for now" }
        return it.wasEmergency
            ? "it's your first day back after a warning sign" : "you're sick, or just were"
    }

    /// Down, so that rounding never breaks a limit.
    private func text(km: Double) -> String {
        let unitKm = unit == .km ? 1 : 1.609344
        let tenths = Int((unit.roundedDown(km: km, isGrowing: true) / unitKm * 10).rounded())
        let number = tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
        return "\(number) \(unit == .km ? "km" : "mi")"
    }

    // MARK: The group

    /// **Anything from pain, illness, sleep or the heart has to name its group,** or Claude hears of it unasked.
    private func group(_ rule: RuleID, on day: LocalDate) -> ClaudeGroup? {
        switch rule {
        case .emergency, .ill, .stop, .gettingWorse, .painLimits: .painAndIllness
        // Nobody knows the nights and the mornings until a later day, so there it is from a sore spot or from the training.
        case .runDown, .takeItEasy: day == today ? cautionToday : hasSoreSpot ? .painAndIllness : nil
        case .distanceCap: hasSoreSpot || hasPainStep ? .painAndIllness : nil
        case .alreadyTrained, .afterRace, .restDue, .spacing, .backFromBreak, .raceWeek, .time, .oldData: nil
        }
    }

    private static func groups(of reason: RuleReason) -> [ClaudeGroup] {
        switch reason {
        case .emergency, .ill, .easyDayAfterIll, .easyDayAfterEmergency, .easyOnly, .soreSpot,
            .soreSpotNotDescribed, .noCheckIn:
            [.painAndIllness]
        case .caution(_, let signs):
            signs.compactMap { sign in
                switch sign {
                case .recovery: .sleepAndHeart
                case .tired, .soreSpot: .painAndIllness
                case .highRatio: nil
                }
            }
        case .recoveryForLevel: [.sleepAndHeart]
        // There is no score, and nobody said that they feel fine.
        case .nothingSaysFine: [.sleepAndHeart, .painAndIllness]
        case .doneForToday, .afterRace, .daysInRow, .hardRunYesterday, .heavyLegsYesterday, .yesterdayUnknown,
            .runCap, .backFromBreak, .longestRunNotSaid, .runWalkStart, .raceSoon, .shortOfTime, .oldData:
            []
        }
    }
}

extension RuleID {
    init(_ it: RulesRuleId) {
        self =
            switch it {
            case .emergency: .emergency
            case .ill: .ill
            case .stop: .stop
            case .alreadyTrained: .alreadyTrained
            case .gettingWorse: .gettingWorse
            case .afterRace: .afterRace
            case .restDue: .restDue
            case .runDown: .runDown
            case .takeItEasy: .takeItEasy
            case .spacing: .spacing
            case .painLimits: .painLimits
            case .distanceCap: .distanceCap
            case .backFromBreak: .backFromBreak
            case .raceWeek: .raceWeek
            case .time: .time
            case .oldData: .oldData
            }
    }
}
