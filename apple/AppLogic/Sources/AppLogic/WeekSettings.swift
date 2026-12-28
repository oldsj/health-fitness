import Core
import Foundation
import Store

/// How many workouts of each kind a week holds.
public struct WeekMix: Hashable, Codable, Sendable {
    public var long = 0
    public var quality = 0
    public var easy = 0
    public var ride = 0
    public var lift = 0
    public var walk = 0

    public init(long: Int = 0, quality: Int = 0, easy: Int = 0, ride: Int = 0, lift: Int = 0, walk: Int = 0) {
        self.long = long
        self.quality = quality
        self.easy = easy
        self.ride = ride
        self.lift = lift
        self.walk = walk
    }

    public var runs: Int { long + quality + easy }
    /// Walks aren't training days.
    public var training: Int { runs + ride + lift }
    public var isEmpty: Bool { training + walk == 0 }
}

/// The five weeks to choose from when the past shows none. None is chosen in advance.
public enum StartingMix: String, Hashable, Sendable, CaseIterable {
    case getMoving, strength, bitOfBoth, riding, running

    /// - Parameter rides: For a bit of both, rides instead of runs.
    public func mix(rides: Bool = false) -> WeekMix {
        switch self {
        case .getMoving: WeekMix(lift: 2, walk: 3)
        case .strength: WeekMix(lift: 3)
        case .bitOfBoth: rides ? WeekMix(ride: 2, lift: 2, walk: 1) : WeekMix(easy: 2, lift: 2, walk: 1)
        case .riding: WeekMix(ride: 3, lift: 2)
        case .running: WeekMix(long: 1, quality: 1, easy: 1, lift: 2)
        }
    }
}

/// Everything the app asks about the week and the settings screen changes. Free days, units and the heart rate
/// limit are saved in the profile. The rest is saved as settings of the engine, in the sections and under the
/// names that Core's `Config` reads: `plan` and `lifting`.
public struct WeekSettings: Hashable, Sendable {
    public typealias DistanceUnit = Profile.DistanceUnit
    public typealias WeightUnit = Profile.WeightUnit
    public enum DayOff: String, Hashable, Sendable, CaseIterable { case nothing, walk, ride }

    /// Minutes free on each day, Monday first. 0 is not free: nothing is ever planned there, but for a day
    /// in `restDays`.
    public var minutes = [60, 60, 60, 60, 60, 120, 120]
    /// Days that the user usually rests on, but can use after a missed one. 1 is Monday. One with minutes
    /// isn't a rest day, whatever is in here.
    public var restDays: Set<Int> = []
    /// After a missed day the week is laid out anew, and the next usual rest day is open. If not, everything
    /// keeps its day.
    public var daysCanMove = true
    public var allowsTwoWorkouts = false
    public var mix = WeekMix()
    public var daysAWeek = Self.usualDays
    static let usualDays = 5
    /// The most that the settings offer.
    public static let mostDaysAWeek = 6
    /// How much activity a day and a week hold.
    public var level = TrainingLevel.normal
    /// What the user said about a kind of workout. Most have nothing here.
    public var marks: [PlanConfig.Part: Mark] = [:]
    public enum Mark: Hashable, Sendable { case liked, onlyNeeded }
    /// 1 is Monday. More than one means any of them.
    public var longRunDays = [6, 7]
    /// The weekdays on which the user mostly does each kind, from their past. Nobody sets them, and everything else
    /// goes before them.
    var usualDays: [WorkoutKind: [Int]] = [:]
    public var dayOff = DayOff.nothing
    public var rideMinutes = 45
    public var walkMinutes = 30
    public var liftMinutes = 40
    public var ridesForRuns = false
    public var heartRateLimit: Int?
    public var liftsTrainLegs: Bool?
    public var distanceUnit: DistanceUnit
    public var weightUnit: WeightUnit

    public init(locale: Locale) {
        distanceUnit = locale.measurementSystem == .metric ? .km : .mi
        weightUnit = locale.measurementSystem == .us ? .lb : .kg
    }

    public var freeDays: Int { minutes.count { $0 > 0 } }

    /// Workouts that have no day of their own in this week, or 0.
    public var workoutsTooMany: Int { max(0, mix.training - min(freeDays, mostDays)) }

    /// Training days a week at most, on this level.
    public var mostDays: Int { level.trainDays(daysAWeek) }

    public var isPossible: Bool { !mix.isEmpty && freeDays > 0 }

    /// Takes over what the past says nothing about. The level, the marks and whether lifts train legs count by
    /// themselves.
    mutating func setOther(_ week: WeekSettings) {
        (daysAWeek, allowsTwoWorkouts, dayOff) = (week.daysAWeek, week.allowsTwoWorkouts, week.dayOff)
        (daysCanMove, ridesForRuns) = (week.daysCanMove, week.ridesForRuns)
        (heartRateLimit, distanceUnit, weightUnit) = (week.heartRateLimit, week.distanceUnit, week.weightUnit)
    }

    // MARK: Saving

