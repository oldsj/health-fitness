import Core
import Foundation
import Store

/// Where the days of each kind come from: Apple Health, or invented ones.
public protocol DaySource: Sendable {
    /// The values of these days. A day without one isn't in it.
    func days(of kind: HealthKind, _ days: ClosedRange<LocalDate>, in timeZone: TimeZone) async throws
        -> [HealthDay]
    /// The day of the oldest sample that the app may read. `nil` if there is none, or the app may not.
    func oldest(of kind: HealthKind, in timeZone: TimeZone) async throws -> LocalDate?
    /// The day from which on the user shares it, which can itself be known only in part. `nil` if they share all of it.
    func sharedFrom(of kind: HealthKind, in timeZone: TimeZone) async throws -> LocalDate?
    /// Marks this moment, for `changes`. `nil` for a kind of which Health doesn't say what changed.
    func bookmark(of kind: HealthKind, now: Date) async throws -> Data?
    /// What came or went since a bookmark, or the first part of it.
    func changes(of kind: HealthKind, since bookmark: Data, in timeZone: TimeZone) async throws -> DayChanges
}

public struct DayChanges: Sendable {
    /// The days that something new is on.
    public var days: Set<LocalDate>
    /// Something was deleted. Health doesn't say from which day.
    public var hasDeleted: Bool
    /// There is more after the new bookmark.
    public var hasMore: Bool
    public var bookmark: Data

    public init(days: Set<LocalDate>, hasDeleted: Bool, hasMore: Bool = false, bookmark: Data) {
        self.days = days
        self.hasDeleted = hasDeleted
        self.hasMore = hasMore
        self.bookmark = bookmark
    }
}

/// Health can't be read while the phone is locked. What was being read waits, and goes on the next time.
public struct HealthIsLocked: Error { public init() {} }

/// Brings a value for each day and kind of `HealthKind.all` into `HealthDay`, for charts that come later: the last 90
/// days of every kind, then what is older, newest first. Only on the phone, and no rule looks at any of it.
///
/// After that it asks only what changed: once a day, and more often for the few kinds that a screen shows. Every
/// question costs battery, and iOS shows the user how many there were.
///
/// It can stop at any point. The next one goes on from the last whole part, and reading something twice changes
/// nothing. A kind that can't be read never stops the others.
public struct DayImport: Sendable {
    public struct Progress: Codable, Equatable, Sendable {
        struct Kind: Codable, Equatable, Sendable {
            /// Every day from this one on was read.
            var from: LocalDate
            var bookmark: Data?
            /// The user shared only what is newer than this when it was read.
            var sharedFrom: LocalDate?
            /// Everything there is was read once.
            var isIn = false
            /// When Health was last asked for the oldest day. `nil` from a version that asked every time.
            var oldestAskedOn: LocalDate?
            /// The oldest day that Health had. It moves later only when Health tells of a deletion.
            var oldest: LocalDate?
            /// Health showed nothing of it then, or less than before without telling of a deletion. So the user took
            /// the access back: then Health shows an app only what it saved itself, and nothing here may go for that.
            var isShut: Bool?
            /// Something was deleted, on a day that Health doesn't tell. So all of it has to be read again.
            var hasDeletions = false
            /// How far back that got. What was here before stays until then.
            var again: LocalDate?
            var lastAgain: LocalDate?
        }
        /// The user was in this time zone from a day on.
        struct Zone: Codable, Equatable, Sendable {
            /// `nil` for the first one, which counts for all days before too.
            var from: LocalDate?
            var id: String
        }
        var kinds: [String: Kind] = [:]
        /// When each kind was last looked at, also those that Health has nothing of. `nil` from a version that looked
        /// at all of them at once.
        var looked: [String: Date]?
        /// Oldest first. A day is always summed up in the zone that it was lived in. Otherwise each trip would change
        /// every total of all years, here and on the server.
        var zones: [Zone]?
        /// What the server has and Health here never had was looked at once, see `Reading.compareWithServer`.
        var isCompared: Bool?

        /// Two names for the same time are the same place.
        mutating func isIn(_ timeZone: TimeZone, on today: LocalDate, now: Date) {
            let last = zones?.last.flatMap { TimeZone(identifier: $0.id) }
            guard last?.secondsFromGMT(for: now) != timeZone.secondsFromGMT(for: now) else { return }
            // To the east over the date line, today can be a day that began in the last one already.
            let before = (zones ?? []).filter { zone in zone.from.map { $0 < today } ?? true }
            zones = before + [Zone(from: before.isEmpty ? nil : today, id: timeZone.identifier)]
        }

