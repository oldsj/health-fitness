import Core
import Foundation
import Store

/// Brings in everything that Health has from before the 90 days of `HealthImport` and the 80 nights of
/// `NightImport`, newest first, so that charts and records go as far back as the user does. With it go the values
/// of each day and kind, from `DayImport`.
///
/// Only on the phone, and only after those two are done, because the pick never looks at anything older. It
/// can stop at any point, also for days. The next run goes on from the last whole part, and reading something
/// twice changes nothing.
public struct OlderImport: Sendable {
    public struct Progress: Codable, Equatable, Sendable {
        /// Every workout and every night from this day on was read. `nil` before the first part.
        public internal(set) var workoutsFrom: LocalDate?
        public internal(set) var nightsFrom: LocalDate?
        /// When the 90 days and the 80 nights that it goes on from were started. `nil` from a version that
        /// didn't remember it.
        var workoutsSince: Date?
        var nightsSince: LocalDate?
        /// How the nights were worked out. See `NightImport.method`.
        var nightsMethod: Int?
        /// The last time that Health was asked, and everything was in.
        public internal(set) var finishedAt: Date?
        /// Every workout was in, whether there were nights or not. `nil` also from a version that didn't remember it.
        var workoutsAreIn: Bool?
        /// All workouts are being read again. Once they are in, those that are gone from Health go here too.
        var mustRemoveDeleted: Bool?

        /// No older workout is still to come.
        public var hasAllWorkouts: Bool { workoutsAreIn == true || finishedAt != nil }
    }

    /// A month of workouts, or ten nights, and then it saves how far it got.
    static let workoutDays = 30
    static let nightsInPart = 10

    let workouts: HealthImport
    let nights: NightImport
    private var store: Store { workouts.store }
    private var file: LocalStateFile { workouts.file }

    public init(
        into store: Store, workouts: any HealthSource, nights: any NightSource, file: LocalStateFile,
        own: String? = Bundle.main.bundleIdentifier
    ) {
        self.workouts = HealthImport(into: store, from: workouts, file: file, own: own)
        self.nights = NightImport(into: store, from: nights, file: file)
    }

    /// How far back everything is here, while it reads.
    public struct Part: Sendable {
        /// Every workout, night and value from this day on is in.
        public let backTo: LocalDate
        /// Of all the days there are, from 0 to 1.
        public let share: Double
    }

