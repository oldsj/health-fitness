import AppLogic
import Core
import Foundation
import Store

// What the lift screens say.

extension Weight {
    /// "185" or "62.5", without the sign.
    var number: String { abs(value).formatted(.number.precision(.fractionLength(0...2))) }
    var text: String { "\(number) \(unit.rawValue)" }
}

extension LiftExercise {
    /// As it is on the screen: "185 lb", "+12.5 lb", "Body weight", or "20 lb help".
    func words(for weight: Weight) -> String {
        guard equipment == .added else { return weight.text }
        return weight.milli == 0
            ? "Body weight" : weight.milli > 0 ? "+\(weight.text)" : "\(weight.text) help"
    }

    /// How to load it. `nil` when there is nothing to say.
    func loading(_ weight: Weight, in gym: Gym) -> String? {
        switch equipment {
        case .barbell:
            gym.platesPerSide(for: weight, exerciseID: id).map { plates in
                plates.isEmpty
                    ? "Empty bar"
                    : plates.map { Weight(milli: $0, unit: weight.unit).number }.joined(separator: " + ")
                        + " a side"
            }
        case .dumbbells: "In each hand"
        case .machine: "Pin at \(weight.number)"
        case .added: nil
        }
    }
}

extension LiftSession.Exercise {
    var isSeconds: Bool { plan.planned?.isSeconds == true }

    func reps(_ count: Int) -> String {
        isSeconds ? "\(count) sec" : count == 1 ? "1 rep" : "\(count) reps"
    }

    /// "Top set", "Warm-up 2/4", "Back-off 1/2" or "Set 1 of 3".
    func name(of set: LiftSession.Set) -> String {
        let same = sets.filter { $0.role == set.role }
        let number = (same.firstIndex { $0.id == set.id } ?? 0) + 1
        return switch set.role {
        case .top: "Top set"
        case .warmup: "Warm-up \(number)/\(same.count)"
        case .backoff: "Back-off \(number)/\(same.count)"
        case .work, .ramp: "Set \(number) of \(same.count)"
        }
    }

    /// "Last time 160 × 8, 8". `nil` the first time.
    func lastTime(for set: LiftSession.Set) -> String? {
        guard let last = plan.planned?.last else { return nil }
        let sets = last.sets.filter { $0.role == set.role }
        guard let first = sets.first, let reps = first.reps else { return nil }
        guard let weight = first.lifted, weight.milli != 0 else {
            return "Last time " + sets.compactMap(\.reps).map(String.init).joined(separator: ", ")
        }
        guard sets.allSatisfy({ $0.lifted == weight }) else { return "Last time \(weight.number) × \(reps)" }
        return "Last time \(weight.number) × "
            + sets.compactMap(\.reps).map(String.init).joined(separator: ", ")
    }

    /// What the next session starts with.
    func nextTime(_ result: LiftResult?) -> String? {
        guard let result else { return nil }
        guard let weight = result.track.weight else { return nil }
        let words = plan.exercise.words(for: weight)
        return switch result.track.reason {
        case .moreReps, .extraReps: "\(words), more reps"
        case .stepUp: words
        default: "\(words) again"
        }
    }
}

extension LiftSession.Set {
    /// "160 lb × 8"
    var load: String { [weight?.text, "\(goal)"].compactMap(\.self).joined(separator: " × ") }
}

extension LiftToday {
    /// Short, so that Start is on the screen too.
    var summary: String {
        let count = lift.plan.exercises.count
        return "\(name), \(count == 1 ? "1 exercise" : "\(count) exercises")"
    }

    /// Why it is this workout and these exercises, in short.
    var notes: [String] {
        let plan = lift.plan
        var notes = canStart ? [] : ["Nothing in it is fine to do today"]
        switch lift.departure?.reason {
        case .pain: notes.append("The other one loads what is sore")
        case .keyRunTomorrow: notes.append("Easy on your legs, for tomorrow's run")
        case .sameMuscles: notes.append("The other one works the same muscles as last time")
        case nil: break
        }
        let areas = Set(plan.skipped.compactMap(\.area)).sorted()
        if canStart, !plan.skipped.isEmpty {
            let what = areas.isEmpty ? "what you were told to avoid" : "what loads your \(areas[0].name)"
            notes.append("Without \(what)")
        }
        if !plan.fits { notes.append("This needs about \(plan.minutes) minutes") }
        return notes
    }
}
