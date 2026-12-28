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
            /// Something was deleted, on a day that Health doesn't tell. So all of it has to be read again.
            var hasDeletions = false
            /// How far back that got. What was here before stays until then.
            var again: LocalDate?
            var lastAgain: LocalDate?
        }
        var kinds: [String: Kind] = [:]
        /// The last time that what is new was read, of every kind.
        var refreshedAt: Date?

        /// Reads all of it again, beginning with today. What is here stays until its day is read.
        public mutating func readAgain(today: LocalDate) {
            for name in kinds.keys { kinds[name]!.again = today.adding(days: 1) }
            refreshedAt = nil
        }

        /// The user was just asked about more, so the next one doesn't wait.
        mutating func wasAsked() { refreshedAt = nil }
    }

    /// The first part of every kind, and what is read again at once when something was deleted.
    static let recentDays = 90
    /// Of a kind with few samples a day, and of one with thousands.
    static let daysInPart = 365
    static let denseDaysInPart = 90
    /// Health itself deletes and joins old samples of a kind that has thousands a day. So those are read again
    /// no more often than this.
    static let denseDaysBetween = 7
    /// The screens can ask for news every minute.
    static let secondsBetween = 900.0
    /// How often it asks for more of what changed in one kind. The next time goes on from there.
    static let looksAtOnce = 20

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
        }

        private var source: any DaySource { job.source }
        private var recent: LocalDate { today.adding(days: 1 - DayImport.recentDays) }

        // MARK: What is new

        /// The last 90 days of a kind the first time, and after that only what changed.
        mutating func refresh() async throws {
            let last = progress.refreshedAt
            let isDue = last.map { abs(now.timeIntervalSince($0)) >= DayImport.secondsBetween } ?? true
            for kind in job.kinds {
                // What is still to be read needs the oldest day also when nothing else is due.
                guard isDue || progress.kinds[kind.name]?.isIn == false else { continue }
                try await skippingErrors(of: kind) { try await $0.refresh(kind, isDue: isDue) }
            }
            if isDue {
                progress.refreshedAt = now
                try save()
            }
        }

        private mutating func refresh(_ kind: HealthKind, isDue: Bool) async throws {
            let sharedFrom = try await source.sharedFrom(of: kind, in: timeZone)
            firstShared[kind.name] = sharedFrom?.adding(days: 1)
            if isDue, progress.kinds[kind.name] != nil { try await readChanges(kind) }
            let oldest = try await source.oldest(of: kind, in: timeZone)
            try Task.checkCancellation()
            guard let oldest else {
                // Without access there is nothing in it either, and then what was read stays.
                if progress.kinds[kind.name]?.hasDeletions == true {
                    try replace(kind, from: nil, through: today, with: [])
                    progress.kinds[kind.name] = nil
                    try save()
                }
                return
            }
            self.oldest[kind.name] = oldest
            if progress.kinds[kind.name] == nil {
                // Marked first, so that nothing that changes while it reads is missed.
                let bookmark = try await source.bookmark(of: kind, now: now)
                try await read(kind, recent...today)
                progress.kinds[kind.name] = .init(from: recent, bookmark: bookmark, sharedFrom: sharedFrom)
            }
            var state = progress.kinds[kind.name]!
            if let before = state.sharedFrom, sharedFrom.map({ $0 < before }) ?? true {
                // The user shares more now. So the days that were empty because of it are read like new ones.
                try await read(kind, recent...today)
                state.from = recent
            }
            state.sharedFrom = sharedFrom
            // Another app can bring in its past, and the user can share more than before.
            state.isIn = oldest >= state.from
            let mayAgain = state.lastAgain.map { today.days(since: $0) >= DayImport.denseDaysBetween } ?? true
            if state.hasDeletions, !kind.isDense || mayAgain {
                state.again = max(state.again ?? recent, recent)
                (state.hasDeletions, state.lastAgain) = (false, today)
            }
            guard state != job.file.state.days?.kinds[kind.name] else { return }
            progress.kinds[kind.name] = state
            try save()
        }

        private mutating func readChanges(_ kind: HealthKind) async throws {
            let from = progress.kinds[kind.name]!.from
            guard var bookmark = progress.kinds[kind.name]!.bookmark else {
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
                }
                try Task.checkCancellation()
                // What is older than what was read is still to come.
                var days = changes.days.filter { from <= $0 && $0 <= today }
                if changes.hasDeleted {
                    progress.kinds[kind.name]!.hasDeletions = true
                    let first = max(from, recent)
                    days.formUnion((0...today.days(since: first)).map { first.adding(days: $0) })
                }
                for part in Self.parts(of: days, most: kind.daysInPart) { try await read(kind, part) }
                bookmark = changes.bookmark
                progress.kinds[kind.name]!.bookmark = bookmark
                try save()
                if !changes.hasMore { return }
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

        /// What was deleted at an unknown day is gone after this. Nobody has to see that it reads again.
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
        }

        // MARK: Reading and saving

        private func read(_ kind: HealthKind, _ days: ClosedRange<LocalDate>) async throws {
            try Task.checkCancellation()
            let found = try await source.days(of: kind, days, in: timeZone)
            // Another one may have taken its place while Health didn't answer.
            try Task.checkCancellation()
            try replace(kind, from: days.lowerBound, through: days.upperBound, with: found)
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
