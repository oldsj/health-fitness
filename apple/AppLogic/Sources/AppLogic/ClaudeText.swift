import Core
import Foundation
import Store

extension Known {
    /// The text of "Plan with Claude": the last 4 weeks, what is planned, the race, the days that aren't free, the
    /// groups that are switched on, and how to answer. The user reads all of it before they share it.
    ///
    /// It follows docs/questions.md, as the tools of the server do: what isn't known is said and never 0, exercises
    /// go by our own names, and a limit from a closed group is only said to be there. All of it is in English and
    /// without a locale, because Claude and later the app read it.
    public func textForClaude(_ allowed: ClaudePermission, _ pick: Recommendation, _ reader: Reader) throws
        -> String
    {
        let text = ClaudeText(known: self, allowed: allowed, pick: pick)
        return try [
            text.opening, text.training(reader), text.plan, text.race, text.closedDays, text.nights,
            text.soreSpots, text.illness, text.notShared, text.howToAnswer,
        ].compactMap(\.self).joined(separator: "\n\n") + "\n"
    }
}

private struct ClaudeText {
    let known: Known
    let allowed: ClaudePermission
    let pick: Recommendation

    private static let days = 28
    private var today: LocalDate { known.today }
    private var days: [LocalDate] { (0..<Self.days).map { today.adding(days: $0 - Self.days + 1) } }

    /// The only way for something of the user's into the text.
    private func say(_ item: ClaudeItem, _ words: @autoclosure () -> String?) -> String? {
        allowed.allows(item) ? words() : nil
    }

    // MARK: What was done

    var opening: String {
        "Help me plan a week of training. Below is what my training app knows. Today is \(named(today))."
    }

    func training(_ reader: Reader) throws -> String {
        let names = try ExerciseNames(reader)
        let history = known.history
        var done: [LocalDate: [String]] = [:]
        func add(_ day: LocalDate, _ parts: [String?]) {
            guard days.contains(day) else { return }
            done[day, default: []].append(parts.compactMap(\.self).joined(separator: ", "))
        }
        for run in history.runs.sorted(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
            add(
                run.day,
                [
                    say(
                        .kindOfWorkout, run.kind.map { $0 == .race ? "race" : "run \($0.rawValue)" } ?? "run"),
                    say(.distance, run.km > 0 ? distance(run.km) : "distance not known"),
                    say(.minutes, minutes(run.minutes)), say(.effort, effort(run.effort)),
                ])
        }
        for ride in history.rides {
            add(
                ride.day,
                [
                    say(.kindOfWorkout, "ride"), say(.minutes, minutes(ride.minutes)),
                    say(.effort, effort(ride.effort)),
                ])
        }
        for lift in history.lifts where days.contains(lift.day) {
            let sets = try RecordID(lift.id).flatMap(reader.lift)?.exercises.compactMap { exercise in
                Self.sets(exercise).map { "\(names[exercise.plan]) \($0)" }
            }
            add(
                lift.day,
                [
                    // Without minutes: how long a lift took says nothing about how much it was.
                    say(.kindOfWorkout, "lift"), say(.effort, effort(lift.effort)),
                    say(.liftSets, sets.flatMap { $0.isEmpty ? nil : $0.joined(separator: "; ") }),
                ])
        }
        for walk in history.walks {
            add(walk.day, [say(.kindOfWorkout, "walk"), say(.minutes, minutes(walk.minutes))])
        }
        for other in history.others ?? [] {
            add(
                other.day,
                [
                    say(.kindOfWorkout, "another sport"), say(.minutes, minutes(other.minutes)),
                    say(.effort, effort(other.effort)),
                ])
        }
        let lines = days.map { day in
            let nothing = known.log.isKnown(day) ? day == today ? "nothing yet" : "no workout" : "not known"
            return "\(named(day)): \(done[day]?.joined(separator: " + ") ?? nothing)"
        }
        return section("My last 4 weeks", lines)
    }

