import Core
import Foundation
import Store

// The week that the app plans with as long as the user has said nothing about it: what their last weeks show. It is
// made anew for each week, so it follows what they do. It is saved like any other week, because the rules on both
// devices plan with it, and marked as a guess. The parts that they set themselves stay as they are.

/// What in the saved week the user hasn't said yet.
public struct WeekGuess: Hashable, Sendable {
    public enum Part: String, Hashable, Sendable, CaseIterable, Identifiable {
        /// How many of each kind.
        case mix
        /// The one or two days that they usually don't train on. Nothing is planned there.
        case daysOff
        /// The days, and the time on them. The past can't say how much time there is, only how much they used.
        case time
        /// Only when the past names one.
        case longRunDay
        /// How long a ride, a walk and a lift take.
        case lengths
        /// Everything that the past says nothing about, such as the most days a week. It is only ever said.
        case other

        public var id: Self { self }
    }

    public var parts: Set<Part>
    /// The ones that the user has said by now.
    public internal(set) var said: Set<Part> = []
    /// How many weeks of the past it comes from. 0 if they say nothing of a usual week.
    public var weeks: Int
    /// What they really do beyond what the app plans by itself: more than 5 days a week, and two workouts on one
    /// day. It never comes into the week by itself. The settings say it, and the user can turn it on there.
    public var usualDays: Int?
    public var doublesUp = false
    /// The past shows fewer lifts than the week has, because two are the least (`WeekSettings.liftsKept`).
    public internal(set) var holdsLifts = false
    /// The days off that the user has said something about. 1 is Monday.
    public internal(set) var daysOff: [Int] = []
    /// The day on which the app last changed how many of each kind there are. Today says so on that day.
    public internal(set) var changed: LocalDate?
    /// The Monday of the last week in which they were on Relaxed or rode instead of running. The settings have no
    /// date of their own while a part is a guess.
    var eased: LocalDate?

    /// When a week with a guess in it is saved, whatever the clock says. Of two settings the later one counts, so
    /// one that the user made themselves always does, wherever it comes from: a saved copy, or another phone.
    static let savedAt = Date(timeIntervalSince1970: 0)
    /// The same once they have said a part of it, so that it counts before one that is all guessed.
    static let partlySaidAt = savedAt.addingTimeInterval(86_400)
}

extension WeekGuess {
    /// Beside the settings of the engine, which don't look at it. It isn't there in a week of the user's own.
    static let key = "guess"

    init?(json: JSON?) {
        guard case .object(let fields) = json, case .array(let names) = fields["parts"] else { return nil }
        // A name that isn't known comes from a newer version.
        func read(_ names: [JSON]) -> Set<Part> {
            Set(names.compactMap { String(json: $0).flatMap(Part.init) })
        }
        parts = read(names)
        if parts.isEmpty { return nil }
        if case .array(let names) = fields["said"] { said = read(names) }
        weeks = fields["weeks"].flatMap(Int.init(json:)) ?? 0
        usualDays = fields["days"].flatMap(Int.init(json:))
        doublesUp = fields["two"] == .bool(true)
        holdsLifts = fields["lifts"] == .bool(true)
        if case .array(let days) = fields["off"] {
            daysOff = days.compactMap(Int.init(json:)).filter((1...7).contains)
        }
        changed = fields["changed"].flatMap(String.init(json:)).flatMap { LocalDate($0) }
        eased = fields["eased"].flatMap(String.init(json:)).flatMap { LocalDate($0) }
        // Before 2027 the time could be said without the days off.
        if said.contains(.time) { say(.daysOff) }
    }

