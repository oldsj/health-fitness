import Core
import Foundation
import Store

/// Where nights come from: Apple Health, or invented ones.
public protocol NightSource: Sendable {
    /// Every piece of sleep that touches this time.
    func sleep(from: Date, to: Date) async throws -> [SleepSegment]
    // What was measured during one night.
    func beats(during night: DateInterval) async throws -> [BeatSeries]
    func sdnn(during night: DateInterval) async throws -> [Reading]
    func heartRate(during night: DateInterval) async throws -> [Reading]
    /// Marks this moment, for `changes`. `from` is the oldest night that matters.
    func bookmark(from: Date) async throws -> Data
    /// What came or went since a bookmark that was made with the same `from`, and a new one.
    func changes(since bookmark: Data, from: Date) async throws -> NightChanges
    /// Set when the user shared only what is newer than this.
    func sharedFrom() async throws -> Date?
    /// When the oldest sleep that the app may read started.
    func oldest() async throws -> Date?
}

public struct NightChanges: Sendable {
    /// When the oldest of what is new started.
    public var added: Date?
    /// Something was deleted. Health doesn't say from when it was.
    public var hasDeleted: Bool
    public var bookmark: Data

    public init(added: Date?, hasDeleted: Bool, bookmark: Data) {
        self.added = added
        self.hasDeleted = hasDeleted
        self.bookmark = bookmark
    }
}

/// Brings nights from Health into the database, as one `DailyMetric` for each: the last 80, newest
/// first, and after that only what changed. Like `HealthImport`, it can stop at any point, and reading
/// something twice changes nothing. `OlderImport` brings in the nights before them.
public struct NightImport: Sendable {
    public struct Progress: Codable, Equatable, Sendable {
        /// The parts count back from this day.
        let startedOn: LocalDate
        /// `changes` looks no further back.
        let changesFrom: Date
        var bookmark: Data
        var method = NightImport.method
        public internal(set) var partsDone = 0
        var sharedFrom: Date?
        /// The last day on which everything up to then was read.
        public internal(set) var lastRead: LocalDate?
        /// Whether Health ever gave us a night.
        var hasFound = false

        /// Until then the usual isn't known, so the nights don't count yet.
        public var isComplete: Bool { partsDone == NightImport.parts }
    }

    /// Of 10 nights each. The usual comes from 60 days, and the screen shows it for the last 14.
    public static let parts = 8
    static let nightsInPart = 10
    static let nights = parts * nightsInPart
    /// Raise it when a night's numbers are worked out in another way. Then all of them are read again.
    static let method = 1

    let store: Store
    let source: any NightSource
    let file: LocalStateFile

    public init(into store: Store, from source: any NightSource, file: LocalStateFile) {
        self.store = store
        self.source = source
        self.file = file
    }

    /// - Parameter onPart: Called with how many parts are done, after each of them, and once last night
    ///   is in.
    public func run(
        now: Date, in timeZone: TimeZone, onPart: @Sendable (Int) async -> Void = { _ in }
    ) async throws {
        let today = LocalMoment(now, in: timeZone)!.day
        let sharedFrom = try await source.sharedFrom()
        let reader = try reader(
            now: now, today: today, sharedFrom: sharedFrom.flatMap { LocalMoment($0, in: timeZone)?.day })

        var progress: Progress
        if let saved = file.state.health.nights, saved.isGood(sharedFrom: sharedFrom) {
            progress = saved
        } else {
            let from = now.addingTimeInterval(-Double(Self.nights + 2) * 86_400)
            // Taken first, so that nothing that changes while we read is missed.
            progress = Progress(
                startedOn: today, changesFrom: from, bookmark: try await source.bookmark(from: from))
        }
        progress.sharedFrom = sharedFrom

        while progress.partsDone < Self.parts {
            try Task.checkCancellation()
            let last = progress.startedOn.adding(days: -progress.partsDone * Self.nightsInPart)
            let first = last.adding(days: 1 - Self.nightsInPart)
            progress.hasFound = try await reader.read(first...last) || progress.hasFound
            progress.partsDone += 1
            try file.update { $0.health.nights = progress }
            await onPart(progress.partsDone)
        }

        try Task.checkCancellation()
        let changes = try await source.changes(since: progress.bookmark, from: progress.changesFrom)
        let oldest = today.adding(days: 1 - Self.nights)
        // Always from the day before the last time, because heart readings can arrive after the sleep.
        let recent = max(oldest, min(today, progress.lastRead ?? today).adding(days: -1))
        progress.hasFound =
            try await reader.read(recent...today, hasDeleted: changes.hasDeleted) || progress.hasFound
        progress.lastRead = today
        try file.update { $0.health.nights = progress }
        await onPart(progress.partsDone)

        let changed =
            changes.hasDeleted ? oldest : changes.added.flatMap { LocalMoment($0, in: timeZone)?.day }
        if let changed, max(oldest, changed) < recent {
            let days = max(oldest, changed)...recent.adding(days: -1)
            progress.hasFound =
                try await reader.read(days, hasDeleted: changes.hasDeleted) || progress.hasFound
        }
        // Last, so that a run that stops before this sees the same changes again.
        progress.bookmark = changes.bookmark
        try file.update { $0.health.nights = progress }
    }

