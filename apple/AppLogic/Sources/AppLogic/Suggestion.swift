import Core
import Foundation
import Store

// What the page about a suggestion shows. Where it comes from is in SuggestionFlow.swift.

/// A day as it would really be: with what was taken, and with the plan as it stands on all the others.
public struct AskedDay: Hashable, Sendable {
    public let day: LocalDate
    /// Without what is done already. Empty is a day off, and `nil` is a day that nobody knows yet: never the same.
    /// The day of a race has the race, as the plan does. Only a lift can be without a length, and a hard run has steps.
    public let workouts: [Proposal.Workout]?
}

/// What the app's rules say about a day.
public enum DayWord: Hashable, Sendable {
    case fits
    /// More than the app would advise. It can be used as it is.
    case fitsBut([DayReason])
    /// Over a limit. Only the app's own version of it can be used.
    case madeSmaller(to: [Proposal.Workout], [DayReason])
    /// The day stays as it is.
    case notPossible([DayReason])

    public var title: String {
        switch self {
        case .fits: "Fits"
        case .fitsBut: "Fits, but"
        case .madeSmaller: "Made smaller"
        case .notPossible: "Not possible"
        }
    }

    public var reasons: [DayReason] {
        switch self {
        case .fits: []
        case .fitsBut(let reasons), .madeSmaller(_, let reasons), .notPossible(let reasons): reasons
        }
    }
}

public struct DayReason: Hashable, Sendable {
    /// One line in the app's own words, such as "Your limit is 6 km."
    public let line: String
    /// The daily rule that it comes from, if it is one. It is kept with the day, so that this rule doesn't change the
    /// day again for what the user knew. That works only for rules that aren't about how somebody is on the day.
    public let rule: RuleID?
    /// Claude hears of it only if the user shares that. `nil` for what the week alone says.
    public let group: ClaudeGroup?

    public init(_ line: String, rule: RuleID? = nil, group: ClaudeGroup? = nil) {
        (self.line, self.rule, self.group) = (line, rule, group)
    }
}

/// Says a word for each day of a suggestion. The Rust core will do it (`WeekCheck` in `core/crates/rules`).
///
/// The words hold only for exactly these days together, so it is asked again after each day that is left out or taken,
/// and once more right before they are saved.
public protocol SuggestionCheck: Sendable {
    /// - Parameter days: Every day from today to the Sunday of the last week that would change, in order.
    /// - Returns: A word for each day that it can judge. A day without one can't be used.
    func words(for days: [AskedDay], _ known: Known) throws -> [LocalDate: DayWord]
}

/// Until the Rust core's is joined to the app. It has no word for any day, so nothing can be used.
public struct NoCheckYet: SuggestionCheck {
    public init() {}
    public func words(for days: [AskedDay], _ known: Known) -> [LocalDate: DayWord] { [:] }
}

/// A suggestion from Claude that waits, as it is right now. It is made anew each time, and nothing of it is saved.
public struct Suggestion: Hashable, Sendable, Identifiable {
    public struct Day: Hashable, Sendable, Identifiable {
        public enum State: Hashable, Sendable {
            /// As in the plan. Claude left the day out, or wants the same.
            case same
            /// "Use it" puts it in the plan.
            case taken
            /// The user left it out, so the day keeps what it has.
            case leftOut
            /// The day keeps what it has. `word` says why, and without a word the app hasn't checked it.
            case cannot
        }

        public let day: LocalDate
        /// What the plan has for it, without what is done. Empty is a day off. `nil` for a week that isn't planned yet.
        public let before: [Core::Workout]?
        /// What Claude suggested, in full, also if it can't be used. `nil` if it's nothing for this day, or nothing
        /// that the app knows.
        public let asked: [Core::Workout]?
        /// What the day would have after "Use it".
        public let after: [Core::Workout]?
        public let state: State
        public let word: DayWord?
        /// The other days of a move. They are left out and taken together.
        public let goesWith: [LocalDate]

        public var id: LocalDate { day }
        public var canBeLeftOut: Bool { state == .taken || state == .leftOut }

        /// What is saved for it.
        let workouts: [Proposal.Workout]
    }

