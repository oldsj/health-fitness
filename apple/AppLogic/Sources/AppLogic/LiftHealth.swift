import Core
import Foundation
import Store

/// Apple Health, as far as saving our own lifts goes.
public protocol LiftHealth: Sendable {
    /// The workouts of this app that have a lift's ID. Throws when that can't be told, such as on a locked
    /// watch.
    func workouts(ofLift lift: UUID) async throws -> [WorkoutOfLift]
    /// Saves a workout that has this lift's ID and no more than its times. Used when the watch didn't
    /// record one, or lost it. Health replaces one of the same lift that has a lower version.
    func save(lift: UUID, from start: Date, to end: Date, version: Int) async throws -> UUID
    /// Only workouts of this app.
    func delete(_ workouts: [UUID]) async throws
    /// Whether a workout of this app has an effort from the user. Throws when that can't be told.
    func isRated(_ workout: UUID) async throws -> Bool
    /// How hard it was, from 1 to 10, on a workout of this app.
    func rate(_ workout: UUID, effort: Double) async throws
}

/// A workout in Health with the ID of one of our lifts.
public struct WorkoutOfLift: Hashable, Sendable {
    public let id: UUID
    public let end: Date
    public let version: Int

    public init(id: UUID, end: Date, version: Int) {
        self.id = id
        self.end = end
        self.version = version
    }

    /// When the watch shuts down during a lift, Health saves the recording by itself, and it ends too early.
    /// One that has the last set in it is never replaced.
    func isShort(lastSet: Date) -> Bool { end < lastSet - 1 }
}

extension [WorkoutOfLift] {
    /// The one to keep.
    public func whole(lastSet: Date) -> WorkoutOfLift? {
        filter { !$0.isShort(lastSet: lastSet) }.max { $0.end < $1.end }
    }
    /// For the next one, which replaces these. Never the version that the recording has from its start, because
    /// Health may still save that by itself.
    public var nextVersion: Int { (map(\.version).max() ?? 1) + 1 }
}

/// Makes sure that Health gets one workout for each lift, also after a crash at the worst moment. It can be
/// run at any time and any number of times.
///
/// The phone and the watch are two apps to Health, and it never puts a workout of one in place of the other's. So each
/// works out by itself which of them saves:
///
/// 1. The watch saves a lift that it recorded, whoever started it, and one that was started on it.
/// 2. The phone saves a plain workout for a lift that was started on it, unless the watch has said that it records that
///    one. If the watch then never saves it, the phone does after a day.
/// 3. The watch's workout always counts, because it has the heart rate. If it comes later, out of a watch that was out of
///    reach, the phone deletes its own plain one.
public struct LiftsToHealth: Sendable {
    /// Later the user may have deleted it there on purpose, or taken the access away.
    private static let days = 7
    /// So long the phone waits for the workout of a watch that said it records the lift.
    static let patience = 86_400.0

    let store: Store
    let health: any LiftHealth
    let file: LocalStateFile?

    public init(_ store: Store, _ health: any LiftHealth, _ file: LocalStateFile? = nil) {
        self.store = store
        self.health = health
        self.file = file
    }

    /// Saves the finished lifts of the last week that Health doesn't have, and the efforts that are missing
    /// there. And leaves no second workout of a lift behind.
    public func run(now: Date) async throws {
        var failure: (any Error)?
        do { try await takeOverMerged(now: now) } catch { failure = error }
        // One that never works doesn't keep the others back.
        for lift in try recent(now: now) {
            do {
                if lift.healthID == nil {
                    try await save(lift, now: now)
                } else {
                    try await keepOne(of: lift, now: now)
                }
            } catch { failure = error }
        }
        for lift in try recent(now: now) {
            // Not with `rate`, which would save a workout again that the user deleted in Health.
            guard let effort = lift.effort, let workout = lift.healthID.flatMap({ UUID(uuidString: $0.text) })
            else { continue }
            do {
                if try await !health.isRated(workout) { try await health.rate(workout, effort: effort) }
            } catch { failure = error }
        }
        if let failure { throw failure }
    }

    /// Rules 1 and 2.
    ///
    /// - Parameter there: The workouts of this device for it.
    private func isOurs(_ lift: LiftSession, _ there: [WorkoutOfLift], now: Date) -> Bool {
        let isStartedHere = lift.deviceID == store.deviceID
        let recorded = file?.state.lifting?.recorded ?? []
        let isRecorded = ([lift.id] + merged(into: lift.id)).contains { recorded.contains($0.text) }
        guard store.role == .phone else { return isStartedHere || isRecorded || !there.isEmpty }
        let isLate = lift.endedAt.map { now.timeIntervalSince($0.date) >= Self.patience } == true
        return isStartedHere && (!isRecorded || isLate)
    }

