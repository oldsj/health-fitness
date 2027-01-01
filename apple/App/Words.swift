import AppLogic
import Core
import Design
import Foundation
import Store

// What the app says. The rules use names like `managed`, which the user never reads.

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

extension BodyArea {
    var name: String {
        switch self {
        case .backOfHeel: "back of heel"
        case .frontOfThigh: "front of thigh"
        case .backOfThigh: "back of thigh"
        case .lowerBack: "lower back"
        case .upperBack: "upper back"
        default: rawValue
        }
    }

    /// The question that picks the limits, for areas that have one.
    var tissueQuestion: String {
        switch self {
        case .shin: "Is it spread along the inner edge of the bone, at least three fingers wide?"
        case .foot: "Is it the heel or arch, worst with the first steps?"
        case .knee: "Is it the tendon just below the kneecap?"
        case .hip: "Is it on the outer side?"
        default: "Does squeezing your knees together bring it on?"
        }
    }
}

extension Known.Spot {
    /// "left knee"
    var name: String {
        [record.issue.side?.rawValue, record.issue.area.name].compactMap(\.self).joined(separator: " ")
    }
}

extension PainSign {
    /// As a choice in a list.
    var choice: String {
        switch self {
        case .cantBearWeight: "I can't put weight on it"
        case .limpWalking: "I limp when I walk too"
        case .gaveWay: "It gave way or locked"
        case .numbness: "Numb or tingling"
        case .pop: "A pop, with sudden pain"
        case .bigSwelling: "A lot of swelling, or it came on fast"
        case .clotSigns: "One calf is sore, and swollen, warm or red"
        case .severePain: "Pain of 7 or more"
        case .oneSpotOnBone: "One sore spot on the bone"
        case .painAtRest: "It hurts at rest or at night"
        case .walkingHurts: "Normal walking hurts, without a limp"
        case .sharpHop: "Hopping hurts sharply, or in one spot"
        case .limpRunning: "I limp, but only when I run or train"
        case .swelling: "A little swelling"
        case .dullHop: "A dull ache when I hop"
        }
    }

    /// The bone questions, as yes or no.
    var question: String {
        switch self {
        case .oneSpotOnBone: "Is it one sore spot on the bone that a fingertip covers?"
        case .painAtRest: "Does it hurt at rest or at night?"
        case .walkingHurts: "Does normal walking hurt, beyond the first few steps?"
        default: "Does hopping on that leg hurt sharply, or in one spot?"
        }
    }

    /// Back to the user, as the reason for something.
    var reason: String {
        switch self {
        case .cantBearWeight: "You can't put weight on it."
        case .limpWalking: "You're limping when you walk."
        case .gaveWay: "It gave way or locked."
        case .numbness: "It's numb or tingling."
        case .pop: "There was a pop, with sudden pain."
        case .bigSwelling: "It's very swollen, or swelled up fast."
        case .clotSigns: "One calf is sore, and swollen, warm or red."
        case .severePain: "Your pain reached 7 or more."
        case .oneSpotOnBone: "It's one sore spot on the bone."
        case .painAtRest: "It hurts at rest or at night."
        case .walkingHurts: "Normal walking hurts."
        case .sharpHop: "Hopping hurts sharply, or in one spot."
        case .limpRunning: "You're limping when you train."
        case .swelling: "It's a little swollen."
        case .dullHop: "It aches when you hop."
        }
    }

    /// For the sentence above "None".
    fileprivate var short: String {
        switch self {
        case .cantBearWeight, .limpWalking, .limpRunning: "limping"
        case .gaveWay: "giving way or locking"
        case .numbness: "numbness"
        case .pop: "a pop"
        case .bigSwelling, .swelling: "swelling"
        case .clotSigns: "a warm or red calf"
        case .severePain: "pain of 7 or more"
        case .oneSpotOnBone: "one sore spot on the bone"
        case .painAtRest: "pain at rest or at night"
        case .walkingHurts: "sore to walk on"
        case .sharpHop, .dullHop: "sore to hop on"
        }
    }
}

extension [SignGroup] {
    /// Every sign in words, so that "None" is an honest answer.
    var sentence: String {
        var words: [String] = []
        for sign in flatMap(\.signs) where !words.contains(sign.short) { words.append(sign.short) }
        return words.formatted(.list(type: .or)).capitalizedFirst + "."
    }
}

