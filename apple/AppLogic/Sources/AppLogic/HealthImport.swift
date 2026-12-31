import Core
import Foundation
import Store

/// A workout as Health has it.
public struct HealthWorkout: Hashable, Sendable {
    /// Anything else that is training is `other`. The word is saved, and an app or server that doesn't know it
    /// skips the workout.
    public enum Kind: String, Sendable, CaseIterable { case run, ride, walk, lift, other }

    public var id: UUID
    public var kind: Kind
    public var start: Date
    public var end: Date
    public var timeZone: TimeZone
    /// Whether the workout says so itself. Otherwise `timeZone` is where the device is now.
    public var isTimeZoneKnown: Bool
    /// The bundle ID of the app that saved it. Never its name.
    public var source: String
    /// `nil` if Health doesn't say.
    public var isIndoor: Bool?
    public var km: Double?
    /// Without the pauses.
    public var activeMinutes: Double?
    public var averageHeartRate: Double?
    public var effort: Double?
    /// The user rated it. Otherwise the effort is Apple's estimate.
    public var isUsersEffort: Bool
    /// Saved by the test app, so it never counts.
    public var isTest: Bool
    /// The plan it was started from, if it was one of ours. It is the ID of the pick.
    public var planID: UUID?
    /// The lift in our log that this app saved it for.
    public var liftID: UUID?

    public init(
        id: UUID, kind: Kind, start: Date, end: Date, timeZone: TimeZone, isTimeZoneKnown: Bool = true,
        source: String, isIndoor: Bool? = nil, km: Double? = nil, activeMinutes: Double? = nil,
        averageHeartRate: Double? = nil,
        effort: Double? = nil, isUsersEffort: Bool = false, isTest: Bool = false, planID: UUID? = nil,
        liftID: UUID? = nil
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.timeZone = timeZone
        self.isTimeZoneKnown = isTimeZoneKnown
        self.source = source
        self.isIndoor = isIndoor
        self.km = km
        self.activeMinutes = activeMinutes
        self.averageHeartRate = averageHeartRate
        self.effort = effort
        self.isUsersEffort = isUsersEffort
        self.isTest = isTest
        self.planID = planID
        self.liftID = liftID
    }
}

/// Where workouts come from: Apple Health, or invented ones.
public protocol HealthSource: Sendable {
    /// Workouts that started in this time.
    func workouts(from: Date, to: Date) async throws -> [HealthWorkout]
    /// Marks this moment, for `changes`.
    func bookmark() async throws -> Data
    /// Workouts added or deleted since a bookmark, and a new one.
    func changes(
        since bookmark: Data
    ) async throws -> (added: [HealthWorkout], deleted: [UUID], bookmark: Data)
    /// Whether the effort of any workout was added or deleted since a bookmark, and a new one. Without a bookmark
    /// nobody can tell, so one was.
    func effortChanges(since bookmark: Data?) async throws -> (hasChanged: Bool, bookmark: Data)
    /// As in `HealthWorkout`, for a workout that took this time.
    func averageHeartRate(from: Date, to: Date) async throws -> Double?
    /// Set when the user shared only what is newer than this.
    func sharedFrom() async throws -> Date?
    /// When the oldest workout that the app may read started.
    func oldest() async throws -> Date?
    /// Which of these workouts Health shows the app right now.
    func stillThere(of ids: Set<UUID>) async throws -> Set<UUID>
}

/// From `changes`: nobody can tell any more what the bookmark stood for.
public struct UnreadableBookmark: Error { public init() {} }

/// Brings workouts from Health into the database: the last 90 days, newest month first, and after
/// that only what changed. It can stop at any point. The next run goes on from the last whole month,
/// and reading something twice changes nothing. On the phone, `OlderImport` then brings in the rest.
public struct HealthImport: Sendable {
    public struct Progress: Codable, Equatable, Sendable {
        /// The months count back from here.
        var startedAt: Date?
        public internal(set) var monthsDone = 0
        var bookmark: Data?
        /// The same for the efforts. `nil` from a version that didn't have it.
        var effortBookmark: Data?
        /// Since when an effort may still be without its workout: Health can tie the two together after it told of it.
        var effortChangedAt: Date?
        var sharedFrom: Date?
        /// The last time everything up to then was read.
        public internal(set) var lastRead: Date?
        /// Whether Health ever gave us a workout. Without one, nothing is known about any day.
        public internal(set) var hasFound = false
        /// The next run reads all of it again.
        var isStale: Bool?
        /// `nil` when an older version of the app read it, which left out other sports.
        var hasOthers: Bool?
        /// `nil` until the app has asked for sleep, which an older version of it didn't.
        public internal(set) var nights: NightImport.Progress?

