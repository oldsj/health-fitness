import Core
import Foundation
import Store

// Until December 27, 2026 the app asked "You usually run 3 times, lift once, and walk 4 times. Keep that?", and the
// same about the days, the time on them and the long run. A yes counted as the user's own word for good, so such a week
// never followed them again. Nobody is asked that any more, and those answers don't count any more either.

extension WeekGuess {
    /// In the saved settings, once their old answers were looked at. It stays there with every later change.
    static let checkedKey = "oldAnswersChecked"
    static let followed: Set<Part> = [.mix, .daysOff, .time, .longRunDay, .lengths]

    fileprivate init(followingAllBut said: Set<Part>) {
        self.init(parts: Self.followed.subtracting(said), weeks: 0)
        self.said = said
    }

    /// The app has known the lengths as a part since it stopped asking. So whatever was said about a guess with them
    /// was changed by hand.
    fileprivate var isFromAfterTheQuestions: Bool { parts.union(said).contains(.lengths) }
}

extension Reader {
    /// There is a week whose old answers nobody has looked at yet: from before this version, or from a copy or
    /// another phone.
    public func hasOldAnswers() throws -> Bool {
        try config().map { $0.body.values[WeekGuess.checkedKey] == nil } ?? false
    }

    /// The mark of a week that is no longer the user's own where they only said yes to it. `before` itself if there is
    /// nothing to free.
    ///
    /// Every version of the settings is kept, so for most parts it shows whether the user changed something. The
    /// time on the days is in the profile, which has only its last version. There a day with less time than the app
    /// ever gives was set by hand, and a day that they keep free, and not as a usual rest day, is never opened.
    func guessWithoutOldAnswers(_ week: WeekSettings, _ before: WeekGuess?, locale: Locale) throws
        -> WeekGuess?
    {
        var own = try setByHand()
        let new = WeekSettings(locale: locale)
        if zip(week.minutes, new.minutes).contains(where: { $0 > 0 && $0 < $1 }) { own.insert(.time) }
        if !week.restDays.isSuperset(of: week.closedDays) { own.insert(.daysOff) }
        // The time on the days says which ones have none too.
        if own.contains(.time) { own.insert(.daysOff) }

        let said = (before?.said ?? WeekGuess.followed).intersection(WeekGuess.followed)
        guard !said.isSubset(of: own) else { return before }
        var guess = WeekGuess(followingAllBut: said.intersection(own))
        // A yes could bring in more days, or two workouts on one. That stays.
        if before?.said.contains(.other) == true || week.hasOther(than: new) { guess.said.insert(.other) }
        if guess.said.contains(.daysOff) { guess.daysOff = before?.daysOff ?? Array(1...7) }
        (guess.eased, guess.changed) = (before?.eased, before?.changed)
        return guess
    }

    /// The parts that are the user's own in the settings that count, and that they changed at some time. A yes left them
    /// as they were.
    private func setByHand() throws -> Set<WeekGuess.Part> {
        guard let current = try config() else { return [] }
        let all = try all(Store::Config.self).filter { $0.body.version <= current.body.version }.sorted {
            ($0.body.version, $0.editedAt) < ($1.body.version, $1.editedAt)
        }
        var own: [RecordID: Set<WeekGuess.Part>] = [:]
        for (index, config) in all.enumerated() {
            let guess = WeekGuess(json: config.body.values[WeekGuess.key])
            // What it was made from: the one before on the same phone, or a later one that came in from elsewhere.
            // Nobody knows which, and a yes to either is one.
            let earlier = all[..<index].filter { $0.body.version < config.body.version }
            let bases = [
                earlier.last { $0.deviceID == config.deviceID },
                earlier.filter { $0.editedAt < config.editedAt }.max { $0.editedAt < $1.editedAt },
            ].compactMap(\.self)
            own[config.id] = WeekGuess.followed.filter { part in
                guard guess == nil || guess?.said.contains(part) == true else { return false }
                return bases.allSatisfy { base in
                    own[base.id]?.contains(part) == true || config.body.isChanged(part, from: base.body)
                }
            }
        }
        return own[current.id] ?? []
    }
}

extension Store::Config {
    fileprivate func isChanged(_ part: WeekGuess.Part, from old: Self) -> Bool {
        switch part {
        case .mix: self["plan", "mix"] != old["plan", "mix"]
        case .longRunDay: self["plan", "longRunDays"] != old["plan", "longRunDays"]
        case .lengths:
            [("plan", "rideMinutes"), ("plan", "walkMinutes"), ("lifting", "minutes")].contains {
                self[$0.0, $0.1] != old[$0.0, $0.1]
            }
        // Not in here.
        case .time, .daysOff, .other:
            WeekGuess(json: old.values[WeekGuess.key]).map {
                $0.isFromAfterTheQuestions && !$0.said.contains(part)
            } ?? false
        }
    }

    private subscript(section: String, name: String) -> JSON? {
        if case .object(let fields) = values[section] { fields[name] } else { nil }
    }
}

extension WeekSettings {
    fileprivate func hasOther(than new: WeekSettings) -> Bool {
        var week = new
        week.setOther(self)
        return week != new
    }
}

extension Known {
    /// The past shows a usual week, so there is something to follow.
    public var showsUsualWeek: Bool {
        if case .week = history.usualWeek(config.training, asOf: today.weekStart) { true } else { false }
    }
}

extension WeekGuess? {
    /// Some part of the week is the user's own, and could follow what they do.
    public var hasOwnParts: Bool { self.map { !$0.said.isDisjoint(with: WeekGuess.followed) } ?? true }
}

extension Writer {
    func markOldAnswersChecked() throws {
        var values = try reader.config()?.body.values ?? [:]
        values[WeekGuess.checkedKey] = .bool(true)
        try saveConfig(values)
    }

    /// The user wants the week to follow what they do again: all of it that the past can say something about. The rest
    /// of what they changed on the page is saved. `Store.guessWeek` then makes the week.
    public func followPast(_ week: WeekSettings, changedFrom before: WeekSettings, locale: Locale) throws {
        try save(week, changedFrom: before)
        guard let week = try WeekSettings(reader) else { return }
        let old = try reader.weekGuess()
        var guess = WeekGuess(followingAllBut: [])
        if old?.said.contains(.other) == true || week.hasOther(than: WeekSettings(locale: locale)) {
            guess.said = [.other]
        }
        guess.eased = old?.eased
        // It is their word, so it counts from now, also against an older copy.
        try week.save(self, guess: guess, evenIfSame: true)
    }
}