    func reader(now: Date, today: LocalDate, sharedFrom: LocalDate?) throws -> NightReader {
        let config = try store.read { try Core::Config($0.config()?.body, nil) }.recovery
        return NightReader(
            store: store, source: source, config: config, now: now, today: today, sharedFrom: sharedFrom)
    }
}

extension NightImport.Progress {
    /// Whether to go on from here. If nothing was found yet, access may have come since. The user may
    /// also share more than before.
    fileprivate func isGood(sharedFrom now: Date?) -> Bool {
        let sharesMore = sharedFrom.map { before in now.map { $0 < before } ?? true } ?? false
        return method == NightImport.method && !sharesMore && (hasFound || !isComplete)
    }
}

/// Reads some days and saves their nights.
struct NightReader {
    let store: Store
    let source: any NightSource
    let config: RecoveryConfig
    let now: Date
    let today: LocalDate
    /// That day itself may be shared only in part.
    let sharedFrom: LocalDate?

    /// Returns whether there was a night.
    ///
    /// - Parameter deletes: A saved night that Health doesn't have goes, if this phone read it from Health. One that
    ///   came from the server or a copy stays: this phone's Health may never have had it.
    func read(
        _ days: ClosedRange<LocalDate>, hasDeleted: Bool = false, deletes: Bool = true
    ) async throws -> Bool {
        // With two days more on each side, so that sleep at the edge is there as a whole.
        func date(_ day: LocalDate) -> Date {
            now.addingTimeInterval(Double(day.days(since: today)) * 86_400)
        }
        let sleep = try await source.sleep(
            from: date(days.lowerBound.adding(days: -2)), to: date(days.upperBound.adding(days: 2)))
        var found: [DailyMetric] = []
        for night in SleepNight.nights(from: sleep, config: config) where days.contains(night.day) {
            try Task.checkCancellation()
            let time = DateInterval(start: night.start, end: night.readingsEnd)
            let values = NightValues(
                night: night, beats: try await source.beats(during: time),
                sdnn: try await source.sdnn(during: time),
                heartRate: try await source.heartRate(during: time), config: config)
            found.append(DailyMetric(values, timeZone: night.timeZone))
        }

        // Health can answer long after this read was given up and another one has taken its place.
        try Task.checkCancellation()
        // Without any sleep, the user may have taken back the permission. That deletes nothing here.
        let isReadable = deletes && (!sleep.isEmpty || hasDeleted)
        try store.write(now: now) { writer in
            for night in found { try writer.save(night) }
            guard isReadable else { return }
            let here = Set(found.map(\.day))
            for old in try writer.reader.all(
                DailyMetric.self, days: Day(days.lowerBound)...Day(days.upperBound))
            where !here.contains(old.body.day) && old.deviceID == store.deviceID
                && sharedFrom.map({ old.body.day.date > $0 }) ?? true
            {
                try writer.delete(DailyMetric.self, old.id)
            }
        }
        return !found.isEmpty
    }
}

// MARK: Storage

extension DailyMetric {
    /// What Health didn't have is left out and named in `missing`.
    init(_ night: NightValues, timeZone: TimeZone) {
        let missing: [String?] = [
            night.hoursAsleep == nil ? "asleep" : nil,
            night.rmssd == nil && night.sdnn == nil ? "hrv" : nil,
            night.sleepingHeartRate == nil ? "sleeping_hr" : nil,
        ]
        self.init(
            day: Day(night.day), tz: timeZone.identifier, hrvRMSSD: night.rmssd, hrvSDNN: night.sdnn,
            sleepingHR: night.sleepingHeartRate, asleepMin: night.hoursAsleep.map { $0 * 60 },
            napMin: night.napHours > 0 ? night.napHours * 60 : nil, missing: missing.compactMap(\.self),
            methodVersion: NightImport.method)
    }
}

extension NightValues {
    init(_ saved: DailyMetric) {
        self.init(
            day: saved.day.date, hoursAsleep: saved.asleepMin.map { $0 / 60 },
            missedSleep: saved.asleepMin == nil, napHours: (saved.napMin ?? 0) / 60,
            rmssd: saved.hrvRMSSD, sdnn: saved.hrvSDNN, sleepingHeartRate: saved.sleepingHR)
    }
}