extension SignGroup.Name {
    var title: String {
        switch self {
        case .bone: "The bone"
        case .limping: "Limping"
        case .swelling: "Swollen, warm or red"
        case .walkingOrHopping: "Sore to walk or hop"
        case .sudden: "Something sudden"
        }
    }
}

extension Core::PainState {
    var words: String {
        switch self {
        case .watch: "Being watched"
        case .managed: "Managed well"
        case .worse: "Getting worse"
        case .stop: "Stop and see someone"
        case .resolved: "Settled"
        }
    }

    var symbol: String {
        switch self {
        case .watch: "eye"
        case .managed: "checkmark.circle"
        case .worse: "arrow.down.right.circle"
        case .stop: "hand.raised.fill"
        case .resolved: "checkmark.circle.fill"
        }
    }
}

extension PainCause {
    /// Why it is in its state. The numbers are in the check-ins below it.
    var words: String {
        switch self {
        case .sign(let sign): sign.reason
        case .toldNotToRun: "You were told not to run."
        case .worseTooLong: "It has been getting worse for two weeks."
        case .notImproving: "It isn't better after three weeks."
        case .gettingWorse: "You said it's getting worse."
        case .overLimitNotSettled: "It went over the limit in a session, and hadn't settled by morning."
        case .overLimitTwice: "It went over the limit two sessions in a row."
        case .morningOverLimit: "It was over the limit in the morning."
        case .averageUp: "Your mornings are worse than the week before."
        case .suddenStrain: "It came on suddenly, less than 5 days ago."
        case .painOnHealingBone: "It hurt on a run, and a healing bone shouldn't."
        case .notYetSettled: "It needs two settled mornings in a row."
        case .new: "It's new."
        case .settled: "It has settled, so training comes back in steps."
        case .clearedByVisit: "Someone looked at it, so training comes back in steps."
        case .tooLittleToTell: "There are too few check-ins to tell."
        case .notWithinLimits: "It isn't steady within its limits yet."
        case .alreadyHad: "You've had it a while, and it's steady."
        case .withinLimits: "It stays within its limits and settles by morning."
        case .calm: "It has been calm for two weeks."
        }
    }
}

extension PainStatus {
    /// What it comes down to for today, in a few words.
    func result(runs: Bool) -> String {
        guard area.affectsRunning else {
            return switch state {
            case .stop: "Stop and see someone"
            case .worse: "No lifts that load it"
            case .watch: "Go easy on lifts that load it"
            case .managed, .resolved: "Fine to train as planned"
            }
        }
        switch state {
        case .stop:
            if isPossibleClot { return "Get this checked today" }
            if tissue == .boneStress, runs { return "See someone before you run" }
            return runs ? "Stop running for now" : "Stop and see someone"
        case .worse: return runs ? "No run today" : "Leave it alone today"
        case _ where runs && limits.allowsNoRun: return "No run today"
        case .watch: return runs ? "Easy only" : "Go easy on it"
        case .managed, .resolved:
            return runs ? "Fine to run as planned" : "Fine to train as planned"
        }
    }

    /// What is allowed today.
    ///
    /// - Parameter runs: Without them, nothing is about running.
    func allowed(in week: WeekSettings, runs: Bool, _ lifting: Lifting) -> [String] {
        guard state != .resolved else { return [] }
        var lines: [String] = []
        if isPossibleClot {
            return [
                PainStatus.possibleClot,
                "No training of any kind until someone has looked at it and you've recorded it here.",
            ]
        }
        let runs = runs && area.affectsRunning
        switch state {
        case .stop where runs:
            lines.append("No runs until someone has looked at it and you've recorded it here.")
        case .worse where runs:
            lines.append("No run today. \(PainStatus.wayBackFromWorse)")
        case _ where runs:
            if limits.allowsNoRun {
                lines.append("No run today.")
            } else if limits.blockedRuns.contains(.quality) {
                lines.append("Easy runs only.")
            }
            if let most = limits.maxRunKm {
                lines.append("No run over \(week.distanceUnit.limit(km: most)).")
            }
            if limits.noHills { lines.append("No hills.") }
            if limits.restDayBetweenRuns { lines.append("A day without running between runs.") }
            if let count = limits.runsPerWeek { lines.append("At most \(counted(count, "run")) in 7 days.") }
        default: break
        }
        if week.mix.ride > 0 || week.ridesForRuns || week.isOpen, area.affectsRunning {
            switch limits.ride {
            case .none: lines.append("No rides.")
            case .planned: break
            default: lines.append("Rides only easy.")
            }
        }
        if week.mix.lift > 0 || week.isOpen {
            switch state {
            case .stop: lines.append("Lifts that don't load it are fine. What you skip isn't a miss.")
            case .worse: lines.append("Skip or swap lifts that load it a lot.")
            case .watch: lines.append("Lifts that load it a lot are 10% lighter.")
            case .managed, .resolved: break
            }
        }
        let skipped = lifting.skipped(limits.avoidExercises)
        if !skipped.isEmpty { lines.append("Skip \(skipped.formatted(.list(type: .and))).") }
        // Said here too, because nobody opens an old visit to look.
        if !lifting.exercises.isEmpty {
            lines += lifting.typed(limits.avoidExercises).map {
                "“\($0)” isn't skipped yet. Open the visit and pick it from the list."
            }
        }
        if state != .stop {
            lines.append(
                maxPain == 0
                    ? "It shouldn't hurt at all while you train."
                    : "Up to \(maxPain) of 10 while you train is fine.")
        }
        return lines
    }
}

