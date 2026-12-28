import Core
import Foundation

/// One invented day from `vectors/days.json`: what is known that morning, and the pick it must
/// give. The format is described in `vectors/README.md`.
public struct DayStory: Decodable, Sendable {
    public struct Session: Decodable, Sendable {
        public let kind: WorkoutKind
        /// 1 is Monday. Or `daysAgo`.
        public let weekday: Int?
        public let daysAgo: Int?
        public let km: Double?
        public let minutes: Double?
        /// Of a run or a walk. Left out if nobody rated it.
        public let effort: Double?
        /// A run that matched no plan and that nobody named, or a walk that the week didn't have.
        public let unplanned: Bool?
    }

    /// Another sport.
    public struct Other: Decodable, Sendable {
        public let daysAgo: Int
        public let minutes: Double
        /// Left out if nobody rated it.
        public let effort: Double?
    }

    public struct History: Decodable, Sendable {
        /// Full weeks like `week` before this one. The days before those had nothing.
        public let weeks: Int
        public let week: [Session]
        /// On top of those.
        public let also: [Session]?
        /// How many days before today are known. 89 if left out.
        public let knownDays: Int?
        /// What the user said their longest run of the past month was.
        public let statedLongestKm: Double?
    }

    public struct Settings: Decodable, Sendable {
        /// Sessions a week by kind. The Running mix if left out.
        public struct Week: Decodable, Sendable {
            public let long: Int?
            public let quality: Int?
            public let easy: Int?
            public let ride: Int?
            public let lift: Int?
            public let walk: Int?
        }

        public let mix: Week?
        /// The weekdays that are free. All of them if left out.
        public let free: [Int]?
        /// Weekdays with room for two sessions.
        public let two: [Int]?
        public let unit: DistanceUnit?
    }

    public struct Goal: Decodable, Sendable {
        public let intent: WeekTargets.Intent?
        public let weekKm: Double?
        public let longKm: Double?
    }

    public struct Race: Decodable, Sendable {
        public let km: Double
        /// It is on the Sunday of the last of this many weeks, this one included.
        public let weeks: Int
        public let targetSeconds: Int?
        /// Set today if left out.
        public let setDaysAgo: Int?
        public let riskAccepted: Bool?
    }

    public struct Night: Decodable, Sendable {
        public let hrv: Double
        public let usualHrv: Double
        /// Of the natural logs.
        public let hrvSd: Double
        public let heart: Double
        public let usualHeart: Double
        public let heartSd: Double
        public let hours: Double
        /// With this, sleep is part of the score. If left out, the usual isn't known yet.
        public let usualHours: Double?
        public let hoursSd: Double?
        /// The nights before, the latest first. If left out, they are unknown.
        public let hoursBefore: [Double]?
        public let yesterdayHrv: Double?
        public let yesterdayHeart: Double?
    }

    public struct Spot: Decodable, Sendable {
        public let openedDaysAgo: Int
        /// Days in it are counted from the day it was opened.
        public let story: PainStory
    }

    /// An emergency sign, and a doctor's OK since then, or only for easy training.
    public struct Emergency: Decodable, Sendable {
        public let daysAgo: Int
        public let clearedDaysAgo: Int?
        public let easyOnlyDaysAgo: Int?

        fileprivate func wellbeing(before day: LocalDate, midnight: Date) -> WellbeingDay {
            func at(_ ago: Int) -> Date { midnight.addingTimeInterval(Double(-ago) * 86_400 + 18_000) }
            let cleared = clearedDaysAgo.map {
                Report.Clearing(.doctor, day: day.adding(days: -$0), at: at($0))
            }
            let report = Report(
                at: at(daysAgo), deviceID: "phone", cleared: cleared,
                easyOnlySince: easyOnlyDaysAgo.map { day.adding(days: -$0) })
            return WellbeingDay(day: day.adding(days: -daysAgo), emergencies: [.chestPain: [report]])
        }
    }

    /// Sick from a day on, and the day that it had passed.
    public struct Sick: Decodable, Sendable {
        public let daysAgo: Int
        public let passedDaysAgo: Int?

        fileprivate func wellbeing(before day: LocalDate, midnight: Date) -> WellbeingDay {
            func at(_ ago: Int) -> Date { midnight.addingTimeInterval(Double(-ago) * 86_400 + 18_000) }
            let cleared = passedDaysAgo.map {
                Report.Clearing(.passed, day: day.adding(days: -$0), at: at($0))
            }
            return WellbeingDay(
                day: day.adding(days: -daysAgo), feel: FeelAnswer(.ill, at: at(daysAgo)),
                ill: [Report(at: at(daysAgo), deviceID: "phone", cleared: cleared)])
        }
    }