        public init() {}

        public var isComplete: Bool { monthsDone == HealthImport.months }

        /// The first day whose workouts are all known. A day before it is unknown, not a day off.
        public func knownFrom(in timeZone: TimeZone) -> LocalDate? {
            guard hasFound, monthsDone > 0, let startedAt else { return nil }
            let read = HealthImport.start(ofMonth: monthsDone - 1, before: startedAt)
            // That day itself may be known only in part.
            return LocalMoment(max(read, sharedFrom ?? read), in: timeZone)?.day.adding(days: 1)
        }

        /// The user shared less than we read.
        public func isShort(in timeZone: TimeZone) -> Bool {
            guard isComplete, let startedAt, let sharedFrom else { return false }
            return sharedFrom > HealthImport.start(ofMonth: HealthImport.months - 1, before: startedAt)
        }
    }

    public static let months = 3
    private static let day = 86_400.0

    static func start(ofMonth month: Int, before date: Date) -> Date {
        date.addingTimeInterval(-Double(month + 1) * 30 * day)
    }

    let store: Store
    let source: any HealthSource
    let file: LocalStateFile
    /// The bundle ID of this app. Of two copies, its own one counts.
    let own: String?

    public init(
        into store: Store, from source: any HealthSource, file: LocalStateFile,
        own: String? = Bundle.main.bundleIdentifier
    ) {
        self.store = store
        self.source = source
        self.file = file
        self.own = own
    }

    /// - Parameters:
    ///   - byWeek: Reads the newest month a week at a time, for someone who is looking on. It still counts as
    ///     done only when all of it is in.
    ///   - onPart: Called after each month, and each week of the first one, with the time that it got back to.
    public func run(
        now: Date, in timeZone: TimeZone, byWeek: Bool = false,
        onPart: @Sendable (Date) async -> Void = { _ in }
    ) async throws {
        let today = Day(LocalMoment(now, in: timeZone)!.day)
        var progress = file.state.health
        let sharedFrom = try await source.sharedFrom()
        // Start over if nothing was found yet, because access may have come since, and if the user
        // now shares more than before.
        let sharesMore = progress.sharedFrom.map { before in sharedFrom.map { $0 < before } ?? true } ?? false
        // What was known then stays as it is until all of it is in, and with it today's pick.
        let isAgain = progress.lastRead != nil
        if progress.startedAt == nil || progress.isStale == true || progress.hasOthers != true || sharesMore
            || (progress.isComplete && !progress.hasFound)
        {
            // Reading it all again doesn't show what was deleted or corrected in Health since the last time. Only
            // the changes since then do. Without them such a workout would go on counting.
            var next: Data?
            if let bookmark = progress.bookmark {
                do {
                    let changes = try await source.changes(since: bookmark)
                    try Task.checkCancellation()
                    _ = try save(changes, from: progress.startedAt ?? now, now: now, today: today)
                    next = changes.bookmark
                } catch is UnreadableBookmark {}
            }
            let nights = progress.nights
            progress = Progress()
            progress.hasOthers = true
            progress.nights = nights
            // Taken first, so that nothing that changes while we read is missed. It goes on from those changes, or
            // one right after them would be.
            if next == nil { next = try await source.bookmark() }
            progress.bookmark = next
            progress.startedAt = now
        }
        progress.sharedFrom = sharedFrom
        guard let startedAt = progress.startedAt, let bookmark = progress.bookmark else { return }

        while progress.monthsDone < Self.months {
            let from = Self.start(ofMonth: progress.monthsDone, before: startedAt)
            var to = from.addingTimeInterval(30 * Self.day)
            while byWeek, progress.monthsDone == 0, to.addingTimeInterval(-7 * Self.day) > from {
                let week = to.addingTimeInterval(-7 * Self.day)
                let found = try await workouts(from: week, to: to)
                progress.hasFound = try save(found, now: now, today: today) || progress.hasFound
                to = week
                await onPart(to)
            }
            let found = try await workouts(from: from, to: to)
            progress.hasFound = try save(found, now: now, today: today) || progress.hasFound
            progress.monthsDone += 1
            if !isAgain { try file.update { $0.health = progress } }
            await onPart(from)
        }

        let changes: (added: [HealthWorkout], deleted: [UUID], bookmark: Data)
        do {
            changes = try await source.changes(since: bookmark)
        } catch let error as UnreadableBookmark {
            // It would fail every time. The next read starts over instead.
            try file.update { $0.health.readAgain() }
            throw error
        }
        // An effort rated later, or heart rate that arrives late, doesn't change the workout itself. Asking for each
        // workout of a week is many questions, so only if one of the two has come, and once on every new day. If that
        // can't be told, it has.
        let efforts = try? await source.effortChanges(since: progress.effortBookmark)
        try Task.checkCancellation()
        let isNewDay = progress.lastRead.flatMap { LocalMoment($0, in: timeZone)?.day } != today.date
        if efforts?.hasChanged != false { progress.effortChangedAt = now }
        var hasNews = isNewDay || progress.effortChangedAt != nil
        if !hasNews { hasNews = try await hasLateHeartRate(besides: changes.added, now: now, today: today) }
        let lately = hasNews ? try await workouts(from: now.addingTimeInterval(-7 * Self.day), to: now) : []
        progress.hasFound =
            try save(changes, and: lately, from: startedAt, now: now, today: today) || progress.hasFound
        progress.bookmark = changes.bookmark
        progress.effortBookmark = efforts?.bookmark
        // Until a read that is long enough after it, however late that one comes.
        if let changed = progress.effortChangedAt, abs(now.timeIntervalSince(changed)) >= Self.effortSeconds {
            progress.effortChangedAt = nil
        }
        progress.lastRead = now
        try file.update { $0.health = progress }
    }

