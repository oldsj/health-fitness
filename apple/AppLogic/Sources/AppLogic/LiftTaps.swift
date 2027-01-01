import Core
import Foundation
import Store

// What the watch and the phone do with a tap during a lift, apart from the screens so that it can be tested.

/// Tells a tap that was meant from a finger that bounces, or from one that was meant for the screen before.
/// The buttons of the rest are where the big log button comes.
public struct TapGuard: Sendable {
    /// So long after a tap or a new screen, nothing is logged or undone.
    public static let pause = 0.6
    private var last = Date.distantPast
    private var end = Date.distantPast

    public init() {}

    /// A tap, or a change of the screen, also when that came by itself.
    ///
    /// - Parameter pause: Longer after a change that the user didn't make here. A shorter one after it doesn't end it.
    public mutating func note(_ now: Date, for pause: Double = Self.pause) {
        end = max(now + pause, allows(now) ? .distantPast : end)
        last = now
    }

    /// Always if the clock was set back since.
    public func allows(_ now: Date) -> Bool { now < last || now >= end }
}

extension LiftSession {
    /// Which exercise it probably is when something hurts. Between two exercises, and before the first set of
    /// the next one, it is the one before. `nil` before the lift has a set to do.
    ///
    /// - Parameter current: The set on the screen, or the one after the rest.
    public func exerciseThatHurts(current: LiftSession.Set?, isChangeover: Bool) -> Exercise? {
        let now = current.flatMap { exercise(of: $0.id) }
        let last = lastLogged.flatMap { exercise(of: $0.id) }
        guard let last, last.reason != .pain, !last.isSkipped else { return now ?? last }
        let hasBegun = now?.sets.contains { $0.state == .done } == true
        return isChangeover || !hasBegun ? last : now
    }
}

extension LiftSession.Exercise {
    /// After "Start": "top set", "warm-up 2", "lighter set 1" or "set 1".
    public func shortName(of set: LiftSession.Set) -> String {
        let number = (sets.filter { $0.role == set.role }.firstIndex { $0.id == set.id } ?? 0) + 1
        return switch set.role {
        case .top: "top set"
        case .warmup: "warm-up \(number)"
        case .backoff: "lighter set \(number)"
        case .work, .ramp: "set \(number)"
        }
    }

    /// "165 lb × 8", "20 lb help × 5" or "40 lb × 8 each side". Without a weight "5 reps".
    ///
    /// - Parameter reps: If the user set another number than the plan's.
    public func load(of set: LiftSession.Set, reps: Int? = nil) -> String {
        let isSeconds = plan.planned?.isSeconds == true
        let reps = "\(reps ?? set.goal)" + (isSeconds ? " sec" : set.weight == nil ? " reps" : "")
        return [set.weight.map(plan.exercise.words), reps + (plan.exercise.oneSided ? " each side" : "")]
            .compactMap(\.self).joined(separator: " × ")
    }
}

extension LiftExercise {
    /// As it is on the screen: "185 lb", "+12.5 lb", "Body weight", or "20 lb help".
    public func words(for weight: Weight) -> String {
        let number = abs(weight.value).formatted(.number.precision(.fractionLength(0...2)))
        let text = "\(number) \(weight.unit.rawValue)"
        guard equipment == .added else { return text }
        return weight.milli == 0 ? "Body weight" : weight.milli > 0 ? "+\(text)" : "\(text) help"
    }
}
