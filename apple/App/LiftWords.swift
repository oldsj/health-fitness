import AppLogic
import Core
import Foundation
import Store

// What the app says about lifts.

extension WeightUnit {
    var name: String { self == .kg ? "Kilograms" : "Pounds" }
}

/// Thousandths as the user writes them: "82.5"
func number(_ milli: Int) -> String {
    (Double(milli) / 1_000).formatted(.number.precision(.fractionLength(0...3)).grouping(.never))
}

extension Weight {
    /// "82.5 kg"
    var text: String { "\(number(milli)) \(unit.rawValue)" }

    /// For an exercise with the body, "body weight", "+10 kg" or "20 kg of help".
    func text(_ equipment: LiftEquipment) -> String {
        guard equipment == .added else { return text }
        if milli == 0 { return "body weight" }
        return milli > 0 ? "+\(text)" : "\(Weight(milli: -milli, unit: unit).text) of help"
    }
}

extension Gym {
    /// "20 + 10 + 1.25 each side". `nil` if it can't be loaded.
    func plates(_ weight: Weight, _ exerciseID: String) -> String? {
        guard let plates = platesPerSide(for: weight, exerciseID: exerciseID) else { return nil }
        return plates.isEmpty ? "only the bar" : plates.map(number).joined(separator: " + ") + " each side"
    }
}

extension RepTarget {
    /// "5", "8–12", "30–60 s"
    var text: String { (high > low ? "\(low)–\(high)" : "\(low)") + (isSeconds ? " s" : "") }
}

extension LiftSlot {
    /// "3 × 5", "1 × 5, then 3 × 8"
    var words: String {
        switch scheme {
        case .straight(let sets): "\(sets) × \(target.text)"
        case .topAndBackoff(let backoffs, let reps): "1 × \(target.text), then \(backoffs) × \(reps.text)"
        case .ramp(let percents): "\(percents.count + 1) × \(target.text), each heavier"
        }
    }
}

extension LiftSlot {
    /// The top of the range that a set is in.
    fileprivate func most(_ set: PlannedSet) -> Int? {
        if case .topAndBackoff(_, let reps) = scheme, set.role == .backoff { return reps.high }
        return target.low == set.reps ? target.high : nil
    }
}

extension PlannedExercise {
    /// "3 × 5 at 80 kg", a line for each weight.
    ///
    /// - Parameter before: What stands before the weight.
    func lines(
        _ equipment: LiftEquipment, oneSided: Bool, slot: LiftSlot?, before: String = " at "
    ) -> [String] {
        var groups: [[PlannedSet]] = []
        for set in sets {
            if let last = groups.last?.last, last.weight == set.weight, last.role == set.role,
                last.reps == set.reps
            {
                groups[groups.count - 1].append(set)
            } else {
                groups.append([set])
            }
        }
        return groups.map { group in
            // What to try for, which can be more than what is needed.
            let aims = group.map(\.aim)
            let most = slot?.most(group[0]) ?? 0
            let reps =
                Set(aims) == [group[0].reps] && most > aims[0]
                ? "\(aims[0])–\(most)"
                : Set(aims).count == 1 ? "\(aims[0])" : aims.map(String.init).joined(separator: ", ")
            var line = Set(aims).count == 1 ? "\(group.count) × \(reps)" : "\(group.count) sets of \(reps)"
            if isSeconds { line += " s" }
            if oneSided { line += " each side" }
            if let weight = group[0].weight { line += before + weight.text(equipment) }
            return line
        }
    }
}

extension WeightReason {
    enum Direction { case up, same, down, open }

    var direction: Direction {
        switch self {
        case .stepUp: .up
        case .cutAfterMisses: .down
        case .findStart, .start: .open
        default: .same
        }
    }

    /// Why the weight is what it is.
    ///
    /// With a top set, that set alone moves the weight.
    func words(_ equipment: LiftEquipment, last: LiftTrack.LastTime?, hasTop: Bool) -> String {
        let did = hasTop ? "you did the whole top set" : "you did every rep"
        switch self {
        case .findStart:
            return "Start light and add weight each set until it feels like 7 out of 10."
        case .start: return last != nil ? "Goes on from what you lifted." : "Your starting weight."
        case .stepUp(let from):
            return equipment == .added && from.milli < 0
                ? "Less help than last time: \(did)."
                : "Up from \(from.text(equipment)): \(did) last time."
        case .moreReps: return "Same weight, one more rep in each set."
        case .extraReps(let next):
            return "A few extra reps first, because \(next.text(equipment)) is a big step."
        case .sameAfterMiss(let misses):
            return "Same weight: you missed reps last time."
                + (misses > 1 ? " One more miss and it goes down." : "")
        case .cutAfterMisses(let from):
            return "Down from \(from.text(equipment)) after 3 misses. Then it builds up again."
        case .sameAfterFewerSets: return "Same weight: you didn't get to every set last time."
        case .sameAfterHardSet: return "Same weight: the last set was very hard."
        case .sameUntilMoreSuccesses: return "Same weight until you've done it again."
        case .backToPlanned:
            return last?.hadPlannedWeight == true
                ? "Same weight: you lifted it last time, but not in every set."
                : "Back to the planned weight. You went lighter last time."
        case .heaviestThereIs:
            // A jump has no weight to go up in.
            return equipment == .added ? "Same as last time." : "Same weight: your gym has nothing heavier."
        }
    }
}