    /// "3 x 5 at 100 kg, 1 x 4 at 100 kg". Work sets that were done.
    private static func sets(_ exercise: LiftSession.Exercise) -> String? {
        let isSeconds = exercise.plan.slot.target.isSeconds
        var groups: [(what: String, count: Int)] = []
        for set in exercise.sets where set.role != .warmup && set.state == .done {
            guard let result = set.result else { continue }
            let weight = result.weight.map { " at \(number($0.value)) \($0.unit.rawValue)" } ?? ""
            let what = "\(result.reps)\(isSeconds ? " s" : "")\(weight)"
            if groups.last?.what == what {
                groups[groups.count - 1].count += 1
            } else {
                groups.append((what, 1))
            }
        }
        return groups.isEmpty ? nil : groups.map { "\($0.count) x \($0.what)" }.joined(separator: ", ")
    }

    // MARK: What is planned

    var plan: String? {
        guard known.hasPlan else { return section("What my app has planned", ["not known"]) }
        let lines = pick.week.days.filter { $0.day >= today }.map { day in
            let planned = day.workouts.map(workout).joined(separator: " + ")
            let isDone = day.day == today && !day.done.isEmpty
            return "\(named(day.day)): \(isDone ? "done" : planned.isEmpty ? "rest" : planned)"
        }
        let limit =
            hidesLimit ? "A limit that isn't shared here is on, or may be. The app has the reason." : nil
        return say(
            .plannedWorkouts,
            section("What my app has planned for the rest of this week", lines + [say(.hiddenLimit, limit)]))
    }

    private func workout(_ workout: Core::Workout) -> String {
        // The distance in it is only there to lay out the week.
        if workout.isFree {
            return workout.run?.isAgainstAdvice == true ? "run without a plan" : "run, as far as I like"
        }
        return [
            word(workout.kind), workout.run?.session.map { $0.rawValue.replacing("_", with: " ") },
            workout.run.map { distance($0.km) }, workout.minutes.map { "\($0) min" },
            workout.isLight ? "lighter than usual" : nil,
        ].compactMap(\.self).joined(separator: ", ")
    }

    private func word(_ kind: WorkoutKind) -> String {
        kind == .race ? "race" : kind.runKind.map { "run \($0.rawValue)" } ?? kind.rawValue
    }

    /// Something that isn't shared had a part in today's pick. A reason that isn't known here counts as one.
    private var hidesLimit: Bool {
        pick.rulesFired.flatMap(\.reasons).contains { reason in
            switch reason {
            case .doneForToday, .afterRace, .daysInRow, .hardRunYesterday, .heavyLegsYesterday,
                .yesterdayUnknown, .runCap, .backFromBreak, .longestRunNotSaid, .runWalkStart, .raceSoon,
                .shortOfTime, .oldData:
                false
            case .recoveryForLevel, .nothingSaysFine: !allowed.allows(.recoveryScore)
            case .emergency, .ill, .easyDayAfterIll, .easyDayAfterEmergency, .easyOnly, .soreSpot,
                .soreSpotNotDescribed, .noCheckIn:
                !allowed.allows(.soreSpots)
            case .caution(_, let signs):
                signs.contains { sign in
                    switch sign {
                    case .recovery: !allowed.allows(.recoveryScore)
                    case .soreSpot: !allowed.allows(.soreSpots)
                    case .tired, .highRatio: false
                    }
                }
            }
        }
    }

    var race: String? {
        guard let race = known.history.race, race.day >= today else {
            return say(.race, "My race: none is set.")
        }
        let time = race.targetSeconds.map { seconds in
            let parts = [seconds / 3_600, seconds / 60 % 60, seconds % 60]
            return "in "
                + parts.enumerated().map { $0 == 0 ? "\($1)" : $1 < 10 ? "0\($1)" : "\($1)" }
                .joined(separator: ":")
        }
        return say(
            .race,
            "My race: \(race.name), \(distance(race.km)), on \(named(race.day)), \(time ?? "just to finish")."
        )
    }

