import Core
import Foundation
import Store

/// What the user said about the motion of their wrist, on the phone. It goes to the watch with the day.
public struct MotionWish: Codable, Equatable, Sendable {
    /// `nil` while it is off.
    public private(set) var onSince: Date?
    /// Everything recorded until then is deleted, on both devices.
    public private(set) var deletedAt: Date?

    public init() {}

    public var isOn: Bool { onSince != nil }
    public mutating func turn(on isOn: Bool, now: Date) { onSince = isOn ? onSince ?? now : nil }
    public mutating func delete(now: Date) { deletedAt = now }

    /// Whether the watch should have recorded this lift, and nothing is here. A lift that just ended may still be on its
    /// way.
    ///
    /// - Parameter sets: The sets that motion is here of.
    public func misses(_ lift: LiftSession, having sets: Swift.Set<RecordID>, now: Date) -> Bool {
        guard let onSince, lift.imported == nil, lift.state == .finished, let end = lift.endedAt?.date,
            onSince <= lift.startedAt.date, now.timeIntervalSince(end) > 3_600,
            deletedAt.map({ $0 < lift.startedAt.date }) ?? true
        else { return false }
        let measured = lift.exercises.filter { WristLift($0.plan) != nil }.flatMap(\.sets)
        return measured.contains { $0.state == .done } && !measured.contains { sets.contains($0.id) }
    }
}

/// The lifts whose bar speed can be worked out from the wrist. Of every other one, such as the power clean, no motion is
/// kept once the lift is over.
public enum WristLift: Sendable {
    case squat, benchPress, deadlift

    public init?(_ plan: ExercisePlan) {
        guard plan.exercise.equipment == .barbell else { return nil }
        // The app's own name if it knows the exercise, because the user may have renamed it.
        let known = KnownExercise.all.first { $0.id.text == plan.exercise.id }
        switch (known?.name ?? plan.name).lowercased() {
        case "squat", "front squat", "pause squat", "box squat", "safety bar squat", "overhead squat":
            self = .squat
        case "bench press", "incline bench press", "decline bench press", "pause bench press",
            "wide grip bench press", "close grip bench press", "floor press":
            self = .benchPress
        case "deadlift", "sumo deadlift", "deficit deadlift", "pause deadlift": self = .deadlift
        default: return nil
        }
    }
}

/// A lift that is over, and what to cut out of its motion. Without windows, all of it is only deleted.
public struct MotionDue: Equatable, Sendable {
    /// The names that it was recorded under. There are two if the phone and the watch both started it.
    let lifts: [RecordID]
    let windows: [MotionWindow]
}

extension LiftSession {
    /// Before a set is logged, at most. A longer rest is left out.
    private static let longestSet = 120.0
    /// The button is tapped after the last rep, or a moment too early.
    private static let afterTap = 3.0

    /// From the set before it until just after the tap, on whichever device that was.
    func motionWindows(_ clocks: Clocks?, on watch: RecordID) -> [MotionWindow] {
        let ahead = clocks?.ahead.map { ($0.lowerBound + $0.upperBound) / 2 } ?? 0
        func time(_ log: Log) -> Date { log.at.date - (log.device == watch ? 0 : ahead) }
        let measured = exercises.filter { WristLift($0.plan) != nil }.flatMap(\.sets)
        return measured.compactMap { set in
            guard set.state == .done, let tap = logged.filter({ $0.set == set.id }).map(time).max()
            else { return nil }
            let before = logged.filter { $0.set != set.id }.map(time).filter { $0 < tap }.max()
            return MotionWindow(
                set: set.id, from: max(before ?? .distantPast, tap - Self.longestSet), to: tap + Self.afterTap
            )
        }
    }
}

extension MotionFolder {
    /// The sets from the phone may still be on their way. If it stays away, this is how long they are waited for.
    private static let patience = 86_400.0

    /// What can be cut now: lifts that are over, once the phone has said that it has no more sets.
    public func due(in store: Store, _ file: LocalStateFile, now: Date) throws -> [MotionDue] {
        var names: [RecordID: [RecordID]] = [:]
        var due: [MotionDue] = []
        for name in liftsHere() {
            guard let lift = try store.read({ try $0.lift(name) }), lift.state != .discarded else {
                due.append(MotionDue(lifts: [name], windows: []))
                continue
            }
            if lift.state == .finished { names[lift.id, default: []].append(name) }
        }
        for (id, names) in names {
            guard let lift = try store.read({ try $0.lift(id) }) else { continue }
            let isLate = now.timeIntervalSince((lift.endedAt ?? lift.lastActivity).date) > Self.patience
            guard try isLate || file.state.peer == nil || store.inStep(on: lift, file, now: now) == .together
            else { continue }
            due.append(
                MotionDue(
                    lifts: names,
                    windows: lift.motionWindows(file.state.lifting?.clocks, on: store.deviceID)))
        }
        return due
    }
}