    var json: JSON {
        var fields: [String: JSON] = [
            "parts": parts.map(\.rawValue).sorted().json, "weeks": weeks.json,
        ]
        if !said.isEmpty { fields["said"] = said.map(\.rawValue).sorted().json }
        if let usualDays { fields["days"] = usualDays.json }
        if doublesUp { fields["two"] = .bool(true) }
        if holdsLifts { fields["lifts"] = .bool(true) }
        if !daysOff.isEmpty { fields["off"] = daysOff.json }
        if let changed { fields["changed"] = Day(changed).text.json }
        if let eased { fields["eased"] = Day(eased).text.json }
        return .object(fields)
    }

    /// The user has said this part. Whoever says how much time each day has, says which ones have none too.
    mutating func say(_ part: Part) {
        parts.remove(part)
        said.insert(part)
        if part == .time { say(.daysOff) }
    }
}

extension Reader {
    /// `nil` once the user has said all of it, and before there is a week.
    public func weekGuess() throws -> WeekGuess? {
        WeekGuess(json: try config()?.body.values[WeekGuess.key])
    }
}

extension WeekSettings {
    /// So many lifts a week a guess has for someone who lifts, and never fewer once they were in it.
    static let liftsKept = 2

    /// The minutes that a day can have in the settings.
    public static let timesOffered = [20, 30, 45, 60, 75, 90, 120, 150, 180]

    /// Nobody has said or shown what is in it. The units are there, and the time that a new week has.
    public var isOpen: Bool { mix.isEmpty }

    /// Days without time, that nothing is planned on. 1 is Monday.
    public var closedDays: [Int] { (1...7).filter { minutes[$0 - 1] == 0 } }

    /// Closes days. A missed day can open them again only if they are usual rest days.
    public mutating func close(_ days: [Int], asRestDays: Bool) {
        for day in days {
            minutes[day - 1] = 0
            if asRestDays { restDays.insert(day) } else { restDays.remove(day) }
        }
    }

    /// What a guess never says, whatever the past shows. Someone who runs or rides has their training there: the short
    /// walks beside it are a habit that fits on any day, and must not take one. And whoever lifts at all has two a
    /// week, as long as no workout has to go for the second.
    mutating func settle(_ usual: UsualWeek, _ config: TrainingConfig) {
        let isLong = usual.walks?.minutes.map { $0 > config.longWalkMinutes } ?? false
        if mix.runs + mix.ride > 0, !isLong { mix.walk = 0 }
        let hasRoom = mix.runs + mix.ride + mix.lift < daysAWeek
        if mix.lift > 0, hasRoom { mix.lift = max(mix.lift, Self.liftsKept) }
    }

    /// Takes over what the past shows, but for the parts that the user has said. It never changes how many days a week
    /// there are, or how many workouts a day.
    mutating func follow(_ usual: UsualWeek, except said: Set<WeekGuess.Part>, locale: Locale) {
        let new = WeekSettings(usual, locale: locale)
        if !said.contains(.mix) {
            // Two lifts stay, also after weeks without one. Only the user takes them out.
            let lifts = min(mix.lift, Self.liftsKept)
            mix = new.mix
            mix.lift = max(mix.lift, lifts)
        }
        if !said.contains(.longRunDay) { longRunDays = new.longRunDays }
        usualDays = new.usualDays
        if !said.contains(.lengths) {
            (rideMinutes, walkMinutes, liftMinutes) = (new.rideMinutes, new.walkMinutes, new.liftMinutes)
        }
        guard !said.contains(.time) else { return }
        let closed = closedDays
        minutes = new.minutes
        if said.contains(.daysOff) {
            for day in closed { minutes[day - 1] = 0 }
            return
        }
        restDays = []
        // With a third day unused, the ones that were off stay so.
        let off = usual.daysOff.isEmpty ? closed.filter(usual.unusedDays.contains) : usual.daysOff
        for day in off where freeDays > daysAWeek {
            // The long run keeps a day. One that they chose stays open.
            let others = longRunDays.filter { $0 != day && minutes[$0 - 1] > 0 }
            if longRunDays.contains(day), others.isEmpty, mix.long > 0 {
                guard !said.contains(.longRunDay), let other = (1...7).last(where: { !off.contains($0) })
                else { continue }
                longRunDays = [other]
            }
            // On Aggressive the recovery score opens usual rest days, and only those.
            close([day], asRestDays: level == .aggressive)
        }
    }