extension LiftNote {
    /// `nil` if it's already said by the reason.
    func words(_ lifting: Lifting) -> String? {
        switch self {
        case .afterGap(let days, _): "Lighter, because it has been \(days) days."
        case .sore(let area, let percent): "\(percent)% lighter for your \(area.name)."
        case .stopIfOverLimit(let area): "Stop if your \(area.name) hurts more than its limit."
        case .noIncrease(let area): "No more weight for now, because of your \(area.name)."
        case .insteadOf(let exercise): "Instead of \(lifting.name(exercise).lowercasedFirst), today only."
        case .light: "Light today. Nothing counts as a miss."
        case .backoffUnchanged: "The lighter sets stay the same, because your plates have no step between."
        case .nothingToLoad: "Your gym has no weight that fits. Check it under Your gym."
        }
    }
}

extension NextLift {
    /// Why it's this workout, and why it's short.
    func why(_ lifting: Lifting, on today: LocalDate) -> String {
        let why = whyThis(lifting, on: today)
        return needs.mostSets == nil ? why : why + " Only what's needed: the same weights, fewer sets."
    }

    private func whyThis(_ lifting: Lifting, on today: LocalDate) -> String {
        let name = lifting.workoutName(plan.workoutID)
        if isChosen { return "You picked \(name). The other one stays next." }
        if let departure {
            let other = lifting.workoutName(departure.passedOver)
            return switch departure.reason {
            case .pain: "\(other) was next, but a sore spot rules out most of it. It comes after this one."
            case .keyRunTomorrow:
                "\(other) was next, but tomorrow's run needs fresh legs. It comes after this one."
            case .sameMuscles:
                "\(other) was next, but you just trained those muscles. It comes after this one."
            }
        }
        guard lifting.workouts.count > 1 else { return "Your only workout." }
        return lastDone.map { "It's next. You last did it \($0.text())." } ?? "It's next in your list."
    }
}

extension SkippedExercise {
    func words(_ lifting: Lifting) -> String {
        let why = area.map { "because of your \($0.name)" } ?? "as you were told to"
        return "No \(lifting.name(exerciseID).lowercasedFirst) today, \(why). That's not a miss."
    }
}

extension TimeCut {
    /// `planned` names what is done today, which a sore spot may have swapped.
    func words(
        _ planned: [PlannedExercise], _ book: LiftBook, _ workoutID: String, _ lifting: Lifting
    ) -> String {
        func name(_ slotID: String) -> String {
            let id =
                planned.first { $0.slotID == slotID }?.exerciseID
                ?? book.workout(workoutID)?.slots.first { $0.id == slotID }?.exerciseID
            return id.map { lifting.name($0) } ?? ""
        }
        return switch self {
        case .shorterRests: "Shorter rests for the lighter sets"
        case .fewerSets(let slot, let sets): "\(name(slot)): \(counted(sets, "set"))"
        case .dropped(let slot): "No \(name(slot).lowercasedFirst)"
        case .fewerBackoffs(let slot, let count):
            count == 0
                ? "\(name(slot)): only the top set" : "\(name(slot)): \(counted(count, "lighter set"))"
        }
    }
}

extension LiftOutcome {
    func words(hasTop: Bool) -> String {
        switch self {
        case .success: hasTop ? "Top set done" : "Every rep done"
        case .missed: "Missed reps"
        case .fewer: "Fewer sets than planned"
        case .skipped: "Not done"
        case .held: "Didn't count for the weight"
        }
    }
}

extension SetRole {
    var name: String {
        switch self {
        case .warmup: "Warm-up"
        case .work: "Set"
        case .top: "Top set"
        case .backoff: "Lighter set"
        case .ramp: "Set"
        }
    }
}

extension LiftEquipment {
    static let choices: [LiftEquipment] = [.barbell, .dumbbells, .machine, .added]
    var name: String {
        switch self {
        case .barbell: "Barbell"
        case .dumbbells: "Dumbbells"
        case .machine: "Machine or cable"
        case .added: "Body weight"
        }
    }
}

extension Muscle {
    var name: String {
        switch self {
        case .quads: "Front of thighs"
        case .hamstrings: "Back of thighs"
        case .glutes: "Buttocks"
        case .core: "Core"
        default: rawValue.capitalizedFirst
        }
    }
}

extension MuscleKind {
    var name: String {
        switch self {
        case .legs: "Legs"
        case .push: "Push"
        case .pull: "Pull"
        case .other: "Core"
        }
    }
}

/// The rest before a set: "after 3:10"
func restWords(_ seconds: Double) -> String {
    seconds > LiftSession.longRest ? "after a long break" : "after \(clock(Int(seconds)))"
}

/// "3:00"
func clock(_ seconds: Int) -> String {
    "\(seconds / 60):" + (seconds % 60 < 10 ? "0" : "") + "\(seconds % 60)"
}
