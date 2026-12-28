import Core
import Foundation

/// One invented week from `vectors/weeks.json`, gone through morning by morning: what the app picks and offers, and
/// what was done. The format is described in `vectors/README.md`.
public struct WeekStory: Decodable, Sendable {
    public struct Session: Decodable, Sendable {
        public let kind: WorkoutKind
        /// 1 is Monday. Only in the weeks before.
        public let weekday: Int?
        public let km: Double?
        public let minutes: Double?
        /// The work sets of a lift, and how many of them were hard ones for the legs.
        public let sets: Int?
        public let legSets: Int?
        public let effort: Double?
    }

    /// The weeks before, the same for every week in the file.
    public struct History: Decodable, Sendable {
        public let weeks: Int
        public let week: [Session]
        /// Once, in the last of them.
        public let also: [Session]
    }

    public struct Day: Decodable, Sendable {
        public let pick: WorkoutKind
        /// The lift is a light one, or has only the sets that are needed.
        public let light: Bool?
        public let sets: Int?
        /// What is there on top, if the user likes.
        public let offer: WorkoutKind?
        public let reason: String?
        /// What they then did. Nothing if left out.
        public let done: [Session]?
    }

    public let id: String
    public let level: TrainingLevel
    public let liked: [PlanConfig.Part]?
    public let onlyNeeded: [PlanConfig.Part]?
    /// Monday to Sunday.
    public let days: [Day]
    /// What everything that was done came to.
    public let load: Double

    /// Everything in the file.
    public struct File: Decodable, Sendable {
        let format: Int
        /// The Monday.
        public let start: String
        public let restDays: [Int]
        public let restActivity: PlanConfig.RestActivity
        public let usualLoad: Double
        public let history: History
        /// The recovery score of each morning, Monday to Sunday.
        public let scores: [Int]
        public let weeks: [WeekStory]

        public static func read(_ data: Data) throws -> File {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let file = try decoder.decode(File.self, from: data)
            guard file.format == 1, file.scores.count == 7, file.weeks.allSatisfy({ $0.days.count == 7 })
            else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unknown format"))
            }
            return file
        }
    }

    /// The week with its picks.
    public struct Lived: Sendable {
        public var picks: [Recommendation] = []
        /// Of the days from Monday to Sunday.
        public var load = 0.0
        /// What was known before the first of them.
        public let before: Core.History
    }

    /// - Parameter levelOn: Another level from a weekday on, as if the user had changed it that morning.
    public func live(in file: File, levelOn: (weekday: Int, level: TrainingLevel)? = nil) throws -> Lived {
        guard let monday = LocalDate(file.start), monday.weekday == 1 else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Not a Monday"))
        }
        var config = Config()
        config.plan.freeDays.removeAll { file.restDays.contains($0.weekday) }
        config.plan.restDays = file.restDays
        config.plan.restActivity = file.restActivity
        config.plan.level = level
        config.plan.liked = liked ?? []
        config.plan.onlyNeeded = onlyNeeded ?? []

        var history = Core.History(from: monday.adding(days: -89), through: monday, timeZone: "UTC")
        for week in 1...file.history.weeks {
            for session in file.history.week + (week == 1 ? file.history.also : []) {
                add(session, on: monday.adding(days: (session.weekday ?? 1) - 1 - 7 * week), to: &history)
            }
        }
        var lived = Lived(before: history)
        var week: SavedWeek?
        var past = PastPlan()
        for (offset, story) in days.enumerated() {
            let day = monday.adding(days: offset)
            if let levelOn, levelOn.weekday == offset + 1 {
                config.plan.level = levelOn.level
                config.version += 1
                // The app lays the week out anew after a change of the settings. What was done stays.
                (week, past.week, past.madeOn) = (nil, [], nil)
            }
            history.through = day
            var derived = derive(history, config: config)
            derived.recovery = RecoveryHistory(baselines: Self.baselines, recentNights: [], recentScores: [])
            var now = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
            now.lastNight = try Self.night(of: day, score: file.scores[offset])
            (now.week, now.past) = (week, past)
            let morning = decide(derived, now, config: config)
            lived.picks.append(morning)
            let plan = morning.week.days.filter { $0.day >= day }.flatMap { ahead in
                ahead.workouts.map { PlannedWorkout(ahead.day, $0.kind) }
            }
            // As first made: with what the first pick moved put back.
            let made = plan.map { planned in
                morning.changes.first { $0.kind == planned.kind && $0.to == planned.day }
                    .map { PlannedWorkout($0.from, $0.kind) } ?? planned
            }
            week = SavedWeek(
                start: monday, first: week?.first ?? made,
                latest: (week?.latest.filter { $0.day < day } ?? []) + plan)
            for session in story.done ?? [] { add(session, on: day, to: &history) }
            past.add(morning, config.plan)
        }
        let training = config.training
        func isInWeek(_ day: LocalDate) -> Bool { day >= monday }
        lived.load =
            history.runs.filter { isInWeek($0.day) }.reduce(0) { $0 + $1.load(training).value }
            + history.rides.filter { isInWeek($0.day) }.reduce(0) { $0 + $1.load(training).value }
            + history.lifts.filter { isInWeek($0.day) }.reduce(0) { $0 + $1.load(training).value }
            + history.walks.filter { isInWeek($0.day) }.reduce(0) { $0 + $1.load(training).value }
        return lived
    }

    private func add(_ session: Session, on day: LocalDate, to history: inout Core.History) {
        let id = "\(session.kind.rawValue)-\(day.year)-\(day.month)-\(day.day)"
        let effort = session.effort.map { Effort($0) }
        let minutes = session.minutes
        if let kind = session.kind.runKind {
            // Only the order of the times matters.
            let start = Date(
                timeIntervalSinceReferenceDate: Double(day.days(since: LocalDate("2026-01-01")!)) * 86_400)
            history.runs.append(
                Run(
                    id: id, day: day, start: start, minutes: minutes ?? 0, km: session.km ?? 0, kind: kind,
                    effort: effort))
        } else if session.kind == .lift {
            history.lifts.append(
                Lift(
                    id: id, day: day, minutes: minutes, sets: session.sets, effort: effort,
                    legs: .hardSets(session.legSets ?? 0)))
        } else if session.kind == .ride {
            history.rides.append(Ride(id: id, day: day, minutes: minutes ?? 0, effort: effort))
        } else if session.kind == .walk {
            history.walks.append(Walk(id: id, day: day, minutes: minutes ?? 0))
        }
    }

    private static let baselines = RecoveryBaselines(
        rmssd: Baseline(mean: 4, sd: 0.2, nights: 60), sdnn: nil,
        heartRate: Baseline(mean: 55, sd: 2, nights: 60),
        sleep: Baseline(mean: 7.5, sd: 0.6, nights: 60))

    /// A night that comes to this score, with the usual sleep.
    private static func night(of day: LocalDate, score: Int) throws -> NightValues {
        for step in -400...400 {
            let off = Double(step) / 100
            let night = NightValues(
                day: day, hoursAsleep: 7.5, rmssd: exp(4 + 0.2 * off), sdnn: nil,
                sleepingHeartRate: 55 - 2 * off)
            if RecoveryScore(night: night, baselines: baselines)?.value == score { return night }
        }
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "No night for \(score)"))
    }
}