    /// Whether more of the heart came in for a workout of the last day. The rest of it comes with the workout itself.
    private func hasLateHeartRate(
        besides new: [HealthWorkout], now: Date, today: Day
    ) async throws -> Bool {
        // With a day more on each side, because a workout has the day of its own time zone.
        let days = Day(today.date.adding(days: -2))...Day(today.date.adding(days: 1))
        let saved = try store.read { try $0.all(Store::Workout.self, days: days) }
        let read = Set(new.map { RecordID($0.id) })
        for workout in saved
        where now.timeIntervalSince(workout.body.endedAt.date) < Self.day && !read.contains(workout.id) {
            let (start, end) = (workout.body.startedAt.date, workout.body.endedAt.date)
            let average = try? await source.averageHeartRate(from: start, to: end)
            try Task.checkCancellation()
            switch (average, workout.body.avgHR) {
            case (nil, nil): continue
            // The times are saved in milliseconds, so a sample at the edge can make a small difference.
            case (let new?, let old?) where abs(new - old) < Self.sameHeartRate: continue
            default: return true
            }
        }
        return false
    }
    private static let sameHeartRate = 0.5
    private static let effortSeconds = 3_600.0

    /// Health can answer long after a run was given up and another one has taken its place. Nothing of the first is
    /// saved then: where it got to would replace what is known by now.
    private func workouts(from: Date, to: Date) async throws -> [HealthWorkout] {
        try Task.checkCancellation()
        let found = try await source.workouts(from: from, to: to)
        try Task.checkCancellation()
        return found
    }

    /// What Health added and deleted since a bookmark.
    private func save(
        _ changes: (added: [HealthWorkout], deleted: [UUID], bookmark: Data), and more: [HealthWorkout] = [],
        from startedAt: Date, now: Date, today: Day
    ) throws -> Bool {
        // The phone keeps old ones too, such as those that another app adds later. The watch needs none of them.
        let oldest = Self.start(ofMonth: Self.months - 1, before: startedAt)
        let added = changes.added.filter { store.role == .phone || $0.start >= oldest }
        return try save(added + more, deleted: changes.deleted, now: now, today: today)
    }