        /// These days, cut where the user came into another time zone.
        func parts(of days: ClosedRange<LocalDate>, orIn timeZone: TimeZone) -> [(
            days: ClosedRange<LocalDate>, zone: TimeZone
        )] {
            let zones = zones ?? []
            return zones.indices.compactMap { index in
                let first = max(days.lowerBound, zones[index].from ?? days.lowerBound)
                let next = index + 1 < zones.count ? zones[index + 1].from : nil
                let last = min(days.upperBound, next?.adding(days: -1) ?? days.upperBound)
                guard first <= last else { return nil }
                return (first...last, TimeZone(identifier: zones[index].id) ?? timeZone)
            }
        }

        /// Reads all of it again, beginning with today. What is here stays until its day is read.
        public mutating func readAgain(today: LocalDate) {
            for name in kinds.keys { kinds[name]!.again = today.adding(days: 1) }
            looked = nil
        }

        /// The user was just asked about more, so the next one doesn't wait. Of a kind that is here there can be an
        /// older past now: without access Health still gives an app what it saved itself.
        mutating func wasAsked() {
            for name in kinds.keys { kinds[name]!.oldestAskedOn = nil }
            looked = nil
        }
    }

    /// The first part of every kind, and what is read again at once when something was deleted.
    static let recentDays = 90
    /// Of a kind with few samples a day, and of one with thousands.
    static let daysInPart = 365
    static let denseDaysInPart = 90
    /// Health itself deletes and joins samples all the time, and doesn't say from when they were. So everything older
    /// is read again no more often than this. Without any news it is also asked so often for the oldest day.
    static let daysBetween = 7
    /// Of a kind that a screen shows, while the app is open. The screens can ask for news every minute.
    static let secondsBetween = 900.0
    /// How often it asks for more of what changed in one kind. The next time goes on from there.
    static let looksAtOnce = 20
    /// The Health of a new phone fills up over some days.
    static let daysUntilCompared = 7.0

    let store: Store
    let source: any DaySource
    let file: LocalStateFile
    var kinds = HealthKind.all

    public init(into store: Store, from source: any DaySource, file: LocalStateFile) {
        (self.store, self.source, self.file) = (store, source, file)
    }

    func begin(now: Date, in timeZone: TimeZone) -> Reading {
        Reading(job: self, now: now, timeZone: timeZone)
    }

    /// One time that it reads.
    struct Reading {
        let job: DayImport
        let now: Date
        let timeZone: TimeZone
        let today: LocalDate
        private var progress: Progress
        /// Of the kinds that can be read and have something, the day of the oldest.
        private var oldest: [String: LocalDate] = [:]
        /// Of the kinds that the user shares only a part of, the first day that is there in full.
        private var firstShared: [String: LocalDate] = [:]

        fileprivate init(job: DayImport, now: Date, timeZone: TimeZone) {
            (self.job, self.now, self.timeZone) = (job, now, timeZone)
            today = LocalMoment(now, in: timeZone)!.day
            progress = job.file.state.days ?? Progress()
            progress.isIn(timeZone, on: today, now: now)
        }

        /// Health tells it in the zone of now, which can be a day later than in the one that the day was lived in.
        private var daysOff: Int { (progress.zones?.count ?? 1) > 1 ? 1 : 0 }
        private func oldestDay(of kind: HealthKind) async throws -> LocalDate? {
            try await source.oldest(of: kind, in: timeZone)?.adding(days: -daysOff)
        }

        private var source: any DaySource { job.source }
        private var recent: LocalDate { today.adding(days: 1 - DayImport.recentDays) }

        // MARK: What is new