    /// One thing that Claude wants to change: a day, or the days of a move.
    public struct Change: Hashable, Sendable {
        public let days: [LocalDate]
        /// "Move Friday's lift to Saturday."
        public let text: String
    }

    public let id: RecordID
    public let madeOn: LocalDate
    /// Plain text, by Claude. Show it only under "Claude says", apart from the app's own words, as `Text(verbatim:)`:
    /// it can be written to sound like the app. Nothing of it may open, and it goes nowhere else.
    public let claudeSays: String?
    /// The week isn't the one that Claude saw. Nothing of it can be used then, only "Ask Claude again" and "Not now".
    public let isFromOlderPlan: Bool
    /// Claude made it without knowing what the plan had for one of the days of that week, so nobody can say whether that
    /// has changed. It can be used: the page shows what the day has now.
    public let hasUnseenDays: Bool
    /// Whole weeks, Monday to Sunday, from the first to the last that it is about.
    public let days: [Day]
    public let changes: [Change]
    /// Something would change, every day that would has a word, and the week is still the one that Claude saw.
    public let canUse: Bool

    /// With up to two changes the page shows only those, before and after. With more it shows whole weeks.
    public var isWholeWeek: Bool { changes.count > 2 }
    private var weeks: Int { Set(changes.flatMap(\.days).map(\.weekStart)).count }

    /// The quiet row on Today. "Look" is beside it.
    public var row: String {
        if !isWholeWeek {
            return "Claude suggests \(changes.count == 1 ? "1 change" : "\(changes.count) changes")"
        }
        return "Claude suggests \(weeks > 1 ? "\(weeks) weeks" : "a week")"
    }

    public var title: String {
        if isWholeWeek { return weeks > 1 ? "\(weeks) suggested weeks" : "Suggested week" }
        return changes.count == 1 ? "One change" : "\(changes.count == 2 ? "Two" : "No") changes"
    }
}

/// What the user last took from a suggestion, for "Week updated." and Undo.
public struct UsedSuggestion: Hashable, Sendable, Identifiable {
    public let id: String
    /// The days that are different since.
    public let days: [LocalDate]
    /// What each of them was for before.
    public let was: [LocalDate: Core::Choice]
    /// Not any more once one of its days is over, or something was done or changed since.
    public let canUndo: Bool
}

// MARK: Making it

