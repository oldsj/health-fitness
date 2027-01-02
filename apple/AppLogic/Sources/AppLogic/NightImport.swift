import Core
import CryptoKit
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
    /// Which beats and SDNN there are in this time, without what is in them. One question for any number of nights.
    func readings(from: Date, to: Date) async throws -> [NightReading]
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

/// One series of beats, or one SDNN.
public struct NightReading: Sendable {
    /// Health's own. A sample never changes, so with the same ones nothing has.
    public var id: String
    public var start: Date
    public var end: Date

    public init(id: String, start: Date, end: Date) { (self.id, self.start, self.end) = (id, start, end) }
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
        /// What each night was made from, by its day. One that is still made from the same isn't read again. `nil` from
        /// a version that didn't remember it, and then each is read once more when it could have changed.
        var madeFrom: [String: String]?
        /// The heart rate of last night, as it was read.
        var lastHeartRate: LastHeartRate?

        struct LastHeartRate: Codable, Equatable, Sendable {
            let day: LocalDate
            let night: DateInterval
            let readings: Int
            /// There were too few of them for the night.
            let isMissing: Bool
            /// When the night was first read, or was last another one than before.
            var changedAt: Date
            /// How many readings the night's HRV was made from. `nil` from an older version.
            var hrvReadings: Int?
        }

        fileprivate mutating func add(_ found: NightReader.Found) {
            hasFound = found.hasNight || hasFound
            if var last = found.lastHeartRate {
                let day = Day(last.day).text
                let (old, new) = (madeFrom?[day], found.madeFrom[day])
                // Only reading it again gives it no more time.
                if let before = lastHeartRate, before.night == last.night, before.readings == last.readings,
                    old == new || old == nil || new == nil
                {
                    last.changedAt = before.changedAt
                }
                lastHeartRate = last
            }
            madeFrom = (madeFrom ?? [:]).merging(found.madeFrom) { $1 }
        }

        /// Whether more of last night's heart rate can still come in. Health isn't asked what is new of it, because
        /// that is the whole day's.
        func canHaveLateHeartRate(now: Date, today: LocalDate) -> Bool {
            guard let last = lastHeartRate, last.day == today else { return false }
            // A watch that was away from the phone brings all of a night late, and the heart rate after the sleep.
            let since = max(last.night.end, last.changedAt)
            return last.isMissing || now.timeIntervalSince(since) < NightImport.lateHours * 3_600
        }

        /// How many readings that day's HRV was made from, if it is the last night that was read.
        public func hrvReadings(on day: LocalDate) -> Int? {
            lastHeartRate.flatMap { $0.day == day ? $0.hrvReadings : nil }
        }