    /// One line of Change today.
    public struct Offered: Decodable, Hashable, Sendable {
        public let kind: WorkoutKind
        /// One of their own.
        public let own: Bool?
        /// Not for a run without a plan.
        public let km: Double?
        /// For a run without a plan, if it says one.
        public let mostKm: Double?
        public let light: Bool?
        /// What is against it.
        public let rule: String?

        public init(
            kind: WorkoutKind, own: Bool?, km: Double?, mostKm: Double?, light: Bool?, rule: String?
        ) {
            (self.kind, self.own, self.km) = (kind, own, km)
            (self.mostKm, self.light, self.rule) = (mostKm, light, rule)
        }
    }

    /// What isn't in Change today, and the rule that says why.
    public struct LeftOut: Decodable, Hashable, Sendable {
        public let kinds: [WorkoutKind]
        public let rule: String

        public init(kinds: [WorkoutKind], rule: String) { (self.kinds, self.rule) = (kinds, rule) }
    }

    public struct Expected: Decodable, Sendable {
        public let pick: WorkoutKind
        public let second: WorkoutKind?
        public let km: Double?
        public let minutes: Int?
        public let light: Bool?
        public let reason: String?
        public let rule: String?
        public let score: Int?
        /// Of the race.
        public let verdict: RaceVerdict?
        /// Monday to Sunday, done or planned. Two on a day are joined with a plus sign.
        public let week: [String]
        /// Minutes of the workouts still to come, by weekday.
        public let weekMinutes: [String: Int]?
        /// All of Change today, in the app's order.
        public let changeToday: [Offered]?
        public let leftOut: [LeftOut]?
        /// What to watch for in the body.
        public let safety: [String]?
    }

    public let id: String
    public let title: String
    public let today: String
    public let settings: Settings?
    public let goal: Goal?
    /// Instead of `goal`: the week's targets are worked out from it.
    public let race: Race?
    public let history: History
    /// The week as it was planned, Monday to Sunday, in the same words as in `expect`.
    public let plan: [String]?
    /// This week's finished sessions.
    public let soFar: [Session]?
    public let others: [Other]?
    public let night: Night?
    public let feel: Feel?
    public let spots: [Spot]?
    /// A sore spot was reported on the watch this morning, and isn't described yet.
    public let newSoreSpot: Bool?
    public let emergency: Emergency?
    public let sick: Sick?
    /// What the user chose under Change today.
    public let choice: WorkoutKind?
    public let expect: Expected

    /// Reads a whole file.
    public static func read(_ data: Data) throws -> [DayStory] {
        struct File: Decodable {
            let format: Int
            let days: [DayStory]
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(File.self, from: data)
        guard file.format == 1 else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unknown format"))
        }
        return file.days
    }

    /// What the app would pass to `decide` that morning.
    public func inputs() throws -> PickInputs {
        guard let day = LocalDate(today) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Not a date: \(today)"))
        }
        // Only the order of the times matters.
        let midnight = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var config = Config()
        if let mix = settings?.mix {
            config.plan.mix = Mix(
                long: mix.long ?? 0, quality: mix.quality ?? 0, easy: mix.easy ?? 0, ride: mix.ride ?? 0,
                lift: mix.lift ?? 0, walk: mix.walk ?? 0)
        }
        config.plan.freeDays = (settings?.free ?? Array(1...7)).map {
            PlanConfig.FreeDay(weekday: $0, allowsTwo: settings?.two?.contains($0) ?? false)
        }
        config.plan.unit = settings?.unit ?? .km