    /// Reads on until there is nothing older. Which day is the oldest is asked again on every new day, because
    /// another app can bring in its own past. If the user shares more than before, it all starts over.
    ///
    /// Workouts, nights and the values of `days` go back side by side, so that one day says how far it is.
    ///
    /// - Parameters:
    ///   - isWake: Health woke the app, and nobody is looking.
    ///   - onPart: Called before the first part and after each one.
    public func run(
        now: Date, in timeZone: TimeZone, with days: DayImport? = nil, isWake: Bool = false,
        onPart: @Sendable (Part) async -> Void = { _ in }
    ) async throws {
        let health = file.state.health
        guard let startedAt = health.startedAt, health.lastRead != nil else { return }
        let today = LocalMoment(now, in: timeZone)!.day
        func day(_ date: Date?) -> LocalDate? { date.flatMap { LocalMoment($0, in: timeZone)?.day } }
        func date(_ day: LocalDate) -> Date {
            now.addingTimeInterval(Double(day.days(since: today)) * 86_400)
        }
        var progress = file.state.older ?? Progress()

        // The newest 90 days start over when Health was opened later or shares more, and then they begin on a
        // later day. What was older before that may have been read while Health showed only our own. So this starts
        // over with them. As long as they are empty they start over each time, and then once a day is enough.
        if progress.workoutsSince != startedAt,
            health.hasFound || day(progress.workoutsSince) != day(startedAt)
        {
            (progress.workoutsSince, progress.workoutsFrom, progress.finishedAt) = (startedAt, nil, nil)
            (progress.workoutsAreIn, progress.mustRemoveDeleted) = (nil, true)
        }
        let start = HealthImport.start(ofMonth: HealthImport.months - 1, before: startedAt)
        var workoutsFrom = progress.workoutsFrom ?? day(start)!
        var oldestWorkout: LocalDate?

        var nightsFrom: LocalDate?
        var oldestNight: LocalDate?
        var reader: NightReader?
        if let recent = health.nights, recent.lastRead != nil {
            reader = try nights.reader(now: now, today: today, sharedFrom: nil)
            if progress.nightsSince != recent.startedOn || progress.nightsMethod != NightImport.method {
                (progress.nightsSince, progress.nightsMethod) = (recent.startedOn, NightImport.method)
                (progress.nightsFrom, progress.finishedAt) = (nil, nil)
            }
            nightsFrom = progress.nightsFrom ?? recent.startedOn.adding(days: 1 - NightImport.nights)
        }
        // All of it was in today already.
        var isFinished = day(progress.finishedAt) == today
        var areWorkoutsRead = true
        if !isFinished {
            oldestWorkout = day(try await workouts.source.oldest())
            if reader != nil { oldestNight = day(try await nights.source.oldest()) }
        }

        var values = days?.begin(now: now, in: timeZone)
        try await values?.refresh(isWake: isWake)

        let oldest = [oldestWorkout, oldestNight, values?.oldestDay].compactMap(\.self).min()
        // One of the three can work without the others.
        var problem: (any Error)?
        while true {
            try Task.checkCancellation()
            // Those that have something older.
            let openWorkouts = oldestWorkout.flatMap { $0 < workoutsFrom ? workoutsFrom : nil }
            if openWorkouts == nil, areWorkoutsRead, progress.workoutsAreIn != true {
                (progress.workoutsAreIn, progress.workoutsFrom) = (true, workoutsFrom)
                try file.update { $0.older = progress }
            }
            if openWorkouts == nil, areWorkoutsRead, progress.mustRemoveDeleted == true {
                do {
                    try await workouts.removeDeleted(now: now, today: Day(today))
                    progress.mustRemoveDeleted = nil
                    try file.update { $0.older = progress }
                } catch {
                    // The next run asks again.
                    try Task.checkCancellation()
                    (areWorkoutsRead, problem) = (false, problem ?? error)
                }
            }
            let openNights = nightsFrom.flatMap { from in oldestNight.flatMap { $0 < from ? from : nil } }
            if openWorkouts == nil, openNights == nil, problem == nil, !isFinished {
                isFinished = true
                progress.workoutsFrom = workoutsFrom
                if reader != nil { (progress.nightsFrom, progress.finishedAt) = (nightsFrom, now) }
                try file.update { $0.older = progress }
            }
            guard let next = [openWorkouts, openNights, values?.openFrom].compactMap(\.self).max() else {
                break
            }
            let all = Double(max(1, today.days(since: min(next, oldest ?? next))))
            await onPart(Part(backTo: next, share: min(1, Double(today.days(since: next)) / all)))
            try Task.checkCancellation()

            do {
                if next == openWorkouts {
                    let first = max(oldestWorkout!, next.adding(days: -Self.workoutDays))
                    // With more on each side, because the day that a part begins with may be known only in part.
                    let found = try await workouts.source.workouts(
                        from: date(first.adding(days: -2)), to: date(next.adding(days: 2)))
                    try Task.checkCancellation()
                    _ = try workouts.save(found, now: now, today: Day(today))
                    workoutsFrom = first
                    progress.workoutsFrom = first
                    try file.update { $0.older = progress }
                } else if next == openNights {
                    let first = max(oldestNight!, next.adding(days: -Self.nightsInPart))
                    // Health may have lost a night that a copy brought back, so these are only added to.
                    _ = try await reader!.read(first...next, deletes: false)
                    nightsFrom = first
                    progress.nightsFrom = first
                    try file.update { $0.older = progress }
                } else {
                    try await values!.readPart()
                }
            } catch {
                try Task.checkCancellation()
                if next == openWorkouts {
                    (oldestWorkout, areWorkoutsRead) = (nil, false)
                } else if next == openNights {
                    oldestNight = nil
                } else {
                    throw error
                }
                problem = problem ?? error
            }
        }
        try await values?.readAgain()
        if let problem { throw problem }
    }
}