extension PainStatus.Suggestion {
    var words: String {
        switch self {
        case .stillThere(let count): "Still there after \(count * 6) weeks. Worth having someone look at it."
        case .groinOrDeepHip: "Soreness here for more than a week is worth having looked at."
        case .suddenStrain: "It came on suddenly. Worth having someone look at it."
        }
    }
}

extension BodyArea {
    /// Pain from the heart can be felt here.
    var canBeHeart: Bool { [.upperBack, .shoulder, .elbow, .wrist].contains(self) }
    static let canBeHeart = "Comes with effort, goes with rest? It can be your heart. Call a doctor today."
}

extension EmergencySign {
    /// What the phone asks about, one by one.
    static let phoneChoices: [EmergencySign] = [
        .chestPain, .painWithEffort, .fainted, .almostFainted, .shortOfBreath, .racingHeart, .backNerves,
    ]

    var choice: String {
        switch self {
        case .chestPain: "Chest pain or pressure"
        case .painWithEffort: "Pain in an arm, the jaw, neck or upper back with effort"
        case .fainted: "Fainted"
        case .almostFainted: "Almost fainted"
        case .shortOfBreath: "Very short of breath"
        case .racingHeart: "Racing heart with dizziness"
        case .chestFaintOrBreath: "Chest pain, fainted or very short of breath"
        case .backNerves: "Back pain with numb, weak or tingling legs"
        }
    }
}

extension Store::Visit {
    var words: String {
        let who =
            switch seenBy {
            case .doctor: "Doctor"
            case .physio: "Physio"
            case .other: "Someone else"
            }
        let said =
            switch result {
            case .ok: "OK to train"
            case .okWithLimits: "OK with limits"
            case .noRunning: noRunUntil.map { "no running until \($0.date.text())" } ?? "no running"
            case .withdrawn: "withdrawn"
            }
        return "\(who): \(said)"
    }
}

// MARK: The pick

extension WorkoutKind {
    var name: String {
        switch self {
        case .quality: "quality run"
        case .long: "long run"
        case .race: "race"
        case .lift: "lift"
        case .easy: "easy run"
        case .ride: "ride"
        case .walk: "walk"
        case .rest: "rest"
        }
    }

    var piece: PieceKind {
        switch self {
        case .quality, .race: .hardRun
        case .long: .longRun
        case .easy: .easyRun
        case .lift: .lift
        case .ride: .ride
        case .walk: .walk
        case .rest: .rest
        }
    }
}

extension DayPiece {
    init(_ cell: WeekCell) {
        let kind = cell.kind.piece
        let title =
            cell.workout?.name ?? (cell.kind == .race ? "Race" : cell.hasOther ? "Another workout" : nil)
        self.init(
            Weekday(rawValue: cell.day.weekday)!, kind, title: title == kind.name ? nil : title,
            // A lift says its sets, or nothing.
            minutes: cell.kind == .lift || cell.minutes == 0 ? nil : cell.minutes, sets: cell.sets,
            state: State(cell.state),
            insteadOf: cell.insteadOf?.piece)
    }
}

extension DayPiece.State {
    fileprivate init(_ state: WeekCell.State) {
        self =
            switch state {
            case .planned: .planned
            case .today: .today
            case .done: .done
            case .skipped: .skipped
            }
    }
}