    /// Rule 3, for a lift that has a workout in Health.
    private func keepOne(of lift: LiftSession, now: Date) async throws {
        guard let id = UUID(uuidString: lift.id.text), let end = lift.endedAt?.date else { return }
        let merged = merged(into: lift.id)
        // The phone never saves another.
        guard store.role != .phone || lift.deviceID == store.deviceID || !merged.isEmpty else { return }
        var there: [WorkoutOfLift] = []
        for lift in [id] + merged.compactMap({ UUID(uuidString: $0.text) }) {
            there += try await health.workouts(ofLift: lift)
        }
        guard !there.isEmpty, !there.contains(where: { RecordID($0.id) == lift.healthID }) else { return }
        if store.role != .phone, let whole = there.whole(lastSet: lift.lastSet ?? end) {
            // The phone saved one without knowing of this one.
            try await save(lift, as: whole.id, now: now)
        } else {
            try await health.delete(there.map(\.id))
        }
    }

    /// On the phone: the lifts that it put into this one.
    private func merged(into lift: RecordID) -> [RecordID] {
        (file?.state.lifting?.merged ?? [:]).filter { $0.value == lift.text }.keys.sorted()
            .compactMap { RecordID($0) }
    }

    /// Both devices started the lift while they were apart. What the watch saved for its own is the workout of both.
    private func takeOverMerged(now: Date) async throws {
        for (second, first) in file?.state.lifting?.merged ?? [:] {
            guard let second = try RecordID(second).flatMap({ id in try store.read { try $0.lift(id) } }),
                let first = try RecordID(first).flatMap({ id in try store.read { try $0.lift(id) } }),
                second.deviceID != store.deviceID, first.state != .discarded,
                let workout = second.healthID, workout != first.healthID,
                let id = UUID(uuidString: first.id.text)
            else { continue }
            if let old = first.healthID {
                // Another one of the watch's stays.
                let own = try await health.workouts(ofLift: id)
                guard own.contains(where: { RecordID($0.id) == old }) else { continue }
            }
            try store.write(now: now) { try $0.editLift(first.id, healthID: workout) }
        }
    }

    /// Nothing for a lift that the other device saves.
    ///
    /// - Parameter workout: What the recording of the lift was saved as, if that is known.
    @discardableResult
    public func save(_ lift: LiftSession, as workout: UUID? = nil, now: Date) async throws -> UUID? {
        guard let id = UUID(uuidString: lift.id.text), let end = lift.endedAt?.date, lift.countsInHealth
        else { return nil }
        let lastSet = lift.lastSet ?? end
        let there = try await health.workouts(ofLift: id)
        guard workout != nil || isOurs(lift, there, now: now) else { return nil }
        var found = workout ?? there.whole(lastSet: lastSet)?.id
        if found == nil {
            found = try await health.save(
                lift: id, from: lift.startedAt.date, to: end, version: there.nextVersion)
        }
        guard let found else { return nil }
        // Health has replaced the short ones by now, or they go here. Before that, they are all there is.
        let short = try await health.workouts(ofLift: id)
            .filter { $0.id != found && $0.isShort(lastSet: lastSet) }
        if !short.isEmpty { try await health.delete(short.map(\.id)) }
        if lift.healthID != RecordID(found) {
            try store.write(now: now) { try $0.editLift(lift.id, healthID: RecordID(found)) }
        }
        return found
    }

    /// Saves the effort here and in Health. If Health can't take it now, the lift still has it.
    public func rate(_ lift: LiftSession, effort: Double, now: Date) async throws {
        if lift.effort != effort { try store.write(now: now) { try $0.editLift(lift.id, effort: effort) } }
        guard let workout = try await save(lift, now: now) else { return }
        try await health.rate(workout, effort: effort)
    }

    private func recent(now: Date) throws -> [LiftSession] {
        try store.read { reader in
            let from = now.addingTimeInterval(-Double(Self.days) * 86_400)
            return try reader.lifts().filter { $0.state == .finished && $0.startedAt.date > from }
                .compactMap { try reader.lift($0.id) }
                .filter(\.countsInHealth)
        }
    }
}

extension LiftSession {
    /// When the last set was done.
    public var lastSet: Date? {
        exercises.flatMap(\.sets).filter { $0.state == .done }.compactMap { $0.loggedAt?.date }.max()
    }

    /// It is over and something was done in it. The app that an imported one came from has saved it there itself.
    fileprivate var countsInHealth: Bool {
        state == .finished && imported == nil && exercises.contains { $0.doneWork > 0 }
            && startedAt < (endedAt ?? startedAt)
    }
}