    /// Returns whether there was a workout to save.
    func save(
        _ found: [HealthWorkout], deleted: [UUID] = [], now: Date, today: Day
    ) throws -> Bool {
        let found = found.filter { !$0.isTest && $0.end > $0.start }
        guard !found.isEmpty || !deleted.isEmpty else { return false }
        try store.write(now: now) { writer in
            var days = found.compactMap { LocalMoment($0.start, in: $0.timeZone)?.day }
            var gone: [Store::Workout] = []
            for id in deleted.map(RecordID.init) {
                guard let old = try writer.reader.find(Store::Workout.self, id) else { continue }
                days.append(old.body.day.date)
                gone.append(old.body)
                try writer.delete(Store::Workout.self, id)
                try writer.delete(SavedRunEffort.self, SavedRunEffort.id(workout: id))
            }
            guard let first = days.min(), let last = days.max() else { return }
            // A copy from another app can be on the day before or after, and so can a copy of that.
            func range(plus count: Int) -> ClosedRange<Day> {
                Day(first.adding(days: -count))...Day(last.adding(days: count))
            }
            var workouts = Dictionary(
                uniqueKeysWithValues: try writer.reader.all(Store::Workout.self, days: range(plus: 2))
                    .map { ($0.id, $0.body) })
            for workout in found {
                let id = RecordID(workout.id)
                workouts[id] = Store::Workout(workout, updating: workouts[id])
            }
            for (id, workout) in countingOnce(workouts, own: own) where range(plus: 1).contains(workout.day) {
                try writer.save(workout, id: id)
            }
            // A run that the user deleted in Health is gone here too, or our own record would bring it back.
            // That goes for our own copy of it. One from another app says nothing about ours, and doesn't keep
            // it either: it counts by itself, and nobody could leave out a record without a workout.
            // Only the phone does this, and tells the watch. The watch's Health keeps about a week, so there a
            // workout can go without the user, and the phone would delete its record of the run too.
            // After a watch shut down in a run, the recorder deletes the short copy that Health saved by itself,
            // and the phone can hear of that before it has the whole one. So a short one takes nothing with it.
            if store.role == .phone {
                for run in try writer.reader.all(RunSession.self, days: range(plus: 1))
                where gone.contains(where: { isOurs($0.sourceBundle, own: own) && run.body.isWhole($0) })
                    && !workouts.values.contains(where: {
                        isOurs($0.sourceBundle, own: own) && run.body.isRun($0)
                    })
                {
                    try writer.delete(RunSession.self, run.id)
                }
            }
            try writer.linkImports(days: range(plus: 1))
            try writer.linkCheckIns(today: today)
        }
        return !found.isEmpty
    }

    /// Takes out the workouts that were deleted in Health while nobody could hear of it. Only after all of Health was
    /// read again, because that only shows what is there.
    ///
    /// Health looks the same to an app that may read less than before, or while another phone's history is still on its
    /// way. So each workout is asked for by its ID, and none goes unless all of this holds:
    ///
    /// - It came from another app, and this phone itself had it. What our app recorded or brought in stays.
    /// - Nothing from a copy or another phone is missing in Health here, so Health has its past.
    /// - Health has at least as many as are missing.
    /// - When it is asked once more, Health shows an older one from another app, and still not this one. Without the
    ///   permission it would show only ours, and with less of it only newer ones.
    func removeDeleted(now: Date, today: Day) async throws {
        // Without a name for our own nobody can tell them from the others.
        guard store.role == .phone, own?.isEmpty == false else { return }
        let all = try store.read { try $0.all(Store::Workout.self) }
            .filter { !isOurs($0.body.sourceBundle, own: own) }
            .sorted { ($0.body.startedAt, $0.id) < ($1.body.startedAt, $1.id) }
        func there(_ workouts: [Saved<Store::Workout>]) async throws -> Set<RecordID> {
            let found = try await source.stillThere(
                of: Set(workouts.compactMap { UUID(uuidString: $0.id.text) }))
            try Task.checkCancellation()
            return Set(found.map(RecordID.init))
        }
        let here = try await there(all)
        let missing = all.filter { !here.contains($0.id) }
        guard missing.allSatisfy({ $0.deviceID == store.deviceID }), missing.count <= here.count,
            let oldest = all.first(where: { here.contains($0.id) })
        else { return }
        let gone = missing.filter { $0.body.startedAt > oldest.body.startedAt }
        guard !gone.isEmpty, try await there([oldest] + gone) == [oldest.id] else { return }
        _ = try save([], deleted: gone.compactMap { UUID(uuidString: $0.id.text) }, now: now, today: today)
    }
}

