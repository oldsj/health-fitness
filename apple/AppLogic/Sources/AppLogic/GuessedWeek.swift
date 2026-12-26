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
        /// The days, and the time on them. The past can't say how much time there is, only how much they used.
        case time
        /// Only when the past names one.
        case longRunDay

        public var id: Self { self }
    }

    public var parts: Set<Part>
    /// How many weeks of the past it comes from. 0 if they say nothing of a usual week.
    public var weeks: Int
    /// All that the rules look at was in by then, so it doesn't change any more by itself.
    public internal(set) var isWhole: Bool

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
        parts = Set(names.compactMap { String(json: $0).flatMap(Part.init) })
        weeks = fields["weeks"].flatMap(Int.init(json:)) ?? 0
        isWhole = fields["whole"] == .bool(true)
        if parts.isEmpty { return nil }
    }

    var json: JSON {
        .object([
            "parts": parts.map(\.rawValue).sorted().json, "weeks": weeks.json, "whole": .bool(isWhole),
        ])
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

    /// What the past shows, on top of what a new week has.
    init(_ usual: UsualWeek, locale: Locale) {
        self.init(locale: locale)
        mix = WeekMix(usual)
        daysAWeek = min(6, max(daysAWeek, mix.training))
        // They can only have done that many with two on a day.
        allowsTwoWorkouts = mix.training > daysAWeek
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
    /// Call it after each part of the past. Returns whether something changed, and `known` is out of date then.
    @discardableResult
    public func guessWeek(_ known: Known, health: HealthImport.Progress, locale: Locale) throws -> Bool {
        let isWhole = health.lastRead != nil
        let usual = known.history.usualWeek(known.config.training)
        var isNew = false
        try write(now: WeekGuess.savedAt) { writer in
            if let saved = try WeekSettings(writer.reader), !saved.isOpen {
                let guess = try writer.reader.weekGuess()
                // Once all is in, it doesn't change under the user from one week to the next.
                guard let guess, guess.parts.contains(.mix), !guess.isWhole else { return }
            }
            let (week, guess): (WeekSettings, WeekGuess)
            switch usual {
            case .week(let usual):
                week = WeekSettings(usual, locale: locale)
                let namesDay = week.mix.long > 0 && usual.longRun?.weekdays.isEmpty == false
                guess = WeekGuess(
                    parts: namesDay ? [.mix, .time, .longRunDay] : [.mix, .time], weeks: usual.weeks,
                    isWhole: isWhole)
            case .unknown:
                // A guess from before is still the best there is.
                guard try WeekSettings(writer.reader) == nil else { return }
                week = WeekSettings(locale: locale)
                guess = WeekGuess(parts: [.time], weeks: 0, isWhole: isWhole)
            }
            isNew = try writer.save(week, guess)
        }
        return isNew
    }

    /// Saves what the user said about one part of the week, or about something that is no guess. What they
    /// haven't said stays marked. `WeekSettings.save` is for all of it at once.
    public func save(_ week: WeekSettings, saying part: WeekGuess.Part? = nil, now: Date) throws {
        var guess = try read { try $0.weekGuess() }
        if let part { guess?.parts.remove(part) }
        guard let guess, !guess.parts.isEmpty else {
            try write(now: now) { try week.save($0) }
            return
        }
        try write(now: WeekGuess.partlySaidAt) { _ = try $0.save(week, guess) }
    }
}

extension Writer {
    /// Returns whether that changed anything.
    fileprivate func save(_ week: WeekSettings, _ guess: WeekGuess) throws -> Bool {
        let before = try (reader.profile()?.body, reader.config()?.body.values)
        try week.save(self, guess: guess)
        let after = try (reader.profile()?.body, reader.config()?.body.values)
        return before != after
    }
}
