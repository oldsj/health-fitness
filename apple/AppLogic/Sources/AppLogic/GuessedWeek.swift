import Core
import Foundation
import Store

// The week that the app starts with, before the user has said anything about it: what their past shows. It is
// saved like any other week, because the rules on both devices plan with it, and marked as a guess.

/// What in the saved week the user hasn't said yet.
public struct WeekGuess: Hashable, Sendable {
    public enum Part: String, Hashable, Sendable, CaseIterable, Identifiable {
        /// How many of each kind.
        case mix
        /// The one or two days that they usually don't train on. Until they say what those are, all days are free.
        case daysOff
        /// The days, and the time on them. The past can't say how much time there is, only how much they used.
        case time
        /// Only when the past names one.
        case longRunDay

        public var id: Self { self }
    }

    public var parts: Set<Part>
    /// The ones that the user has said by now.
    public internal(set) var said: Set<Part> = []
    /// How many weeks of the past it comes from. 0 if they say nothing of a usual week.
    public var weeks: Int
    /// What they really do beyond what the app plans by itself: more than 5 days a week, and two workouts on one
    /// day. The question says it, and only a yes brings it into the week.
    public var usualDays: Int?
    public var doublesUp = false
    /// 1 is Monday. Not empty while the question about them is open.
    public var daysOff: [Int] = []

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
        if case .array(let days) = fields["off"] {
            daysOff = days.compactMap(Int.init(json:)).filter((1...7).contains)
        }
    }

    var json: JSON {
        var fields: [String: JSON] = [
            "parts": parts.map(\.rawValue).sorted().json, "weeks": weeks.json,
        ]
        if !said.isEmpty { fields["said"] = said.map(\.rawValue).sorted().json }
        if let usualDays { fields["days"] = usualDays.json }
        if doublesUp { fields["two"] = .bool(true) }
        if !daysOff.isEmpty { fields["off"] = daysOff.json }
        return .object(fields)
    }

    /// The user has said this part. Whoever says how much time each day has, says which ones have none too.
    mutating func say(_ part: Part) {
        parts.remove(part)
        said.insert(part)
        if part == .time, parts.remove(.daysOff) != nil { said.insert(.daysOff) }
    }
}

extension Reader {
    /// `nil` once the user has said all of it, and before there is a week.
    public func weekGuess() throws -> WeekGuess? {
        WeekGuess(json: try config()?.body.values[WeekGuess.key])
    }
}

extension WeekSettings {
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

    /// What the past shows, on top of what a new week has: 5 days, with one workout on each.
    init(_ usual: UsualWeek, locale: Locale) {
        self.init(locale: locale)
        mix = WeekMix(usual)
        if let days = usual.longRun?.weekdays, !days.isEmpty { longRunDays = days }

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

extension Store {
    /// Starts the week from what is known by now, or puts a better guess in the place of the last one. It never
    /// touches a week that the user has said anything about. Without a usual week it saves one with nothing in
    /// it, which the rules never plan with (`Known.hasWeek`).
    ///
    /// Before all that the rules look at is in, nothing says what is usual (`Known.isPastRead`), so a guess never
    /// changes under the user. Returns whether something changed, and `known` is out of date then.
    @discardableResult
    public func guessWeek(_ known: Known, locale: Locale) throws -> Bool {
        let usual = known.history.usualWeek(known.config.training)
        var isNew = false
        try write(now: WeekGuess.savedAt) { writer in
            let saved = try WeekSettings(writer.reader)
            guard saved?.isOpen != false else { return }
            var week: WeekSettings
            var guess: WeekGuess
            switch usual {
            case .week(let usual):
                week = WeekSettings(usual, locale: locale)
                let namesDay = week.mix.long > 0 && usual.longRun?.weekdays.isEmpty == false
                guess = WeekGuess(
                    parts: namesDay ? [.mix, .time, .longRunDay] : [.mix, .time], weeks: usual.weeks)
                if usual.trainingDays > week.daysAWeek { guess.usualDays = usual.trainingDays }
                guess.doublesUp = usual.doubleDays > 0
                guess.daysOff = usual.daysOff
                if !usual.daysOff.isEmpty { guess.parts.insert(.daysOff) }
            case .unknown:
                guard saved == nil else { return }
                week = WeekSettings(locale: locale)
                guess = WeekGuess(parts: [.time], weeks: 0)
            }
            // The past says nothing about these, and the user may have.
            if let saved { (week.level, week.marks) = (saved.level, saved.marks) }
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
                // More than the app plans by itself was in the question.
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
                week.daysAWeek = self.week.daysAWeek
                week.dayOff = self.week.dayOff
            case .longRunDay: week.longRunDays = self.week.longRunDays
            }
        }
        week.liftsTrainLegs = self.week.liftsTrainLegs ?? week.liftsTrainLegs
        if self.week.level != .normal { week.level = self.week.level }
        week.marks.merge(self.week.marks) { _, here in here }
        // There is one answer for the gym and the week.
        if hasGym, let unit = try writer.reader.gymUnit() { week.weightUnit = unit }
        try writer.save(week, leaving: guess, evenIfSame: true, saysRestDays: parts.contains(.daysOff))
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
        try save(week, leaving: guess, saysRestDays: part == .daysOff || part == .time)
    }

    /// With the real time once all of it is said, and before that with one that any week of the user's own is
    /// later than.
    fileprivate func save(
        _ week: WeekSettings, leaving guess: WeekGuess?, evenIfSame: Bool = false, saysRestDays: Bool
    ) throws {
        guard let guess, !guess.parts.isEmpty else {
            return try week.save(self, evenIfSame: evenIfSame, saysRestDays: saysRestDays)
        }
        try at(WeekGuess.partlySaidAt) {
            try week.save(self, guess: guess, evenIfSame: evenIfSame, saysRestDays: saysRestDays)
        }
    }

    /// Returns whether that changed anything.
    fileprivate func save(_ week: WeekSettings, _ guess: WeekGuess) throws -> Bool {
        let before = try (reader.profile()?.body, reader.config()?.body.values)
        try week.save(self, guess: guess, saysRestDays: false)
        let after = try (reader.profile()?.body, reader.config()?.body.values)
        return before != after
    }
}