extension Store::Workout {
    /// Keeps what didn't come from Health, such as the plan it belongs to.
    init(_ found: HealthWorkout, updating old: Store::Workout?) {
        // Apple adds the ID of the watch or phone to its own bundle ID.
        let apple = "com.apple.health"
        let source = found.source.hasPrefix(apple + ".") ? apple : found.source
        var day = Day(LocalMoment(found.start, in: found.timeZone)!.day)
        var zone = found.timeZone.identifier
        // One that doesn't say where it was done stays on its day when the user travels.
        if !found.isTimeZoneKnown, let old, old.startedAt == Moment(found.start) {
            (day, zone) = (old.day, old.tz)
        }
        self =
            old
            ?? Store::Workout(
                type: found.kind.rawValue, startedAt: Moment(found.start), endedAt: Moment(found.end),
                day: day, tz: zone, sourceBundle: source)
        type = found.kind.rawValue
        startedAt = Moment(found.start)
        endedAt = Moment(found.end)
        self.day = day
        tz = zone
        sourceBundle = source
        indoor = found.isIndoor
        km = found.km
        activeMin = found.activeMinutes.flatMap { $0 > 0 ? $0 : nil }
        avgHR = found.averageHeartRate
        effort = found.effort
        effortSource = found.effort.map { _ in found.isUsersEffort ? .user : .apple }
        plannedSessionID = found.planID.map(RecordID.init) ?? plannedSessionID
        liftSessionID = found.liftID.map(RecordID.init) ?? liftSessionID
    }

    /// Which of two copies counts: our own, then the one of Apple's Workout app, then others.
    fileprivate func rank(_ own: String?) -> Int {
        liftSessionID != nil || isOurs(sourceBundle, own: own)
            ? 0 : sourceBundle.hasPrefix("com.apple.") ? 1 : 2
    }

    fileprivate var seconds: Double { endedAt.date.timeIntervalSince(startedAt.date) }

    var isOther: Bool { type == HealthWorkout.Kind.other.rawValue }

    /// Of the same type, and they overlap by at least half of the shorter one. Something else can be a copy too.
    fileprivate func isCopy(of other: Store::Workout) -> Bool {
        if isOther, !other.isOther {
            return isNamelessCopy(of: (other.startedAt, other.endedAt), isWalk: !other.loadsBody)
        }
        let overlap = overlap(with: other.startedAt, other.endedAt)
        return type == other.type && overlap > 0 && overlap >= min(seconds, other.seconds) / 2
    }

    /// An app that doesn't name a run, a ride or a lift saves it as something else, so that is a copy if most of it
    /// is in one of those. A match can have a walk recorded in it, so with a walk they have to be about the same.
    func isNamelessCopy(of time: (start: Moment, end: Moment), isWalk: Bool = false) -> Bool {
        let overlap = overlap(with: time.start, time.end)
        let longer = max(seconds, time.end.date.timeIntervalSince(time.start.date))
        return isOther && overlap > 0 && overlap >= (isWalk ? longer * 0.8 : seconds / 2)
    }

    private func overlap(with start: Moment, _ end: Moment) -> Double {
        min(endedAt, end).date.timeIntervalSince(max(startedAt, start).date)
    }
}

/// Marks copies of one workout from different apps, so that it counts once. A copy has the ID of the
/// workout it is a copy of as its `groupID`.
func countingOnce(
    _ workouts: [RecordID: Store::Workout], own: String? = nil
) -> [RecordID: Store::Workout] {
    var result = workouts
    var counted: [(id: RecordID, workout: Store::Workout)] = []
    let order = workouts.sorted {
        if $0.value.isOther != $1.value.isOther { return $1.value.isOther }
        return ($0.value.rank(own), -$0.value.seconds, $0.key)
            < ($1.value.rank(own), -$1.value.seconds, $1.key)
    }
    for (id, workout) in order {
        let original = counted.first { workout.isCopy(of: $0.workout) }
        result[id]!.counts = original == nil
        result[id]!.groupID = original?.id
        if original == nil { counted.append((id, workout)) }
    }
    return result
}