        /// The last 90 days of a kind the first time, and after that only what changed.
        ///
        /// - Parameter isWake: Health woke the app, and nobody is looking.
        mutating func refresh(isWake: Bool) async throws {
            var due = 0
            for kind in job.kinds {
                let (state, isDue) = (progress.kinds[kind.name], isDue(kind, isWake: isWake))
                // What is still to be read needs the oldest day also when nothing else is due.
                let isOpen = state.map { (!$0.isIn || $0.again != nil) && $0.isShut != true } ?? false
                guard isDue || isOpen else { continue }
                try await skippingErrors(of: kind) { try await $0.refresh(kind, isDue: isDue) }
                guard isDue else { continue }
                progress.looked = (progress.looked ?? [:]).merging([kind.name: now]) { $1 }
                due += 1
                // If it stops, the next one goes on here. Those that Health has nothing of are many, and quick.
                if progress.kinds[kind.name] != nil || due % 20 == 0 { try save() }
            }
            if due > 0 { try save() }
            // Health may have been emptied. Then the user gets one question about all of it, so the older days don't
            // wait for their week.
            guard try job.store.read({ try $0.isMuchMissing(of: job.kinds.map(\.names)) }) else { return }
            for (name, state) in progress.kinds where state.hasDeletions && state.isShut != true {
                progress.kinds[name]!.again = max(state.again ?? recent, recent)
                (progress.kinds[name]!.hasDeletions, progress.kinds[name]!.lastAgain) = (false, today)
            }
            try save()
        }

        private func isDue(_ kind: HealthKind, isWake: Bool) -> Bool {
            if kind.isShown, isWake { return false }
            guard let last = progress.looked?[kind.name] else { return true }
            if kind.isShown { return abs(now.timeIntervalSince(last)) >= DayImport.secondsBetween }
            return LocalMoment(last, in: timeZone)?.day != today
        }

        private mutating func refresh(_ kind: HealthKind, isDue: Bool) async throws {
            let sharedFrom = try await source.sharedFrom(of: kind, in: timeZone)
            firstShared[kind.name] = sharedFrom?.adding(days: 1 + daysOff)
            if isDue, progress.kinds[kind.name] != nil { try await readChanges(kind) }

            func isWeekAgo(_ day: LocalDate?) -> Bool {
                // Later than today is from a time when the clock was wrong.
                day.map { abs(today.days(since: $0)) >= DayImport.daysBetween } ?? true
            }
            let before = progress.kinds[kind.name]
            let startsAgain = before.map { $0.hasDeletions && isWeekAgo($0.lastAgain) } ?? false
            let sharesMore = before?.sharedFrom.map { old in sharedFrom.map { $0 < old } ?? true } ?? false
            let wasShut = before?.isShut == true
            // Nothing says that its past is another one now.
            if let before, before.isIn, before.again == nil, !startsAgain, !sharesMore, !wasShut,
                !isWeekAgo(before.oldestAskedOn)
            {
                progress.kinds[kind.name]!.sharedFrom = sharedFrom
                return
            }
            // Unless it was asked for a moment ago, because something was deleted.
            if oldest[kind.name] == nil { oldest[kind.name] = try await oldestDay(of: kind) }
            try Task.checkCancellation()
            // Where only a part is shared, the rest is left alone anyway. A day later is only another time zone.
            let known = sharedFrom == nil && before?.bookmark != nil ? before?.oldest?.adding(days: 1) : nil
            guard let oldest = oldest[kind.name], known.map({ oldest <= $0 }) ?? true else {
                // What was read stays, and what is still to be read waits.
                self.oldest[kind.name] = nil
                if var state = before {
                    (state.oldestAskedOn, state.isShut) = (today, true)
                    progress.kinds[kind.name] = state
                }
                return
            }
            var state: Progress.Kind
            if let before {
                state = before
                // All of it was in, and Health didn't tell of anything older. So the app may read more now than only
                // what it saved itself. A day more is only another time zone.
                let mayReadMore = before.isIn && oldest.adding(days: 1) < before.from
                // So the days that were empty because of it are read like new ones.
                if sharesMore || mayReadMore || wasShut {
                    try await read(kind, recent...today)
                    try distancesChanged(kind, on: nil)
                }
                if sharesMore || mayReadMore { state.from = recent }
            } else {
                // Marked first, so that nothing that changes while it reads is missed.
                let bookmark = try await source.bookmark(of: kind, now: now)
                try await read(kind, recent...today)
                state = .init(from: recent, bookmark: bookmark)
                // Runs that were read before the app was allowed this kind had no samples.
                try distancesChanged(kind, on: nil)
            }
            (state.sharedFrom, state.oldestAskedOn, state.isShut) = (sharedFrom, today, nil)
            state.oldest = min(state.oldest ?? oldest, oldest)
            // Another app can bring in its past, and the user can share more than before.
            state.isIn = oldest >= state.from
            if startsAgain || wasShut {
                state.again = max(state.again ?? recent, recent)
                (state.hasDeletions, state.lastAgain) = (false, today)
            }
            progress.kinds[kind.name] = state
        }