    /// What the past shows, on top of what a new week has: 5 days, with one workout on each.
    private init(_ usual: UsualWeek, locale: Locale) {
        self.init(locale: locale)
        mix = WeekMix(usual)
        if let days = usual.longRun?.weekdays, !days.isEmpty { longRunDays = days }
        for (kind, part) in [
            (WorkoutKind.easy, usual.runs), (.quality, usual.runs), (.lift, usual.lifts),
            (.ride, usual.rides), (.walk, usual.walks),
        ] { usualDays[kind] = part?.weekdays.isEmpty == false ? part?.weekdays : nil }

        func length(_ part: UsualWeek.Part?, _ range: ClosedRange<Int>, _ new: Int) -> Int {
            guard let minutes = part?.minutes else { return new }
            return min(range.upperBound, max(range.lowerBound, Int((minutes / 5).rounded()) * 5))
        }
        rideMinutes = length(usual.rides, 15...180, rideMinutes)
        walkMinutes = length(usual.walks, 10...180, walkMinutes)
        liftMinutes = length(usual.lifts, 15...120, liftMinutes)

        // A day has at least the time that they use on it.
        for part in [usual.runs, usual.longRun, usual.lifts, usual.rides].compactMap(\.self) {
            guard let used = part.minutes else { continue }
            let time = Self.timesOffered.first { Double($0) >= used } ?? Self.timesOffered.last!
            for day in part.weekdays { minutes[day - 1] = max(minutes[day - 1], time) }
        }
    }
}

extension Known {
    /// Something in the weeks looked at kept them from their usual week, so those say nothing about how many of each
    /// kind they do, on which days.
    fileprivate func wasKeptFromUsual(eased: LocalDate?) -> Bool {
        let first = today.weekStart.adding(days: -7 * UsualWeek.lookedAt)
        return history.wellbeing.wasUnwell(since: first, config: config.pain)
            || eased.map { $0 >= first } == true
            || spots.contains { spot in
                spot.status.state != .resolved || spot.checks.contains { $0.body.day.date >= first }
            }
    }
}