        /// Until then the usual isn't known, so the nights don't count yet.
        public var isComplete: Bool { partsDone == NightImport.parts }
    }

    /// Of 10 nights each. The usual comes from 60 days, and the screen shows it for the last 14.
    public static let parts = 8
    static let nightsInPart = 10
    static let nights = parts * nightsInPart
    /// Raise it when a night's numbers are worked out in another way. Then all of them are read again.
    static let method = 1
    /// The watch can bring the heart rate of a night so long after it, or after the night itself came in. Later than
    /// that it is read on the next day.
    static let lateHours = 6.0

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
            progress.add(try await reader.read(first...last, knowing: [:]))
            progress.partsDone += 1
            try file.update { $0.health.nights = progress }
            await onPart(progress.partsDone)
        }

        try Task.checkCancellation()
        let changes = try await source.changes(since: progress.bookmark, from: progress.changesFrom)
        let oldest = today.adding(days: 1 - Self.nights)
        // Always from the day before the last time, because heart readings can arrive after the sleep.
        let recent = max(oldest, min(today, progress.lastRead ?? today).adding(days: -1))
        let isNewDay = progress.lastRead != today
        let hasNews = isNewDay || changes.added != nil || changes.hasDeleted
        // Health doesn't tell of what was there before the user allowed it, so last night is looked for until it's here.
        let last = try store.read { try $0.all(DailyMetric.self, days: Day(today)...Day(today)) }.first?.body
        let isIncomplete = last?.missing.contains("hrv") ?? true
        var hasReadLast = false
        if hasNews || isIncomplete {
            // On a new day all of them, because of heart rate that came later than anyone looked.
            let found = try await reader.read(
                (hasNews ? recent : today)...today, hasDeleted: changes.hasDeleted,
                knowing: isNewDay ? [:] : progress.madeFrom ?? [:])
            hasReadLast = found.lastHeartRate != nil
            progress.add(found)
        }
        // When the watch brings anything, it can bring this too.
        if !hasReadLast, let last = progress.lastHeartRate, last.day == today,
            changes.added != nil || progress.canHaveLateHeartRate(now: now, today: today)
        {
            let readings = try await source.heartRate(during: last.night).count
            if readings != last.readings { progress.add(try await reader.read(today...today, knowing: [:])) }
        }
        progress.lastRead = today
        try file.update { $0.health.nights = progress }
        await onPart(progress.partsDone)

        let changed =
            changes.hasDeleted ? oldest : changes.added.flatMap { LocalMoment($0, in: timeZone)?.day }
        if let changed, max(oldest, changed) < recent {
            let days = max(oldest, changed)...recent.adding(days: -1)
            progress.add(
                try await reader.read(
                    days, hasDeleted: changes.hasDeleted, knowing: progress.madeFrom ?? [:]))
        }
        progress.madeFrom = progress.madeFrom?.filter { Day(oldest).text <= $0.key }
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

    struct Found {
        var hasNight = false
        /// See `NightImport.Progress`.
        var madeFrom: [String: String] = [:]
        /// If the night that ended today was read.
        var lastHeartRate: NightImport.Progress.LastHeartRate?
    }

    /// - Parameters:
    ///   - deletes: A saved night that Health doesn't have goes, if this phone read it from Health. One that
    ///     came from the server or a copy stays: this phone's Health may never have had it.
    ///   - known: `NightImport.Progress.madeFrom`. A night that is still made from the same is left as it is: reading
    ///     one takes a question for each series of beats in it. With `nil` nobody has to know later.
    func read(
        _ days: ClosedRange<LocalDate>, hasDeleted: Bool = false, deletes: Bool = true,
        knowing known: [String: String]? = nil
    ) async throws -> Found {
        // With two days more on each side, so that sleep at the edge is there as a whole.
        func date(_ day: LocalDate) -> Date {
            now.addingTimeInterval(Double(day.days(since: today)) * 86_400)
        }
        let sleep = try await source.sleep(
            from: date(days.lowerBound.adding(days: -2)), to: date(days.upperBound.adding(days: 2)))
        let nights = SleepNight.nights(from: sleep, config: config).filter { days.contains($0.day) }
        // Before the nights themselves, so that what comes in meanwhile is news the next time. If it can't be told, all
        // of them are read.
        var readings: [NightReading]?
        if known != nil, let first = nights.map(\.start).min(), let last = nights.map(\.readingsEnd).max() {
            readings = try? await source.readings(from: first, to: last)
        }
        let saved = try store.read {
            Set(
                try $0.all(DailyMetric.self, days: Day(days.lowerBound)...Day(days.upperBound)).map(
                    \.body.day))
        }
        var result = Found(hasNight: !nights.isEmpty)
        var found: [DailyMetric] = []
        for night in nights {
            try Task.checkCancellation()
            let day = Day(night.day)
            let madeFrom = readings.map(night.madeFrom)
            if let madeFrom, known?[day.text] == madeFrom, saved.contains(day) { continue }
            let time = DateInterval(start: night.start, end: night.readingsEnd)
            let heartRate = try await source.heartRate(during: time)
            let beats = try await source.beats(during: time)
            let values = NightValues(
                night: night, beats: beats,
                sdnn: try await source.sdnn(during: time), heartRate: heartRate, config: config)
            found.append(DailyMetric(values, timeZone: night.timeZone))
            result.madeFrom[day.text] = madeFrom
            if night.day == today {
                result.lastHeartRate = .init(
                    day: today, night: time, readings: heartRate.count,
                    isMissing: values.sleepingHeartRate == nil, changedAt: now,
                    hrvReadings: beats.count {
                        $0.start >= night.start && $0.start <= night.readingsEnd && $0.rmssd(config) != nil
                    })
            }
        }

        // Health can answer long after this read was given up and another one has taken its place.
        try Task.checkCancellation()
        // Without any sleep, the user may have taken back the permission. That deletes nothing here.
        let isReadable = deletes && (!sleep.isEmpty || hasDeleted)
        try store.write(now: now) { writer in
            for night in found { try writer.save(night) }
            guard isReadable else { return }
            let here = Set(nights.map { Day($0.day) })
            for old in try writer.reader.all(
                DailyMetric.self, days: Day(days.lowerBound)...Day(days.upperBound))
            where !here.contains(old.body.day) && old.deviceID == store.deviceID
                && sharedFrom.map({ old.body.day.date > $0 }) ?? true
            {
                try writer.delete(DailyMetric.self, old.id)
            }
        }
        return result
    }
}

extension SleepNight {
    /// The same as long as Health has the same sleep, beats and SDNN for this night.
    fileprivate func madeFrom(_ readings: [NightReading]) -> String {
        let times =
            [start, end, readingsEnd].map(\.timeIntervalSinceReferenceDate)
            + [hoursAsleep ?? -1, napHours]
        let ids = readings.filter { $0.start < readingsEnd && $0.end > start }.map(\.id).sorted()
        let text = ([source.id, timeZone.identifier] + times.map { String($0) } + ids).joined(separator: " ")
        return SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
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