    /// `nil` before the past was first read. After that it can still be open.
    public init?(_ reader: Reader) throws {
        guard let profile = try reader.profile()?.body else { return nil }
        distanceUnit = profile.distanceUnit
        weightUnit = profile.weightUnit
        heartRateLimit = profile.hrCeiling
        liftsTrainLegs = profile.liftsTrainLegs
        minutes = (1...7).map { day in profile.weekPattern.first { $0.weekday == day }?.minutes ?? 0 }
        allowsTwoWorkouts = profile.weekPattern.contains(where: \.twoSessionsOK)

        let saved = try reader.config()?.body.values ?? [:]
        func value<Value: FieldValue>(_ section: String, _ key: String, _ usual: Value) throws -> Value {
            try saved.value(section, key, usual)
        }
        let counts = try value("plan", "mix", [String: Int]())
        mix = WeekMix(
            long: counts["long"] ?? 0, quality: counts["quality"] ?? 0, easy: counts["easy"] ?? 0,
            ride: counts["ride"] ?? 0, lift: counts["lift"] ?? 0, walk: counts["walk"] ?? 0)
        daysAWeek = try value("plan", "maxTrainDays", daysAWeek)
        (level, marks) = try saved.levelAndMarks()
        restDays = Set(try value("plan", "restDays", [Int]()).filter((1...7).contains))
        daysCanMove = try value("plan", "daysCanMove", daysCanMove)
        longRunDays = try value("plan", "longRunDays", longRunDays)
        for (name, days) in try value("plan", "usualDays", [String: [Int]]()) {
            if let kind = WorkoutKind(rawValue: name) { usualDays[kind] = days.filter((1...7).contains) }
        }
        dayOff = DayOff(rawValue: try value("plan", "restActivity", dayOff.rawValue)) ?? .nothing
        rideMinutes = try value("plan", "rideMinutes", rideMinutes)
        walkMinutes = try value("plan", "walkMinutes", walkMinutes)
        ridesForRuns = try value("plan", "ridesForRuns", ridesForRuns)
        liftMinutes = try value("lifting", "minutes", liftMinutes)
    }

    /// As the user's own.
    public func save(_ writer: Writer) throws { try save(writer, guess: nil, evenIfSame: false) }

    /// - Parameter evenIfSame: The user has said it again, so it counts from now. That goes too for the last part of a
    ///   guess: a copy from before must not replace what they kept as it was.
    func save(_ writer: Writer, guess: WeekGuess?, evenIfSame: Bool = false) throws {
        let evenIfSame = try evenIfSame || guess == nil && writer.reader.weekGuess() != nil
        try writer.save(
            Profile(
                distanceUnit: distanceUnit, weightUnit: weightUnit, hrCeiling: heartRateLimit,
                liftsTrainLegs: liftsTrainLegs,
                weekPattern: minutes.enumerated().filter { $0.element > 0 }.map {
                    .init(weekday: $0.offset + 1, minutes: $0.element, twoSessionsOK: allowsTwoWorkouts)
                }), evenIfSame: evenIfSame)
        // On top of what is there, so a setting that this screen doesn't know stays.
        var values = try writer.reader.config()?.body.values ?? [:]
        let counts = [
            "long": mix.long, "quality": mix.quality, "easy": mix.easy, "ride": mix.ride, "lift": mix.lift,
            "walk": mix.walk,
        ]
        var plan = values.section("plan")
        plan["mix"] = counts.json
        plan["maxTrainDays"] = daysAWeek.json
        plan["level"] = level.rawValue.json
        for (key, mark) in [("liked", Mark.liked), ("onlyNeeded", .onlyNeeded)] {
            plan[key] = marks.filter { $0.value == mark }.map(\.key.rawValue).sorted().json
        }
        let closed = restDays.filter { minutes[$0 - 1] == 0 }.sorted()
        plan["restDays"] = closed.json
        plan["daysCanMove"] = daysCanMove.json
        plan["longRunDays"] = longRunDays.json
        plan["usualDays"] =
            Dictionary(uniqueKeysWithValues: usualDays.map { ($0.key.rawValue, $0.value) }).json
        plan["restActivity"] = dayOff.rawValue.json
        plan["rideMinutes"] = rideMinutes.json
        plan["walkMinutes"] = walkMinutes.json
        plan["ridesForRuns"] = ridesForRuns.json
        var lifting = values.section("lifting")
        lifting["minutes"] = liftMinutes.json
        values["plan"] = .object(plan)
        values["lifting"] = .object(lifting)
        values[WeekGuess.key] = guess?.json
        try writer.saveConfig(values, evenIfSame: evenIfSame)
    }
}

extension [String: JSON] {
    fileprivate func section(_ name: String) -> [String: JSON] {
        if case .object(let section) = self[name] { section } else { [:] }
    }

    fileprivate func value<Field: FieldValue>(_ section: String, _ key: String, _ usual: Field) throws
        -> Field
    {
        guard let json = self.section(section)[key] else { return usual }
        guard let value = Field(json: json) else { throw StoreError.damaged("config: \(section).\(key)") }
        return value
    }

    /// The level and the marks in the saved settings. Only a newer app can have saved one that this one doesn't know.
    /// That is never Normal by accident, and nothing is damaged: the app has to be updated.
    func levelAndMarks() throws -> (level: TrainingLevel, marks: [PlanConfig.Part: WeekSettings.Mark]) {
        func known<Name: RawRepresentable<String>>(_ name: String) throws -> Name {
            guard let value = Name(rawValue: name) else { throw StoreError.fromNewerApp }
            return value
        }
        let level: TrainingLevel = try known(value("plan", "level", TrainingLevel.normal.rawValue))
        var marks: [PlanConfig.Part: WeekSettings.Mark] = [:]
        for (key, mark) in [("liked", WeekSettings.Mark.liked), ("onlyNeeded", .onlyNeeded)] {
            for name in try value("plan", key, [String]()) { marks[try known(name)] = mark }
        }
        return (level, marks)
    }
}