extension Core::Workout {
    /// "Light lift"
    var name: String {
        guard isLight else { return title }
        return kind == .lift ? "Light lift" : "Shorter \(title.lowercased())"
    }

    /// "a quality run, 5 mi, about 45 min"
    func words(_ unit: WeekSettings.DistanceUnit) -> String {
        let name = name.lowercased()
        let article = "aeiou".contains(name.prefix(1)) ? "an" : "a"
        return ["\(article) \(name)", length(unit)].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Something on top of the plan: "an easy ride"
    var asExtra: String {
        switch kind {
        case .ride: "an easy ride"
        case .walk: "a walk"
        default: "an easy run"
        }
    }

    /// "2.5 mi, about 27 min"
    func length(_ unit: WeekSettings.DistanceUnit) -> String {
        guard kind != .lift, let minutes else { return "" }
        guard let run else { return "\(minutes) min" }
        return "\(unit.planned(km: run.km)), about \(minutes) min"
    }

    /// How to do it, a line each.
    func how(_ unit: WeekSettings.DistanceUnit, showsLiftMode: Bool = true) -> [String] {
        if isFree {
            let most = run?.mostKm.map { unit.limit(km: $0) }
            if run?.isAgainstAdvice == true {
                return [run?.mostKm == 0 ? "No distance left today" : most.map { "\($0) at most" } ?? "Short"]
            }
            return ["As far as you like"] + (most.map { ["Up to \($0) is best today"] } ?? [])
        }
        var lines: [String] = []
        // Nothing shortens a race, and it isn't easy.
        if kind == .race, let run { lines.append(unit.text(km: run.km)) }
        if let run, kind != .race || run.isRunWalk {
            let steps = run.blocks.compactMap(\.words).joined(separator: ", then ")
            // A long run with a fast finish is easy until its last part.
            let hasFinish = !steps.isEmpty && run.blocks.first?.steps.first?.kind == .run && !run.isRunWalk
            if steps.isEmpty || hasFinish { lines.append("\(unit.planned(km: run.km)), easy") }
            if !steps.isEmpty { lines.append(hasFinish ? "At the end \(steps)" : steps) }
            if !steps.isEmpty, !hasFinish, let calm = run.blocks.first, calm.words == nil {
                lines.append("\(calm.steps[0].words) before and after")
            }
        }
        if run?.noHills == true { lines.append("No hills") }
        if let maxHeartRate { lines.append("Heart rate under \(maxHeartRate)") }
        if let lift {
            if showsLiftMode {
                lines.append(lift.mode == .light ? "About 10% lighter, a third fewer sets" : "As usual")
            }
            if lift.hasLightLegs { lines.append("Go light on your legs") }
            lines += lift.avoid.map { "Skip anything that works your \($0.name)" }
            lines += lift.goEasy.map { "Go lighter on your \($0.name), and don't add weight" }
        }
        return lines
    }
}

extension Option {
    /// "Just run", "Quality run". The app has a lighter one of those in the list too.
    var name: String {
        if workout.isFree { return "Just run" }
        return workout.own != nil && workout.kind == .quality ? "Full quality run" : workout.name
    }

    /// "6 km, about 36 min, like on Tuesday"
    func line(_ unit: WeekSettings.DistanceUnit, on today: LocalDate) -> String {
        if workout.isFree { return workout.how(unit)[0] }
        let like = choice.own?.like.map { day in
            // The same weekday can be in both weeks.
            "like \(today.days(since: day) < 7 ? day.name(on: today).onDay : "on \(day.shortText())")"
        }
        return [workout.line(unit), like].compactMap(\.self).joined(separator: ", ")
    }
}

extension Core::Workout {
    /// A duration for a ride or a run, and the existing lifting instructions for a lift.
    func line(_ unit: WeekSettings.DistanceUnit) -> String {
        if isFree || kind == .lift { return how(unit).joined(separator: ". ") }
        return kind == .rest ? "Rest" : length(unit)
    }
}

extension Recommendation {
    /// There is something to choose, also once today is done.
    var hasMore: Bool { !(somethingElse + (yourOwn ?? [])).isEmpty }

    /// Why a race that is still to come isn't in the week any more.
    var noRaceAhead: String? {
        goal?.daysLeft ?? 0 > 0 ? leftOut?.first { $0.kinds == [.race] }?.reason.text : nil
    }

