import Core
import Foundation
import Store

/// The past, from Apple Health. For the opening of the app, which needs nothing from the user before it, and for
/// every time after that, when only what is new is read.
///
/// First `readRecent`, then `readOlder` in the background. Both can stop anywhere, and the next time goes on.
/// `found` says at any time what is here so far.
public struct PastImport: Sendable {
    private let recent: HealthImport
    private let nights: NightImport
    private let older: OlderImport
    private let days: DayImport?
    private let store: Store
    private let file: LocalStateFile

    /// - Parameter days: Where the values of each day and kind come from. Without it there are none.
    public init(
        into store: Store, workouts: any HealthSource, nights: any NightSource, days: (any DaySource)? = nil,
        file: LocalStateFile, own: String? = Bundle.main.bundleIdentifier
    ) {
        self.days = days.map { DayImport(into: store, from: $0, file: file) }
        recent = HealthImport(into: store, from: workouts, file: file, own: own)
        self.nights = NightImport(into: store, from: nights, file: file)
        older = OlderImport(into: store, workouts: workouts, nights: nights, file: file, own: own)
        self.store = store
        self.file = file
    }

    /// Everything that the pick looks at: 90 days of workouts, the newest week first, and then 80 nights.
    ///
    /// - Parameters:
    ///   - hasNights: Whether the user was asked for sleep. Reading it is an error before that.
    ///   - onPart: Called after each part, when `found` says more. With the time that the workouts got back to,
    ///     and `nil` after nights.
    public func readRecent(
        now: Date, in timeZone: TimeZone, hasNights: Bool = true,
        onPart: @Sendable (Date?) async -> Void = { _ in }
    ) async throws {
        var problem: (any Error)?
        do { try await recent.run(now: now, in: timeZone, byWeek: true, onPart: onPart) } catch {
            problem = error
        }
        // One of the two can work without the other.
        if hasNights {
            do { try await nights.run(now: now, in: timeZone) { _ in await onPart(nil) } } catch {
                problem = problem ?? error
            }
        }
        if let problem { throw problem }
    }

    /// Everything before that, and a value a day of every other kind. It does nothing until `readRecent` has got
    /// through once.
    ///
    /// - Parameter isWake: Health woke the app, and nobody is looking. What is only for the screens waits.
    public func readOlder(
        now: Date, in timeZone: TimeZone, isWake: Bool = false,
        onPart: @Sendable (OlderImport.Part) async -> Void = { _ in }
    ) async throws {
        try await older.run(now: now, in: timeZone, with: days, isWake: isWake, onPart: onPart)
    }

    public func found(now: Date, in timeZone: TimeZone) throws -> PastFound {
        try store.read { try PastFound($0, file.state, now: now, in: timeZone) }
    }
}

/// What is here of the past so far. It needs no week or other setting of the user.
public struct PastFound: Equatable, Sendable {
    public enum Stage: Int, Comparable, Sendable {
        /// Nothing was read yet.
        case waiting
        /// The newest month of workouts is in, so the app has something to show. More follows by itself.
        case usable
        /// All that the pick looks at is in.
        case recent
        /// Everything that Health has.
        case everything

        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    public let stage: Stage
    /// A workout that two apps saved counts once.
    public let workouts: [HealthWorkout.Kind: Int]
    public let nights: Int
    /// The day of the oldest workout or night that is here.
    public let firstDay: LocalDate?
    /// Every workout from this day on was read. `nil` until the last 90 days are in.
    public let readBackTo: LocalDate?
    public let usualWeek: UsualWeek.Guess
    /// Of the last 30 days, with the day it was on.
    public let longestRun: LongestRun?

    public struct LongestRun: Equatable, Sendable {
        public let km: Double
        public let day: LocalDate
    }

    /// All of Health was read and nothing is in it. It never says whether that is because the user didn't allow
    /// it, so the app has to name both.
    public var isNothing: Bool { stage == .everything && !hasAny }
    public var hasAny: Bool { !workouts.isEmpty || nights > 0 }

    init(_ reader: Reader, _ state: LocalState, now: Date, in timeZone: TimeZone) throws {
        let health = state.health
        stage =
            if health.monthsDone == 0 {
                .waiting
            } else if health.lastRead == nil || health.nights?.lastRead == nil {
                .usable
            } else if state.older?.finishedAt == nil {
                .recent
            } else { .everything }
        readBackTo = state.older?.workoutsFrom

        let past = try reader.past()
        workouts = Dictionary(
            uniqueKeysWithValues: past.workouts.compactMap { type, count in
                HealthWorkout.Kind(rawValue: type).map { ($0, count) }
            })
        nights = past.nights
        firstDay = past.from?.date

        let known = try Known(reader, health: health, now: now, in: timeZone)
        usualWeek = known.history.usualWeek(known.config.training)
        let lately = known.history.runs.filter { $0.km > 0 && known.today.days(since: $0.day) < 30 }
        longestRun = lately.max { ($0.km, $1.day) < ($1.km, $0.day) }.map {
            LongestRun(km: $0.km, day: $0.day)
        }
    }
}

extension WeekMix {
    /// To start from when the user keeps their usual week. Whether a fast run was meant to be one isn't known,
    /// so every run that isn't the long one is an easy one here. No more of anything than the settings offer.
    public init(_ week: UsualWeek) {
        let long = week.longRun?.count ?? 0
        self.init(
            long: long, easy: min(6, max(0, (week.runs?.count ?? 0) - long)),
            ride: min(6, week.rides?.count ?? 0),
            lift: min(3, week.lifts?.count ?? 0), walk: min(7, week.walks?.count ?? 0))
    }
}

/// One whole week of the past, which the opening puts together from its days.
public struct PastWeek: Hashable, Identifiable, Sendable {
    /// A Monday.
    public let start: LocalDate
    /// Monday to Sunday, each with what was done that day, oldest first. An empty one is a day without a workout.
    /// One that two apps saved is there once.
    public let days: [[HealthWorkout.Kind]]
    /// Of its runs.
    public let km: Double
    public var id: LocalDate { start }

    public func count(_ kind: HealthWorkout.Kind) -> Int { days.joined().count { $0 == kind } }
}

extension Known {
    /// The weeks before this one, the newest first, up to the first one with a day in it that nobody knows. Such a
    /// day isn't one without a workout.
    ///
    /// - Parameter readBackTo: While the newest month is still coming in, the day that its workouts got back to.
    public func pastWeeks(_ count: Int, readBackTo: LocalDate? = nil) -> [PastWeek] {
        // As in `History.know`: Health says nothing about the days before the first workout.
        let coming = readBackTo.flatMap { read in
            workouts.map(\.body.day.date).min().map { max($0, read.adding(days: 1)) }
        }
        guard let first = history.from ?? coming else { return [] }
        return (0..<count).map { today.weekStart.adding(days: -7 * ($0 + 1)) }
            .prefix { $0 >= first && $0.adding(days: 6) <= history.through }
            .map { start in
                let found = workouts.filter { $0.body.day.date.weekStart == start }
                return PastWeek(
                    start: start,
                    days: (0..<7).map { index in
                        found.filter { $0.body.day.date == start.adding(days: index) }
                            .compactMap { HealthWorkout.Kind(rawValue: $0.body.type) }
                    },
                    km: found.filter { $0.body.type == "run" }.reduce(0) { $0 + ($1.body.km ?? 0) })
            }
    }
}
