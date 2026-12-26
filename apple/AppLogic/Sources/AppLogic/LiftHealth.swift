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
public struct LiftsToHealth: Sendable {
    /// Later the user may have deleted it there on purpose, or taken the access away.
    private static let days = 7

    let store: Store
    let health: any LiftHealth

    public init(_ store: Store, _ health: any LiftHealth) {
        self.store = store
        self.health = health
    }

    /// Saves the finished lifts of the last week that Health doesn't have, and the efforts that are missing
    /// there. Only for lifts that were started on this device: the other one does the same with its own.
    public func run(now: Date) async throws {
        var failure: (any Error)?
        // One that never works doesn't keep the others back.
        for lift in try recent(now: now) where lift.healthID == nil {
            do { try await save(lift, now: now) } catch { failure = error }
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

    /// - Parameter workout: What the recording of the lift was saved as, if that is known.
    @discardableResult
    public func save(_ lift: LiftSession, as workout: UUID? = nil, now: Date) async throws -> UUID? {
        guard let id = UUID(uuidString: lift.id.text), let end = lift.endedAt?.date, lift.countsInHealth
        else { return nil }
        let lastSet = lift.lastSet ?? end
        let there = try await health.workouts(ofLift: id)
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
                .filter { $0.deviceID == store.deviceID && $0.countsInHealth }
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