        private mutating func readChanges(_ kind: HealthKind) async throws {
            let from = progress.kinds[kind.name]!.from
            guard var bookmark = progress.kinds[kind.name]!.bookmark else {
                // Its past can also be another one, and Health won't say so.
                progress.kinds[kind.name]!.oldestAskedOn = nil
                return try await read(kind, max(from, today.adding(days: -9))...today)
            }
            for _ in 0..<DayImport.looksAtOnce {
                let changes: DayChanges
                do {
                    changes = try await source.changes(of: kind, since: bookmark, in: timeZone)
                } catch is UnreadableBookmark {
                    // Nobody can tell what changed. All of it is read again.
                    guard let next = try await source.bookmark(of: kind, now: now) else { return }
                    changes = DayChanges(days: [], hasDeleted: true, bookmark: next)
                    progress.kinds[kind.name]!.lastAgain = nil
                    try distancesChanged(kind, on: nil)
                }
                try Task.checkCancellation()
                // What is older than what was read is still to come, also if all of it was in.
                if changes.days.contains(where: { $0 < from }) { progress.kinds[kind.name]!.isIn = false }
                var changed = changes.days
                // Health tells the days in the zone of now, and those from before a trip had another one.
                if let since = progress.zones?.last?.from {
                    for day in changes.days where day <= since {
                        changed.formUnion([day.adding(days: -1), day.adding(days: 1)])
                    }
                }
                var days = changed.filter { from <= $0 && $0 <= today }
                if changes.hasDeleted {
                    // Asked before the bookmark moves on: later nobody could tell whether the last value was deleted
                    // or the access was taken back.
                    oldest[kind.name] = try await oldestDay(of: kind)
                    try Task.checkCancellation()
                    guard oldest[kind.name] != nil else {
                        try replace(kind, from: nil, through: today, with: [])
                        progress.kinds[kind.name] = nil
                        return
                    }
                    progress.kinds[kind.name]!.oldest = oldest[kind.name]
                    progress.kinds[kind.name]!.hasDeletions = true
                    let first = max(from, recent)
                    days.formUnion((0...today.days(since: first)).map { first.adding(days: $0) })
                }
                for part in Self.parts(of: days, most: kind.daysInPart) { try await read(kind, part) }
                if !changes.days.isEmpty { try distancesChanged(kind, on: changes.days) }
                bookmark = changes.bookmark
                progress.kinds[kind.name]!.bookmark = bookmark
                if !changes.hasMore { return }
                try save()
            }
        }

        /// The runs of these days get another look for their best stretches. `nil`: nobody can tell which days.
        private func distancesChanged(_ kind: HealthKind, on days: Set<LocalDate>?) throws {
            guard kind.name == EffortImport.kind else { return }
            try job.file.update { state in
                var efforts = state.efforts ?? .init()
                efforts.changed.formUnion(days ?? [])
                if days == nil { efforts.isAllChanged = true }
                state.efforts = efforts
            }
        }

        /// Days that are close together are read at once.
        private static func parts(of days: Set<LocalDate>, most: Int) -> [ClosedRange<LocalDate>] {
            var parts: [ClosedRange<LocalDate>] = []
            for day in days.sorted() {
                if let last = parts.last, day.days(since: last.upperBound) <= 14,
                    day.days(since: last.lowerBound) < most
                {
                    parts[parts.count - 1] = last.lowerBound...day
                } else {
                    parts.append(day...day)
                }
            }
            return parts
        }

        // MARK: What is older

        /// The newest day that something older than it is still to be read of. `nil` once everything is in.
        var openFrom: LocalDate? { open.first?.from }

        /// Those that aren't in yet, the least far back first.
        private var open: [(kind: HealthKind, from: LocalDate)] {
            var result: [(kind: HealthKind, from: LocalDate)] = []
            for kind in job.kinds where oldest[kind.name] != nil {
                guard let state = progress.kinds[kind.name], !state.isIn else { continue }
                result.append((kind, state.from))
            }
            // In the order of the list for the same day.
            guard let newest = result.map(\.from).max() else { return [] }
            return result.filter { $0.from == newest }
        }

        /// The oldest day of all that is still to come.
        var oldestDay: LocalDate? { open.isEmpty ? nil : oldest.values.min() }