extension Store {
    /// Starts the week from what is known by now, and has it follow what the user does. It never touches a part that
    /// they have said anything about. Without a usual week it saves one with nothing in it, which the rules never plan
    /// with (`Known.hasWeek`).
    ///
    /// It looks back from this Monday, so what was done this week changes nothing before the next one. Only older
    /// workouts that come in late do. Before all that the rules look at is in, nothing says what is usual
    /// (`Known.isPastRead`). Returns whether something changed, and `known` is out of date then.
    @discardableResult
    public func guessWeek(_ known: Known, locale: Locale) throws -> Bool {
        let config = known.config.training
        var isNew = false
        try write(now: WeekGuess.savedAt) { writer in
            var before = try writer.reader.weekGuess()
            let (saved, hasOldAnswers) = try (WeekSettings(writer.reader), writer.reader.hasOldAnswers())
            let isOpen = saved?.isOpen != false
            guard isOpen || before != nil || hasOldAnswers else { return }
            var usual = known.history.usualWeek(config, asOf: known.today.weekStart)
            // Whoever has nothing yet doesn't wait for a Monday.
            if isOpen, case .unknown = usual { usual = known.history.usualWeek(config) }

            var week = saved ?? WeekSettings(locale: locale)
            guard case .week(let usual) = usual else {
                if saved == nil { isNew = try writer.save(week, WeekGuess(parts: [.time], weeks: 0)) }
                return
            }
            // Once for each week, and only when there is something to follow instead.
            if saved == nil || hasOldAnswers {
                if !isOpen { before = try writer.reader.guessWithoutOldAnswers(week, before, locale: locale) }
                try writer.markOldAnswersChecked()
            }
            guard isOpen || before != nil else { return }
            let said = before?.said ?? []
            let mix = week.mix
            let eased = week.level == .relaxed || week.ridesForRuns ? known.today.weekStart : before?.eased
            // The first guess has nothing to keep.
            var kept: Set<WeekGuess.Part> = []
            if !isOpen {
                if known.wasKeptFromUsual(eased: eased) {
                    kept = [.mix, .daysOff, .longRunDay]
                } else if usual.isMixUnclear {
                    kept = [.mix]
                }
            }
            let usualDays = week.usualDays
            week.follow(usual, except: said.union(kept), locale: locale)
            if kept.contains(.daysOff) { week.usualDays = usualDays }
            // Also for a week that was kept as it was, which can come from an older version.
            if !said.contains(.mix) { week.settle(usual, config) }
            let namesDay = usual.longRun?.weekdays.isEmpty == false
            var guess = WeekGuess(
                parts: Set([.mix, .daysOff, .time, .lengths] + (namesDay ? [.longRunDay] : [])).subtracting(
                    said),
                weeks: usual.weeks)
            guess.said = said
            guess.daysOff = before?.daysOff ?? []
            guess.eased = eased
            // All that is left was the day of the long run, and the past doesn't name one any more.
            guard !guess.parts.isEmpty else { return }
            if min(WeekSettings.mostDaysAWeek, usual.trainingDays) > week.daysAWeek {
                guess.usualDays = usual.trainingDays
            }
            guess.doublesUp = usual.doubleDays > 0 && !week.allowsTwoWorkouts
            guess.holdsLifts =
                kept.contains(.mix)
                ? before?.holdsLifts == true || week.mix.lift > mix.lift
                : guess.parts.contains(.mix) && week.mix.lift > WeekMix(usual).lift
            guess.changed = week.mix == mix ? before?.changed : known.today
            isNew = try writer.save(week, guess)
        }
        return isNew
    }

    /// Saves what the user said about one part of the week, or about something that is no guess. What they
    /// haven't said stays marked. `WeekSettings.save` is for all of it at once.
    public func save(_ week: WeekSettings, saying part: WeekGuess.Part? = nil, now: Date) throws {
        try write(now: now) { try $0.save(week, saying: part) }
    }
}

/// What the user has said about a week that is still partly a guess.
struct SaidHere {
    let week: WeekSettings
    let parts: Set<WeekGuess.Part>
    /// The days that the question about days off was about.
    let askedOff: [Int]
    let hasGym: Bool

    init?(_ reader: Reader) throws {
        guard let week = try WeekSettings(reader), let guess = try reader.weekGuess() else { return nil }
        (self.week, parts, askedOff) = (week, guess.said, guess.said.contains(.daysOff) ? guess.daysOff : [])
        hasGym = try reader.gymUnit() != nil
        if parts.isEmpty, week.liftsTrainLegs == nil, week.level == .normal, week.marks.isEmpty, !hasGym {
            return nil
        }
    }