    var closedDays: String? {
        // One that isn't free isn't in the list, or has no time.
        let free = known.config.plan.freeDays.filter { $0.minutes != 0 }.map(\.weekday)
        let closed = (1...7).filter { !free.contains($0) }
        let names = closed.map { Self.weekdays[$0 - 1] }.joined(separator: ", ")
        return say(.closedDays, "Days that aren't free: \(names.isEmpty ? "none" : names).")
    }

    // MARK: Only with their switch

    var nights: String? {
        guard allowed.groups.contains(.sleepAndHeart) else { return nil }
        let nights = Dictionary((known.nights ?? []).map { ($0.day, $0) }) { $1 }
        let lines = days.map { day in
            let parts = nights[day].map { night in
                [
                    say(.hoursAsleep, night.hoursAsleep.map { "\(number($0, places: 1)) h asleep" }),
                    say(
                        .sleepingHeartRate,
                        night.sleepingHeartRate.map { "sleeping heart rate \(number($0, places: 0))" }),
                    say(
                        .heartRateVariability,
                        night.rmssd.map { "HRV \(number($0, places: 0)) ms (RMSSD)" }
                            ?? night.sdnn.map { "HRV \(number($0, places: 0)) ms (SDNN)" }),
                ].compactMap(\.self)
            }
            return
                "\(named(day)): \(parts.flatMap { $0.isEmpty ? nil : $0.joined(separator: ", ") } ?? "not known")"
        }
        let score = known.hasPlan ? pick.facts.recovery?.score?.value : nil
        let recovery = "Recovery score today: \(score.map { "\($0) of 100" } ?? "not known")"
        return section("My nights, by the day I woke up", lines + [say(.recoveryScore, recovery)])
    }

    var soreSpots: String? {
        guard allowed.groups.contains(.painAndIllness) else { return nil }
        var lines = known.spots.map { spot in
            let issue = spot.record.issue
            let place = [issue.side?.rawValue, issue.area.rawValue.replacing("_", with: " ")]
                .compactMap(\.self).joined(separator: " ")
            let checks = spot.record.checkIns.sorted { $0.day < $1.day }.suffix(6).compactMap { check in
                let pain = [
                    check.during.map { "\($0.value) of 10 during training" },
                    check.thisMorning.map { "\($0.value) of 10 in the morning" },
                ].compactMap(\.self).joined(separator: ", ")
                return pain.isEmpty ? nil : "\(check.day.text) \(pain)"
            }
            return [
                "\(place), since \(issue.openedOn.text), my app says: \(spot.status.state.rawValue)",
                say(.checkIns, checks.isEmpty ? "no check-ins" : "pain \(checks.joined(separator: "; "))"),
            ].compactMap(\.self).joined(separator: ". ")
        }
        if known.hasNewSoreSpot { lines.append("A new one that I haven't described yet") }
        return say(.soreSpots, section("My sore spots", lines.isEmpty ? ["none"] : lines))
    }

    var illness: String? {
        let now =
            !known.wellbeing.emergencies.isEmpty
            ? "a warning sign is on, so no training until a doctor says it's fine"
            : known.wellbeing.isIll
                ? "ill today"
                : known.wellbeing.isEasyOnly ? "a doctor said only easy training for now" : "not ill today"
        let past = known.history.wellbeing.days.filter { $0.feel?.feel == .ill && days.contains($0.day) }
            .map(\.day.text)
        return say(
            .illness, "Illness: \(now).\(past.isEmpty ? "" : " Ill on \(past.joined(separator: ", ")).")")
    }

    /// The same words whatever is in them, also for one that opens nothing yet.
    var notShared: String? {
        let closed = ClaudeGroup.allCases.filter { !allowed.groups.contains($0) }.map { group in
            switch group {
            case .sleepAndHeart: "sleep and heart"
            case .painAndIllness: "sore spots and illness"
            case .weightAndFood: "weight and food"
            }
        }
        return closed.isEmpty ? nil : "Not shared here: \(closed.joined(separator: ", "))."
    }