        mutating func readPart() async throws {
            guard let (kind, from) = open.first, let oldest = oldest[kind.name] else { return }
            try await skippingErrors(of: kind) {
                let first = max(oldest, from.adding(days: -kind.daysInPart))
                try await $0.read(kind, first...from.adding(days: -1))
                $0.progress.kinds[kind.name]!.from = first
                $0.progress.kinds[kind.name]!.isIn = first <= oldest
                try $0.save()
            }
        }

        /// What was deleted at an unknown day is gone after this, unless it is so much that the user is asked. Nobody has
        /// to see that it reads again.
        mutating func readAgain() async throws {
            for kind in job.kinds {
                while let oldest = oldest[kind.name], let state = progress.kinds[kind.name],
                    let again = state.again
                {
                    try await skippingErrors(of: kind) {
                        let end = max(oldest, state.from)
                        let first = max(end, again.adding(days: -kind.daysInPart))
                        if first < again { try await $0.read(kind, first...again.adding(days: -1)) }
                        if first <= end {
                            // Of what is before the first day that is left, everything was deleted.
                            try $0.replace(kind, from: nil, through: end.adding(days: -1), with: [])
                            $0.progress.kinds[kind.name]!.again = nil
                        } else {
                            $0.progress.kinds[kind.name]!.again = first
                        }
                        try $0.save()
                    }
                }
            }
            let kinds = job.kinds.map(\.names)
            try job.store.write(now: now) { try $0.settleHealthDays(of: kinds) }
            try compareWithServer()
        }

        /// Asks once about what the server has and this Health doesn't: after the app was deleted and installed again,
        /// nobody told it what was deleted meanwhile. Only of kinds that Health shows, and from the days that it shows.
        private mutating func compareWithServer() throws {
            guard progress.isCompared != true,
                let link = try job.store.read({ try $0.server() }), link.isOn, link.hasReadAll,
                now.timeIntervalSince(link.beganAt) >= DayImport.daysUntilCompared * 86_400
            else { return }
            var from: [String: Day] = [:]
            for kind in job.kinds {
                guard let state = progress.kinds[kind.name] else { continue }
                guard state.isIn, state.again == nil else { return }
                if state.isShut == true { continue }
                let first = state.sharedFrom?.adding(days: 1 + daysOff) ?? LocalDate("1900-01-01")!
                for name in kind.names { from[name] = Day(first) }
            }
            // One that isn't in yet can still turn out to be in Health.
            guard !from.isEmpty else { return }
            try job.store.write(now: now) { try $0.askAboutHealthDaysOnServer(from: from) }
            progress.isCompared = true
            try save()
        }

        // MARK: Reading and saving

        private func read(_ kind: HealthKind, _ days: ClosedRange<LocalDate>) async throws {
            for (days, zone) in progress.parts(of: days, orIn: timeZone) {
                try Task.checkCancellation()
                let found = try await source.days(of: kind, days, in: zone)
                // Another one may have taken its place while Health didn't answer.
                try Task.checkCancellation()
                try replace(kind, from: days.lowerBound, through: days.upperBound, with: found)
            }
        }

        /// Days that the user doesn't share any more stay as they are: Health shows them as empty, and they aren't.
        private func replace(
            _ kind: HealthKind, from: LocalDate?, through: LocalDate, with found: [HealthDay]
        ) throws {
            let shared = firstShared[kind.name]
            let first = [from, shared].compactMap(\.self).max()
            guard first.map({ $0 <= through }) ?? true else { return }
            try job.store.write(now: now) {
                try $0.replaceHealthDays(
                    of: kind.names, from: first.map(Day.init), through: Day(through),
                    with: found.filter { day in first.map { $0 <= day.day.date } ?? true })
            }
        }

        /// The values were saved before this. If the app is closed in between, they are read once more.
        private func save() throws {
            let progress = progress
            try job.file.update { $0.days = progress }
        }

        /// An error of one kind ends only that kind, until the next time.
        private mutating func skippingErrors(
            of kind: HealthKind, _ body: (inout Reading) async throws -> Void
        ) async throws {
            do {
                try await body(&self)
            } catch {
                try Task.checkCancellation()
                // The phone is locked, or the database is full.
                if error is HealthIsLocked || error is StoreError { throw error }
                progress.kinds[kind.name] = job.file.state.days?.kinds[kind.name]
                oldest[kind.name] = nil
            }
        }
    }
}

extension HealthKind {
    fileprivate var daysInPart: Int { isDense ? DayImport.denseDaysInPart : DayImport.daysInPart }
}