extension Suggestion {
    /// - Parameter leftOut: The days that the user left out.
    init(
        _ proposal: Proposal, _ known: Known, leftOut: Set<LocalDate>, check: any SuggestionCheck,
        _ reader: Reader
    ) throws {
        let pick = known.decide()
        let today = known.today
        let maker = WorkoutMaker(known, pick)
        let asked = proposal.weeks.flatMap(\.days).reduce(into: [LocalDate: [Proposal.Workout]]()) {
            $0[$1.day.date] = $1.workouts.filter { $0.kind != .rest }
        }
        /// What is ahead on a day, as far as anybody knows.
        func planned(_ day: LocalDate) -> [Core::Workout]? {
            if let one = pick.week[day] { return one.workouts }
            if day == today.adding(days: 1) { return pick.tomorrow.workouts }
            return known.uses.taken(on: day)?.workouts.compactMap(maker.whole)
        }

        // Only the days on which something would change.
        let changed = asked.filter { day, workouts in
            guard day >= today, let planned = planned(day) else { return true }
            return planned.count != workouts.count
                || !zip(planned, workouts.sorted { $0.core.order < $1.core.order }).allSatisfy {
                    $1.isSame(as: $0)
                }
        }
        let groups = Self.together(changed)
        func group(of day: LocalDate) -> [LocalDate] { groups.first { $0.contains(day) } ?? [day] }

        // What can't be used, whatever the rules say.
        let lifts = Set(try reader.workouts().map(\.workout.id))
        let isBusy = try reader.liveLift() != nil
        var words: [LocalDate: DayWord] = [:]
        for (day, workouts) in changed {
            let line: String? =
                if day < today {
                    "This day is over."
                } else if day == today, pick.isDone || pick.week[day]?.done.isEmpty == false || isBusy {
                    "You already trained today."
                } else if known.race?.day == day
                    || planned(day)?.contains(where: { $0.kind == .race }) == true
                {
                    "This is your race day."
                } else if workouts.contains(where: { $0.exercises != nil }) {
                    "The app can't take changes to single exercises yet."
                } else if workouts.contains(where: { $0.workoutID.map { !lifts.contains($0.text) } ?? false })
                {
                    "This lift workout isn't in the app any more."
                } else if workouts.contains(where: \.isHardInSecret) {
                    "Only a quality run can have hard parts."
                } else if workouts.contains(where: { maker.whole($0) == nil }) {
                    "The app doesn't have this workout."
                } else if !Self.canShareDay(workouts.map(\.core)) {
                    "These two don't go together on one day."
                } else {
                    nil
                }
            if let line { words[day] = .notPossible([DayReason(line)]) }
        }

        // The words hold for one whole set of days. So each time that a day turns out to be different from what was asked
        // about, all of them are asked about again.
        var cannot = Set(words.keys.flatMap(group))
        var smaller: [LocalDate: (to: [Proposal.Workout], reasons: [DayReason])] = [:]
        // To a Sunday, because some limits are a share of the whole week.
        let last = max(today, changed.keys.max() ?? today).weekStart.adding(days: 6)
        let range = (0...last.days(since: today)).map { today.adding(days: $0) }
        var isSettled = false
        for _ in 0...2 * changed.count where !isSettled {
            let taken = changed.keys.filter { !cannot.contains($0) && !leftOut.contains($0) }
            guard !taken.isEmpty else {
                isSettled = true
                break
            }
            let days = range.map { day in
                if taken.contains(day) {
                    return AskedDay(
                        day: day, workouts: (smaller[day]?.to ?? changed[day]!).map(maker.spelledOut))
                }
                let planned = planned(day)
                let workouts = planned?.compactMap { Proposal.Workout($0) }
                return AskedDay(day: day, workouts: workouts?.count == planned?.count ? workouts : nil)
            }
            // One that fails says nothing, and then nothing can be used.
            let said = (try? check.words(for: days, known)) ?? [:]
            isSettled = true
            for day in taken {
                words[day] = said[day]
                switch said[day] {
                case .fits, .fitsBut: break
                case .madeSmaller(let to, let reasons):
                    if smaller[day]?.to != to { isSettled = false }
                    smaller[day] = (
                        to,
                        (smaller[day]?.reasons ?? [])
                            + reasons.filter { new in
                                smaller[day]?.reasons.contains(new) != true
                            }
                    )
                case .notPossible, nil:
                    cannot.formUnion(group(of: day))
                    isSettled = false
                }
            }
        }
        for (day, made) in smaller where !cannot.contains(day) {
            // What was made smaller and fits now is still not what Claude suggested.
            words[day] = .madeSmaller(to: made.to, made.reasons)
        }

        let weeks = Set(changed.keys.filter { $0 >= today.weekStart }.map(\.weekStart)).sorted()
        let shown = weeks.flatMap { start in (0..<7).map { start.adding(days: $0) } }
        let all = shown.map { day in
            let before = day < today ? pick.week[day]?.workouts ?? [] : planned(day)
            let state: Day.State =
                changed[day] == nil
                ? .same
                : cannot.contains(day) || !isSettled ? .cannot : leftOut.contains(day) ? .leftOut : .taken
            let workouts = state == .taken ? smaller[day]?.to ?? changed[day]! : []
            return Day(
                day: day, before: before,
                asked: changed[day].flatMap { one in
                    let whole = one.compactMap(maker.whole)
                    return whole.count == one.count ? whole : nil
                },
                after: state == .taken ? workouts.compactMap(maker.whole) : before, state: state,
                word: changed[day] == nil || state == .leftOut ? nil : words[day],
                goesWith: group(of: day).filter { $0 != day }, workouts: workouts)
        }
        (id, madeOn, claudeSays) = (proposal.proposalID, proposal.madeOn.date, proposal.claudeSays)
        let isStill = proposal.madeFrom.isStill(pick)
        let taken = all.filter { $0.state == .taken }
        (days, isFromOlderPlan) = (all, !isStill)
        let seen = Set(proposal.madeFrom.days.map(\.day.date))
        hasUnseenDays = changed.keys.contains { day in
            day >= today && day.weekStart == proposal.madeFrom.weekStart.date && !seen.contains(day)
        }
        canUse =
            isStill && isSettled && !taken.isEmpty
            && taken.allSatisfy { $0.word != nil && $0.after?.count == $0.workouts.count }
        changes = groups.map { days in
            Change(
                days: days, text: Self.text(days, changed, before: { planned($0) ?? [] }, maker))
        }
    }

