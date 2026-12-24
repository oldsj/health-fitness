import Core
import Foundation
import Store

/// Apple Health, as far as saving our own lifts goes.
public protocol LiftHealth: Sendable {
    /// The workout that this app saved for a lift. Throws when that can't be told, such as on a locked
    /// watch.
    func workout(ofLift lift: UUID) async throws -> UUID?
    /// Saves a workout that has this lift's ID and no more than its times. Used when the watch didn't
    /// record one, or lost it.
    func save(lift: UUID, from start: Date, to end: Date) async throws -> UUID
    /// How hard it was, from 1 to 10, on a workout of this app.
    func rate(_ workout: UUID, effort: Double) async throws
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

    /// Saves the finished lifts of the last week that Health doesn't have. Only those that were started on
    /// this device: the other one does the same with its own.
    public func run(now: Date) async throws {
        for lift in try missing(now: now) { try await save(lift, now: now) }
    }

    /// - Parameter workout: What the recording of the lift was saved as, if that is known.
    @discardableResult
    public func save(_ lift: LiftSession, as workout: UUID? = nil, now: Date) async throws -> UUID? {
        guard let id = UUID(uuidString: lift.id.text), let end = lift.endedAt?.date, lift.countsInHealth
        else { return nil }
        var found = workout
        if found == nil { found = try await health.workout(ofLift: id) }
        if found == nil { found = try await health.save(lift: id, from: lift.startedAt.date, to: end) }
        guard let found else { return nil }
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

    private func missing(now: Date) throws -> [LiftSession] {
        try store.read { reader in
            let from = now.addingTimeInterval(-Double(Self.days) * 86_400)
            return try reader.lifts().filter { $0.state == .finished && $0.startedAt.date > from }
                .compactMap { try reader.lift($0.id) }
                .filter { $0.healthID == nil && $0.deviceID == store.deviceID && $0.countsInHealth }
        }
    }
}

extension LiftSession {
    /// It is over and something was done in it.
    fileprivate var countsInHealth: Bool {
        state == .finished && exercises.contains { $0.doneWork > 0 } && startedAt < (endedAt ?? startedAt)
    }
}