    // MARK: How to answer

    /// The lines are the format of docs/planning.md, to the letter: any other word in the answer makes it a draft.
    /// The example says nothing about the user.
    var howToAnswer: String {
        let unit = isMetric ? "km" : "mi"
        let monday = today.weekStart.adding(days: 7)
        func date(_ day: Int) -> String { monday.adding(days: day).text }
        return """
            How to answer
            - If I haven't said what I want from the week, or a day depends on something, ask me first.
            - "Not known" isn't zero. If something is missing that matters, ask.
            - Don't plan around a limit, a sore spot or being ill, and don't guess what a limit is about.
            - Leave the weights of my lifts to my app.
            - Say what you want to say about the week first. Then write the plan in a block of its own that I can copy, \
            with nothing else in it: no title, no notes and no total. One line for the week and one for each day, \
            Monday to Sunday, each with its full date, exactly like this:

            Week of \(date(0))
            Mon \(date(0)) rest
            Tue \(date(1)) run threshold: 15 min easy, 3 x 8 min threshold / 2 min easy, 10 min easy
            Wed \(date(2)) lift
            Thu \(date(3)) rest
            Fri \(date(4)) run easy 40 min + lift
            Sat \(date(5)) ride 60 min
            Sun \(date(6)) run long \(isMetric ? 12 : 8) \(unit)

            That week is only an example. The kinds are: rest, run easy, run long, run threshold, ride, lift, walk. \
            One for each day, or two at most, such as a run and a lift, with " + " between them. \
            Lengths in min, km or mi, and no other words.
            """
    }

    // MARK: Words

    private static let weekdays = [
        "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
    ]
    private var isMetric: Bool { known.config.plan.unit == .km }

    private func section(_ title: String, _ lines: [String?]) -> String {
        ([title] + lines.compactMap(\.self).map { "- \($0)" }).joined(separator: "\n")
    }
    private func named(_ day: LocalDate) -> String {
        "\(Self.weekdays[day.weekday - 1].prefix(3)) \(day.text)"
    }
    private func distance(_ km: Double) -> String {
        "\(number(isMetric ? km : km / 1.609344, places: 1)) \(isMetric ? "km" : "mi")"
    }
    private func minutes(_ minutes: Double) -> String? {
        minutes > 0 ? "\(number(minutes, places: 0)) min" : nil
    }
    private func effort(_ effort: Effort?) -> String? {
        effort.map { "effort \(number($0.value, places: 0)) of 10" }
    }
}

/// With a point, and without zeros at the end.
private func number(_ value: Double, places: Int = 3) -> String {
    let scale = [1.0, 10, 100, 1_000][places]
    let rounded = (value * scale).rounded() / scale
    return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
}

extension LocalDate { fileprivate var text: String { Day(self).text } }

/// Every exercise can be renamed, so its name is something the user typed. The ones that come with the app go by our
/// own name, and the user's own are numbered, with what they are like.
private struct ExerciseNames {
    private let known = Dictionary(uniqueKeysWithValues: KnownExercise.all.map { ($0.id.text, $0.name) })
    private let own: [String: Int]

    init(_ reader: Reader) throws {
        let known = known
        let own = try reader.all(SavedExercise.self).map(\.id.text).filter { known[$0] == nil }.sorted()
        self.own = Dictionary(uniqueKeysWithValues: zip(own, 1...))
    }

    subscript(plan: ExercisePlan) -> String {
        let exercise = plan.exercise
        if let name = known[exercise.id] { return name }
        let muscles = exercise.mainMuscles.map(\.rawValue).sorted().joined(separator: " and ")
        let about = [exercise.equipment.rawValue, muscles].filter { !$0.isEmpty }.joined(separator: ", ")
        return "\(own[exercise.id].map { "own exercise \($0)" } ?? "a deleted exercise") (\(about))"
    }
}