        var past = Core.History(
            from: day.adding(days: -(history.knownDays ?? 89)), through: day, timeZone: "UTC")
        past.statedLongestKm = history.statedLongestKm
        func add(_ sessions: [Session], weeksAgo: Int) {
            for session in sessions {
                let date =
                    session.daysAgo.map { day.adding(days: -$0) }
                    ?? day.weekStart.adding(days: (session.weekday ?? 1) - 1 - 7 * weeksAgo)
                let id = "\(session.kind.rawValue)-\(date.year)-\(date.month)-\(date.day)"
                let start = midnight.addingTimeInterval(Double(date.days(since: day)) * 86_400 + 61_200)
                let effort = session.effort.map { Effort($0) }
                let isPlanned = session.unplanned != true
                if let kind = session.kind.runKind {
                    let km = session.km ?? 5
                    // Another one that day is hours later, or it would be the same run recorded twice.
                    let before = past.runs.count { $0.day == date }
                    past.runs.append(
                        Run(
                            id: before == 0 ? id : "\(id)-\(before + 1)", day: date,
                            start: start.addingTimeInterval(Double(before) * 10_800),
                            minutes: session.minutes ?? km * 7, km: km, kind: isPlanned ? kind : nil,
                            effort: effort))
                } else if session.kind == .lift {
                    // From another app, and nobody answered "Did you train legs?".
                    past.lifts.append(
                        Lift(
                            id: id, day: date, minutes: session.minutes ?? 45, legs: .unknown,
                            isFromOtherApp: true))
                } else if session.kind == .ride {
                    past.rides.append(
                        Ride(id: id, day: date, minutes: session.minutes ?? 45, isPlanned: true))
                } else if session.kind == .walk {
                    past.walks.append(
                        Walk(
                            id: id, day: date, minutes: session.minutes ?? 30, effort: effort,
                            isPlanned: isPlanned))
                }
            }
        }
        for week in 0..<history.weeks { add(history.week, weeksAgo: week + 1) }
        add(history.also ?? [], weeksAgo: 0)
        add(soFar ?? [], weeksAgo: 0)
        past.others = others?.map {
            OtherWorkout(
                id: "other-\($0.daysAgo)", day: day.adding(days: -$0.daysAgo), minutes: $0.minutes,
                effort: $0.effort.map { Effort($0) })
        }
        past.pain = (spots ?? []).map { spot in
            spot.story.record(
                openedOn: day.adding(days: -spot.openedDaysAgo),
                midnight: midnight.addingTimeInterval(Double(-spot.openedDaysAgo) * 86_400),
                through: spot.openedDaysAgo)
        }
        past.wellbeing.days =
            [
                emergency?.wellbeing(before: day, midnight: midnight),
                sick?.wellbeing(before: day, midnight: midnight),
            ].compactMap(\.self)
        past.targets = goal.map {
            var targets = WeekTargets($0.intent)
            targets.weekKm = $0.weekKm
            targets.longKm = $0.longKm
            return targets
        }

        past.race = race.map {
            var goal = RaceGoal(
                km: $0.km, day: day.weekStart.adding(days: 7 * $0.weeks - 1),
                targetSeconds: $0.targetSeconds, setOn: day.adding(days: -($0.setDaysAgo ?? 0)))
            goal.riskAccepted = $0.riskAccepted ?? false
            return goal
        }

        var derived = derive(past, config: config)
        var now = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
        if let night {
            let baselines = RecoveryBaselines(
                rmssd: Baseline(mean: log(night.usualHrv), sd: night.hrvSd, nights: 60), sdnn: nil,
                heartRate: Baseline(mean: night.usualHeart, sd: night.heartSd, nights: 60),
                sleep: night.usualHours.map { Baseline(mean: $0, sd: night.hoursSd ?? 0, nights: 60) })
            let before = night.yesterdayHrv.flatMap { hrv in
                RecoveryScore(
                    night: NightValues(
                        day: day.adding(days: -1), hoursAsleep: night.hoursBefore?.first, rmssd: hrv,
                        sdnn: nil, sleepingHeartRate: night.yesterdayHeart ?? night.usualHeart),
                    baselines: baselines)
            }
            derived.recovery = RecoveryHistory(
                baselines: baselines,
                recentNights: (night.hoursBefore ?? []).enumerated().map { index, hours in
                    NightValues(
                        day: day.adding(days: -1 - index), hoursAsleep: hours, rmssd: nil, sdnn: nil,
                        sleepingHeartRate: nil)
                },
                recentScores: before.map { [$0] } ?? [])
            now.lastNight = NightValues(
                day: day, hoursAsleep: night.hours, rmssd: night.hrv, sdnn: nil,
                sleepingHeartRate: night.heart)
        }
        if let feel {
            now.wellbeing = [
                WellbeingDay(day: day, feel: FeelAnswer(feel, at: midnight.addingTimeInterval(25_200)))
            ]
        }
        now.hasNewSoreSpot = newSoreSpot ?? false
        now.choice = choice.map { Choice($0) }
        now.week = plan.map { plan in
            let workouts = plan.enumerated().flatMap { offset, kinds in
                kinds.split(separator: "+").compactMap { WorkoutKind(rawValue: String($0)) }.filter {
                    $0 != .rest
                }
                .map { PlannedWorkout(day.weekStart.adding(days: offset), $0) }
            }
            return SavedWeek(start: day.weekStart, first: workouts, latest: workouts)
        }
        return PickInputs(DaySnapshot(derived, config: config), now)
    }
}
