import AppLogic
import Core
import Design
import SwiftUI

/// Today's lift, below the pick: which workout and why, each exercise with its weight and why, and what was
/// cut to fit the time.
struct LiftCard: View {
    let next: NextLift
    /// What speaks against lifting today.
    var advice: String?
    @Environment(AppModel.self) private var model

    private var lifting: Lifting { model.lifting }
    private var plan: LiftPlan { next.plan }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(lifting.workoutName(plan.workoutID)).font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                if let advice { Text(advice).font(.headline) }
                Text(next.why(lifting, on: model.known.today)).foregroundStyle(.quietText)
                if lifting.workouts.count > 1 { others }
            }
            ForEach(plan.exercises, id: \.slotID) { exercise($0) }
            ForEach(plan.skipped, id: \.slotID) { Text($0.words(lifting)) }
            if plan.exercises.isEmpty { Text("Nothing in it is fine to do today.").font(.headline) }
            time
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quietFill, in: .rect(cornerRadius: 16))
    }

    private var others: some View {
        Menu("Do another one") {
            ForEach(lifting.workouts.filter { $0.workout.id != plan.workoutID }, id: \.workout.id) { other in
                Button(other.name) {
                    model.wish {
                        $0 = LiftWishes(day: $0.day)
                        $0.workoutID = other.workout.id
                    }
                }
            }
            if next.isChosen {
                Button("Back to the app's choice") { model.wish { $0 = LiftWishes(day: $0.day) } }
            }
        }
        .frame(minHeight: 44)
    }

    // MARK: One exercise

    private func exercise(_ planned: PlannedExercise) -> some View {
        let rules = next.book.exercises[planned.exerciseID]
        let equipment = rules?.equipment ?? .barbell
        return VStack(alignment: .leading, spacing: 3) {
            VStack(alignment: .leading, spacing: 3) {
                Text(lifting.name(planned.exerciseID)).font(.headline)
                let slot = next.book.workout(plan.workoutID)?.slots.first { $0.id == planned.slotID }
                ForEach(planned.lines(equipment, oneSided: rules?.oneSided ?? false, slot: slot), id: \.self)
                {
                    Text($0).font(.title3.weight(.semibold)).monospacedDigit()
                }
                if equipment == .barbell, let plates = plates(planned) {
                    Text(plates).foregroundStyle(.quietText)
                }
                if next.needSafetyBars(lifting.name).contains(planned.slotID) { Text(NextLift.safetyBars) }
                if next.needs.mostSets == nil { why(planned, equipment) }
                if let lost = next.strengthLost[planned.exerciseID] {
                    Text(
                        "About \(Int(lost.rounded()))% weaker than 6 weeks ago. One more set of it may help: add it during the lift."
                    )
                }
                ForEach(planned.notes.compactMap { $0.words(lifting) }, id: \.self) { Text($0) }
                if let last = planned.last {
                    Text("Last time, \(last.date.text()): \(last.words(equipment))").foregroundStyle(
                        .quietText)
                }
            }
            .accessibilityElement(children: .combine)
            if let swap = planned.swapOffer {
                Button("Do \(lifting.name(swap.exerciseID).lowercasedFirst) instead") {
                    model.wish { $0.swapped.insert(planned.exerciseID) }
                }
                .frame(minHeight: 44)
            }
        }
        .font(.subheadline)
    }

    /// For each weight in turn: "45 + 25 each side, then 45 + 15 each side"
    private func plates(_ planned: PlannedExercise) -> String? {
        var weights: [Weight] = []
        for weight in planned.sets.compactMap(\.weight) where weights.last != weight {
            weights.append(weight)
        }
        let plates = weights.compactMap { next.book.gym.plates($0, planned.exerciseID) }
        return plates.isEmpty ? nil : plates.joined(separator: ", then ").capitalizedFirst
    }

    /// Up, the same or down, and why. A day that holds the weight back says so in its notes.
    @ViewBuilder private func why(_ planned: PlannedExercise, _ equipment: LiftEquipment) -> some View {
        let isLighter = planned.notes.contains {
            switch $0 {
            case .afterGap, .sore, .light: true
            default: false
            }
        }
        if !isLighter || planned.sets.first?.weight == nil {
            let words = planned.reason.words(
                equipment, hasHistory: planned.last != nil, hasTop: planned.sets.contains { $0.role == .top })
            switch planned.reason.direction {
            case .up: Label(words, systemImage: "arrow.up")
            case .same: Label(words, systemImage: "equal")
            case .down: Label(words, systemImage: "arrow.down")
            case .open: Text(words)
            }
        }
    }

    // MARK: Time

    private var time: some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper(
                value: Binding {
                    next.minutes ?? min(180, (plan.minutes + 4) / 5 * 5)
                } set: { minutes in
                    model.wish { $0.minutes = minutes }
                }, in: 10...180,
                step: 5
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    if let minutes = next.minutes {
                        Text("Time you have: \(minutes) min").font(.headline)
                        Text(
                            plan.fits
                                ? "This takes about \(plan.minutes)." : "This needs about \(plan.minutes)."
                        )
                        .foregroundStyle(.quietText)
                    } else {
                        Text("About \(plan.minutes) min").font(.headline)
                        Text("Less time today? Set it here.").foregroundStyle(.quietText)
                    }
                }
            }
            if !plan.cuts.isEmpty || !next.needs.keptCuts.isEmpty {
                Text("To fit the time").font(.headline)
                ForEach(plan.cuts, id: \.self) { cut in
                    HStack {
                        Text(cut.words(plan.exercises, next.book, plan.workoutID, lifting))
                        Spacer(minLength: 8)
                        Button("Put back") { model.wish { $0.keptCuts.insert(cut) } }.frame(minHeight: 44)
                    }
                }
                if !next.needs.keptCuts.isEmpty {
                    Button("Cut to fit again") { model.wish { $0.keptCuts = [] } }.frame(minHeight: 44)
                }
            }
        }
        .font(.subheadline)
    }
}

extension LiftTrack.LastTime {
    /// "5, 5, 4 at 80 kg", for each weight.
    fileprivate func words(_ equipment: LiftEquipment) -> String {
        var groups: [(weight: Weight?, reps: [Int])] = []
        for set in sets {
            let reps = min(set.reps ?? 0, set.otherSideReps ?? .max)
            if let last = groups.last, last.weight == set.lifted {
                groups[groups.count - 1].reps.append(reps)
            } else {
                groups.append((set.lifted, [reps]))
            }
        }
        return groups.map { group in
            let reps = group.reps.map(String.init).joined(separator: ", ")
            return group.weight.map { "\(reps) at \($0.text(equipment))" } ?? reps
        }.joined(separator: ", then ")
    }
}
