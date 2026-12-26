import Core
import Foundation
import Store

/// Brings in everything that Health has from before the 90 days of `HealthImport` and the 80 nights of
/// `NightImport`, newest first, so that charts and records go as far back as the user does.
///
/// Only on the phone, and only after those two are done, because the pick never looks at anything older. It
/// can stop at any point, also for days. The next run goes on from the last whole part, and reading something
/// twice changes nothing.
public struct OlderImport: Sendable {
    public struct Progress: Codable, Equatable, Sendable {
        /// Every workout and every night from this day on was read. `nil` before the first part.
        public internal(set) var workoutsFrom: LocalDate?
        public internal(set) var nightsFrom: LocalDate?
        /// How the nights were worked out. See `NightImport.method`.
        var nightsMethod: Int?
        /// The last time that everything was in.
        public internal(set) var finishedAt: Date?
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

    /// Reads on until there is nothing older. Which day is the oldest is asked each time, because the user can
    /// share more than before, and another app can bring in its own past.
    ///
    /// - Parameter onPart: Called after each part, with the day that it got to.
    public func run(
        now: Date, in timeZone: TimeZone, onPart: @Sendable (LocalDate) async -> Void = { _ in }
    ) async throws {
        let health = file.state.health
        guard let startedAt = health.startedAt, health.lastRead != nil else { return }
        let today = LocalMoment(now, in: timeZone)!.day
        func day(_ date: Date?) -> LocalDate? { date.flatMap { LocalMoment($0, in: timeZone)?.day } }
        func date(_ day: LocalDate) -> Date {
            now.addingTimeInterval(Double(day.days(since: today)) * 86_400)
        }
        var progress = file.state.older ?? Progress()

        let start = HealthImport.start(ofMonth: HealthImport.months - 1, before: startedAt)
        var from = progress.workoutsFrom ?? day(start)!
        if let oldest = day(try await workouts.source.oldest()) {
            while oldest < from {
                try Task.checkCancellation()
                let first = max(oldest, from.adding(days: -Self.workoutDays))
                // With more on each side, because the day that a part begins with may be known only in part.
                let found = try await workouts.source.workouts(
                    from: date(first.adding(days: -2)), to: date(from.adding(days: 2)))
                try Task.checkCancellation()
                _ = try workouts.save(found, now: now, today: Day(today))
                from = first
                progress.workoutsFrom = from
                try file.update { $0.older = progress }
                await onPart(from)
            }
        }
        progress.workoutsFrom = from

        if let recent = health.nights, recent.lastRead != nil {
            let reader = try nights.reader(now: now, today: today, sharedFrom: nil)
            let start = recent.startedOn.adding(days: 1 - NightImport.nights)
            let goesOn = progress.nightsMethod == NightImport.method
            var from = goesOn ? progress.nightsFrom ?? start : start
            progress.nightsMethod = NightImport.method
            if let oldest = day(try await nights.source.oldest()) {
                while oldest < from {
                    try Task.checkCancellation()
                    let first = max(oldest, from.adding(days: -Self.nightsInPart))
                    // Health may have lost a night that a copy brought back, so these are only added to.
                    _ = try await reader.read(first...from, deletes: false)
                    from = first
                    progress.nightsFrom = from
                    try file.update { $0.older = progress }
                    await onPart(from)
                }
            }
            progress.nightsFrom = from
            progress.finishedAt = now
        }
        try file.update { $0.older = progress }
    }
}