    /// What became of workouts of this week, a line for each.
    var weekLines: [String] {
        let room = madeRoom.map { run in
            let words = WeekShift(run).words(on: day)
            return run.to == nil
                ? "No lift for two weeks, so the next one comes first. \(words)"
                : "\(words) That leaves a day for your lift."
        }
        // One that was for today is in both.
        return changes.filter { $0 != madeRoom }.map { WeekShift($0).words(on: day) }
            + [room].compactMap(\.self)
    }

    /// Why a run isn't in the list. A `stop` says so at its top.
    var whyMissing: [String] {
        (leftOut ?? []).filter { $0.reason.rule != .daily(.stop) }.map(\.reason.text)
    }
}

extension RunDetails.Block {
    /// "6 times 2 minutes hard, 2 minutes easy". `nil` for a plain part.
    fileprivate var words: String? {
        guard repeats > 1 || steps.contains(where: { $0.kind == .walk || $0.kind == .hard }) else {
            return nil
        }
        let all = steps.map(\.words).joined(separator: ", ")
        return repeats > 1 ? "\(repeats) times \(all)" : all
    }
}

extension RunDetails.Step {
    fileprivate var words: String {
        let how = role == .quick ? "quick" : kind.rawValue
        return switch length {
        case .km(let km): "\(km.formatted()) km \(how)"
        case .seconds(let seconds) where seconds % 60 == 0: "\(counted(seconds / 60, "minute")) \(how)"
        case .seconds(let seconds): "\(seconds) seconds \(how)"
        case .tap: "\(how), until you tap"
        }
    }
}

extension LocalDate {
    /// "today", "tomorrow", "Thursday"
    func name(on today: LocalDate) -> String {
        switch days(since: today) {
        case -1: "yesterday"
        case 0: "today"
        case 1: "tomorrow"
        default: Weekday(rawValue: weekday)!.name
        }
    }
}

extension WeekShift {
    /// "Thursday's lift moves to Friday."
    func words(on today: LocalDate) -> String {
        guard let from else { return "There's \(kind.name.withArticle) \(to!.name(on: today).onDay)." }
        let workout =
            from == today
            ? "The \(kind.name)" : "\(from.name(on: today).capitalizedFirst)'s \(kind.name)"
        guard let to else { return "\(workout) is left out this week." }
        return "\(workout) moves to \(to.name(on: today))."
    }
}

extension MissedDay {
    /// "You rested Saturday, so Tuesday is open."
    func words(on today: LocalDate) -> String {
        let restedThen = "You rested \(rested.name(on: today))"
        if let extra {
            guard let insteadOf else {
                return "\(restedThen). If you like, today has room for \(extra.kind.name.withArticle)."
            }
            let day = insteadOf.name(on: today)
            return "\(restedThen). If you like, have \(extra.kind.name.withArticle) today and leave out "
                + (day == "tomorrow" ? "tomorrow's." : "this \(day)'s.")
        }
        let day = restDay.name(on: today)
        return isOpen ? "\(restedThen), so \(day) is open." : "\(day.capitalizedFirst) stays a rest day."
    }
}

extension String {
    /// "on Thursday", but "tomorrow"
    var onDay: String { ["today", "tomorrow", "yesterday"].contains(self) ? self : "on \(self)" }
    fileprivate var withArticle: String { ("aeiou".contains(first ?? " ") ? "an " : "a ") + self }
}

extension Known.Spot {
    /// The user's own numbers: "It was at 5 when you trained on Sunday, and at 3 this morning."
    func numbers(on today: LocalDate) -> String? {
        let during = checks.last { $0.body.during != nil }
        let morning = checks.last { $0.body.thisMorning != nil }
        let parts = [
            during.map { check in
                // A morning asks about the last training before it, and only the check-in knows its day.
                let day = check.body.moment == .afterSession ? check.body.day.date.name(on: today).onDay : nil
                return
                    "at \(check.body.during!.value) \(["when you trained", day].compactMap(\.self).joined(separator: " "))"
            },
            morning.map { check in
                let day = check.body.day.date
                return
                    "at \(check.body.thisMorning!.value) \(day == today ? "this morning" : "on the morning of \(day.text())")"
            },
        ].compactMap(\.self)
        return parts.isEmpty ? nil : "It was " + parts.joined(separator: ", and ") + "."
    }
}

// MARK: Numbers

extension Profile.DistanceUnit {
    var symbol: String { self == .km ? "km" : "mi" }
    private var km: Double { self == .km ? 1 : 1.609344 }

