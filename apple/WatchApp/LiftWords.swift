import AppLogic
import Core
import Foundation
import Store

// What the lift screens say.

extension Weight {
    /// "185" or "62.5", without the sign.
    var number: String { abs(value).formatted(.number.precision(.fractionLength(0...2))) }
}

extension LiftExercise {
    /// How to load it, and whether it is for each side. `nil` when there is nothing to say.
    func loading(_ weight: Weight?, in gym: Gym) -> String? {
        let parts = [weight.flatMap { load($0, in: gym) }, oneSided ? "each side" : nil].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", ").capitalizedFirst
    }

    private func load(_ weight: Weight, in gym: Gym) -> String? {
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

    /// After "Start": "top set", "warm-up 2", "back-off 1" or "set 1".
    func shortName(of set: LiftSession.Set) -> String {
        let number = (sets.filter { $0.role == set.role }.firstIndex { $0.id == set.id } ?? 0) + 1
        return switch set.role {
        case .top: "top set"
        case .warmup: "warm-up \(number)"
        case .backoff: "back-off \(number)"
        case .work, .ramp: "set \(number)"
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
        // The unit is on the screen already, but help isn't weight.
        let load = plan.exercise.equipment == .added ? plan.exercise.words(for: weight) : weight.number
        guard sets.allSatisfy({ $0.lifted == weight }) else { return "Last time \(load) × \(reps)" }
        return "Last time \(load) × "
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

extension PlannedExercise {
    /// "3 × 5 at 185 lb", a line for each weight.
    func lines(_ exercise: LiftExercise) -> [String] {
        var groups: [(set: PlannedSet, count: Int)] = []
        for set in sets {
            if let last = groups.last?.set,
                (last.weight, last.role, last.aim) == (set.weight, set.role, set.aim)
            {
                groups[groups.count - 1].count += 1
            } else {
                groups.append((set, 1))
            }
        }
        return groups.map { set, count in
            let goal = "\(count) × \(max(set.reps, set.aim))" + (isSeconds ? " sec" : "")
            return set.weight.map { "\(goal) at \(exercise.words(for: $0).lowercasedFirst)" }
                ?? "\(goal), no weight yet"
        }
    }
}

extension LiftToday {
    /// Short, so that Start is on the screen too. When something is cut, it says what.
    var summary: String {
        let plan = lift.plan
        guard let minutes = lift.minutes, !plan.cuts.isEmpty else {
            let count = plan.exercises.count
            return "\(name), \(count == 1 ? "1 exercise" : "\(count) exercises")"
        }
        let what =
            plan.workSets < lift.allSets ? "cut to \(plan.workSets) of \(lift.allSets) sets" : "shorter rests"
        // What is never cut can still take longer.
        return "\(name), \(what)" + (plan.fits ? " to fit \(minutes) min" : ", still over \(minutes) min")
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
        return notes
    }
}

extension LiftRecorder.Heart {
    /// Something is wrong, so the screen says so.
    var isMissing: Bool {
        switch self {
        case .beats, .waiting, .none(.untilNextSet): false
        case .none: true
        }
    }
}

extension LiftRecorder.Heart.Reason {
    /// Never that the user doesn't let the heart rate be read: Health doesn't say so. The two ways through Settings are
    /// Apple's, from support.apple.com/104997 and its watch guide.
    var words: String {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "this app"
        return switch self {
        case .refused:
            """
            The app isn't allowed to save workouts, and the watch only measures for one. To allow it, open Settings \
            on your watch, then Health, Apps, \(name). Your sets are saved.
            """
        case .notStarted:
            """
            The watch couldn't start to measure. Your sets are saved. "Try again" ends a workout that another app is \
            recording.
            """
        case .takenOver:
            "Another app started a workout, and the watch measures for one at a time. Your sets are saved."
        case .ended: "The watch stopped measuring. Your sets are saved."
        case .noBeat:
            """
            Nothing came for a minute. Wear the watch a little tighter, above the wrist bone. If that doesn't help, \
            open Settings on your watch: see Health, Apps, \(name), and Privacy & Security, Health, Heart Rate.
            """
        case .untilNextSet: "It starts again with your next set."
        }
    }
}

extension RestReminder {
    var name: String {
        switch self {
        case .off: "Nothing"
        case .tap: "Tap"
        case .sound: "Tap and sound"
        }
    }

    /// To the question before the first lift.
    var answer: String { self == .off ? "No" : name }
}

/// "3:00"
func clock(_ seconds: Int) -> String {
    Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
}