    /// A workout that moves leaves one day and comes to another, so neither is left out alone.
    private static func together(_ changed: [LocalDate: [Proposal.Workout]]) -> [[LocalDate]] {
        var groups = changed.keys.sorted().map { [$0] }
        for (day, workouts) in changed.sorted(by: { $0.key < $1.key }) {
            for from in workouts.compactMap(\.fromDay?.date) where from != day && changed[from] != nil {
                let (touched, others) = (
                    groups.filter { $0.contains(day) || $0.contains(from) },
                    groups.filter { !$0.contains(day) && !$0.contains(from) }
                )
                groups = others + [touched.flatMap(\.self).sorted()]
            }
        }
        return groups.sorted { $0[0] < $1[0] }
    }

    /// As in a week of the app's own: a lift with an easy run, a ride or a quality run.
    private static func canShareDay(_ kinds: [WorkoutKind]) -> Bool {
        kinds.count < 2
            || kinds.count == 2 && kinds.count { $0 == .lift } == 1
                && kinds.contains { [.easy, .ride, .quality].contains($0) }
    }

    private static func text(
        _ days: [LocalDate], _ changed: [LocalDate: [Proposal.Workout]],
        before: (LocalDate) -> [Core::Workout], _ maker: WorkoutMaker
    ) -> String {
        func name(_ kind: WorkoutKind) -> String {
            switch kind {
            case .quality: "quality run"
            case .long: "long run"
            case .race: "race"
            case .lift: "lift"
            case .easy: "easy run"
            case .ride: "ride"
            case .walk: "walk"
            case .rest: "day off"
            }
        }
        let moves = days.flatMap { day in
            (changed[day] ?? []).compactMap { one in one.fromDay.map { (one.core, $0.date, day) } }
        }
        if let (kind, from, to) = moves.first, moves.count == 1 {
            return "Move \(from.name)'s \(name(kind)) to \(to.name)."
        }
        if days.count == 2, moves.count > 1 { return "Swap \(days[0].name) and \(days[1].name)." }
        guard days.count == 1, let day = days.first else {
            return "Change \(days.map(\.name).joined(separator: ", "))."
        }
        let (old, new) = (before(day).map(\.kind), (changed[day] ?? []).map(\.core))
        switch (old.first, new.first) {
        case (_, nil): return "Make \(day.name) a day off."
        case (nil, let kind?): return "Add \(kind == .easy ? "an" : "a") \(name(kind)) on \(day.name)."
        case (let was?, let kind?) where old.count == 1 && new.count == 1:
            return was == kind
                ? "Change \(day.name)'s \(name(kind))."
                : "Make \(day.name)'s \(name(was)) \(kind == .easy ? "an" : "a") \(name(kind))."
        default: return "Change \(day.name)."
        }
    }
}

extension LocalDate {
    fileprivate var name: String {
        ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][weekday - 1]
    }
}

extension Proposal.Basis {
    /// Whether the days that are still to come have what Claude saw. A week that Claude didn't see can't be compared, and
    /// doesn't need to be: each day has its date, so nothing is taken for another week, and it is checked as it is now.
    fileprivate func isStill(_ pick: Recommendation) -> Bool {
        days.allSatisfy { seen in
            let day = seen.day.date
            guard day >= pick.day, let now = pick.week[day] else { return true }
            let open = seen.workouts.filter { !$0.isDone && $0.kind != .rest }
            // It was done as planned since.
            if day == pick.day, !now.done.isEmpty, now.workouts.count < open.count { return true }
            var left = now.workouts
            for one in open {
                guard let index = left.firstIndex(where: one.isSame) else { return false }
                left.remove(at: index)
            }
            return left.isEmpty
        }
    }
}