    /// On top of what is there now.
    func save(_ writer: Writer) throws {
        guard var week = try WeekSettings(writer.reader) else { return }
        var guess = try writer.reader.weekGuess()
        for part in parts {
            guess?.say(part)
            switch part {
            case .mix:
                week.mix = self.week.mix
                // Until the end of 2026 a yes to the question about it could bring in more.
                if self.week.daysAWeek > WeekSettings.usualDays { week.daysAWeek = self.week.daysAWeek }
                if self.week.allowsTwoWorkouts { week.allowsTwoWorkouts = true }
            case .daysOff:
                // The question was only about these. What the copy says of the others stays.
                for day in self.week.closedDays {
                    week.close([day], asRestDays: self.week.restDays.contains(day))
                }
            case .time:
                // How much time a day has is no word on the ones that the copy says are off, unless they were asked about.
                let closed = week.closedDays.filter { !askedOff.contains($0) }
                week.minutes = self.week.minutes
                for day in closed { week.minutes[day - 1] = 0 }
                for day in self.week.closedDays {
                    week.close([day], asRestDays: self.week.restDays.contains(day))
                }
                if self.week.daysAWeek != WeekSettings.usualDays { week.daysAWeek = self.week.daysAWeek }
                if self.week.dayOff != .nothing { week.dayOff = self.week.dayOff }
            case .longRunDay: week.longRunDays = self.week.longRunDays
            case .lengths:
                week.rideMinutes = self.week.rideMinutes
                week.walkMinutes = self.week.walkMinutes
                week.liftMinutes = self.week.liftMinutes
            case .other: week.setOther(self.week)
            }
        }
        week.liftsTrainLegs = self.week.liftsTrainLegs ?? week.liftsTrainLegs
        if self.week.level != .normal { week.level = self.week.level }
        week.marks.merge(self.week.marks) { _, here in here }
        // There is one answer for the gym and the week.
        if hasGym, let unit = try writer.reader.gymUnit() { week.weightUnit = unit }
        try writer.save(week, leaving: guess, evenIfSame: true)
    }
}

extension Reader {
    fileprivate func gymUnit() throws -> WeekSettings.WeightUnit? {
        try usualGym().flatMap { try find(SavedGym.self, $0) }.map { $0.body.gear.unit == .kg ? .kg : .lb }
    }
}

extension Writer {
    /// `Store.save(_:saying:now:)` as a part of another change.
    public func save(_ week: WeekSettings, saying part: WeekGuess.Part? = nil) throws {
        var guess = try reader.weekGuess()
        if let part { guess?.say(part) }
        try save(week, leaving: guess)
    }

    /// The page with all of the week. Only what was changed there is the user's own from now on, and the rest goes on
    /// following what they do.
    ///
    /// - Parameter before: What the page showed first.
    public func save(_ week: WeekSettings, changedFrom before: WeekSettings) throws {
        guard var guess = try reader.weekGuess() else { return try week.save(self) }
        var week = week
        if week.mix != before.mix { guess.say(.mix) }
        if week.longRunDays != before.longRunDays { guess.say(.longRunDay) }
        if [week.rideMinutes, week.walkMinutes, week.liftMinutes]
            != [before.rideMinutes, before.walkMinutes, before.liftMinutes]
        {
            guess.say(.lengths)
        }
        if week.minutes != before.minutes || week.restDays != before.restDays {
            guess.say(.time)
            // The page has all seven.
            guess.daysOff = Array(1...7)
        } else if week.level != before.level, !guess.said.contains(.daysOff) {
            week.close(week.closedDays, asRestDays: week.level == .aggressive)
        }
        var other = before
        other.setOther(week)
        if other != before { guess.say(.other) }
        if let days = guess.usualDays, min(WeekSettings.mostDaysAWeek, days) <= week.daysAWeek {
            guess.usualDays = nil
        }
        if week.allowsTwoWorkouts { guess.doublesUp = false }
        try save(week, leaving: guess)
    }

    /// With the real time once all of it is said, and before that with one that any week of the user's own is
    /// later than.
    fileprivate func save(
        _ week: WeekSettings, leaving guess: WeekGuess?, evenIfSame: Bool = false
    ) throws {
        guard let guess, !guess.parts.isEmpty else {
            return try week.save(self, guess: nil, evenIfSame: evenIfSame)
        }
        try at(WeekGuess.partlySaidAt) {
            try week.save(self, guess: guess, evenIfSame: evenIfSame)
        }
    }

    /// Returns whether that changed anything.
    fileprivate func save(_ week: WeekSettings, _ guess: WeekGuess) throws -> Bool {
        let before = try (reader.profile()?.body, reader.config()?.body.values)
        try week.save(self, guess: guess)
        let after = try (reader.profile()?.body, reader.config()?.body.values)
        return before != after
    }
}