    func text(km: Double) -> String {
        "\((km / self.km).formatted(.number.precision(.fractionLength(0...1)))) \(symbol)"
    }

    /// The length of a planned run. The rules have rounded it, on the way to a race to a tenth, so this
    /// only cuts off what is left of the conversion.
    func planned(km: Double) -> String {
        let length = (value(ofKm: km) * 100 + 1e-6).rounded(.down) / 100
        return "\(length.formatted(.number.precision(.fractionLength(0...2)))) \(symbol)"
    }

    /// Rounded down, so that rounding never breaks a limit.
    ///
    /// - Parameter isGrowing: On the way to a race, where runs go in smaller steps.
    func limit(km: Double, isGrowing: Bool = false) -> String {
        let rounded = (self == .km ? Core::DistanceUnit.km : .miles)
            .roundedDown(km: km, isGrowing: isGrowing)
        return "\((rounded / self.km).formatted(.number.precision(.fractionLength(0...2)))) \(symbol)"
    }

    func km(from value: Double) -> Double { value * km }
    func value(ofKm km: Double) -> Double { km / self.km }
}

extension LocalDate {
    /// Noon, so that no time zone makes it another day.
    var date: Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    init(_ date: Date) { self = LocalMoment(date, in: .current)!.day }

    func text() -> String { date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
    /// Without the weekday.
    func shortText() -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
    /// The same, with the year if that isn't this one.
    func shortText(asOf today: LocalDate) -> String { year == today.year ? shortText() : longText() }
    /// For a day that can be in another year.
    func longText() -> String { date.formatted(.dateTime.year().month(.abbreviated).day()) }
    /// "March 2021"
    func monthText() -> String { date.formatted(.dateTime.year().month(.wide)) }
}

extension OwnWorkouts.Run {
    /// What holds for it besides its length: "easy only", "no hills".
    var words: [String] {
        (isEasyOnly ? ["easy only"] : []) + (isRunWalk ? ["with walking breaks"] : [])
            + (noHills ? ["no hills"] : [])
    }
}

extension PastSteps.Wait {
    /// "9 more nights until your recovery score"
    var words: String {
        let what =
            switch step {
            case .score: "your recovery score"
            case .settledScore: "your recovery score has settled"
            case .plan: "your daily pick"
            case .load: "your training load"
            case .range: "your usual range has settled"
            case .trends: "longer trends"
            }
        return "\(counted(left, countsNights ? "more night" : "more day")) until \(what)"
    }

    /// Before a change that closes the pick, because the past has only lifts.
    var closing: String {
        """
        Your daily pick will wait for \(counted(left, "more day")): your lifts say nothing about runs, rides \
        and walks.
        """
    }
}

/// "1 run", "3 runs"
func counted(_ count: Int, _ one: String) -> String { "\(count) \(count == 1 ? one : one + "s")" }

extension WeekMix {
    /// "1 long run, 1 easy run, 2 lifts"
    var words: String {
        [
            (long, "long run"), (quality, "quality run"), (easy, "easy run"), (ride, "ride"), (lift, "lift"),
            (walk, "walk"),
        ].filter { $0.0 > 0 }.map { counted($0.0, $0.1) }.joined(separator: ", ")
    }
}

extension HealthWorkout.Kind {
    var name: String { self == .other ? "other workout" : rawValue }
}

extension WeekGuess {
    /// Where the week in the settings comes from.
    var words: String {
        guard weeks > 0 else { return "The time on each day is the app's own. Change what doesn't fit." }
        let set = said.isEmpty ? "until you change something here" : "except for what you changed here"
        return "From your last \(counted(weeks, "week")). It follows what you do, \(set)."
    }
}

extension StartingMix {
    var name: String {
        switch self {
        case .getMoving: "Get moving"
        case .strength: "Strength"
        case .bitOfBoth: "A bit of both"
        case .riding: "Riding"
        case .running: "Running"
        }
    }

    var symbol: String {
        switch self {
        case .getMoving: "figure.walk"
        case .strength: "dumbbell"
        case .bitOfBoth: "circle.lefthalf.filled"
        case .riding: "bicycle"
        case .running: "figure.run"
        }
    }

    var words: String { self == .bitOfBoth ? "2 runs or rides, 2 lifts, 1 walk" : mix().words }
}
