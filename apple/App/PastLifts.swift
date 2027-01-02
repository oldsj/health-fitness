import AppLogic
import Core
import Design
import Store
import SwiftUI

struct PastLiftRow: View {
    let lift: LiftSummary

    var body: some View {
        NavigationLink {
            PastLiftScreen(id: lift.id)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(lift.workoutName), \(lift.day.date.text())").font(.headline)
                Text(lift.setsDone).font(.subheadline).foregroundStyle(.quietText)
            }
        }
    }
}

/// One lift with every set. A tap on a set corrects it.
struct PastLiftScreen: View {
    let id: RecordID
    @State private var editing: LiftSession.Set?
    @Environment(AppModel.self) private var model

    var body: some View {
        // Read again after every correction, because `lifting` is new then.
        let _ = model.lifting.past
        if let (lift, results) = model.lift(id) {
            let rests = lift.rests
            List {
                let barSets = lift.barSets
                let wristSets = lift.wristSets.filter { model.wristMotion.sets.contains($0.id) }
                let isMissing =
                    model.wristMotion.isRead
                    && model.local.motion?.misses(lift, having: model.wristMotion.sets, now: .now) == true
                if !barSets.isEmpty || !wristSets.isEmpty || isMissing {
                    Section {
                        if !barSets.isEmpty {
                            NavigationLink("Bar path and speed") { BarScreen(sets: barSets) }
                        }
                        WristRows(sets: wristSets, isMissing: isMissing)
                    } footer: {
                        if !wristSets.isEmpty {
                            Text(
                                "Measured at your wrist, and not yet checked against a camera. It changes nothing in your plan."
                            )
                        }
                    }
                }
                if let records = model.records, let note = records.note(on: id) {
                    Section(records.card(note.key)?.title ?? "") { RecordNoteView(workout: id) }
                }
                ForEach(lift.exercises) { exercise in
                    let rules = exercise.plan.exercise
                    Section {
                        ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                            Button {
                                editing = set
                            } label: {
                                row(set, exercise, index, after: rests[set.id])
                            }
                        }
                        if let note = exercise.note { Text(note).foregroundStyle(.quietText) }
                    } header: {
                        Text(exercise.plan.name)
                    } footer: {
                        if lift.imported == nil,
                            let result = results.first(where: { $0.exercise == exercise.id })
                        {
                            Text(
                                [
                                    result.outcome.words(hasTop: exercise.sets.contains { $0.role == .top }),
                                    result.track.weight.map {
                                        "next time \($0.text(rules.equipment))"
                                            + (result.track.reason == .moreReps ? " for one more rep" : "")
                                    },
                                ].compactMap(\.self).joined(separator: ", ") + ".")
                        }
                    }
                }
                if let note = lift.note { Section("Note") { Text(note) } }
                if lift.imported != nil {
                    Section {
                    } footer: {
                        Text(
                            "From StrongLifts. It doesn't say what was planned, so nothing counts as missed.")
                    }
                }
            }
            .readsRecords()
            .task { await model.lookAtWristMotion() }
            .navigationTitle("\(lift.start.workoutName), \(lift.day.date.text())")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editing) { set in
                if let exercise = lift.exercises.first(where: { $0.sets.contains { $0.id == set.id } }) {
                    SetEditor(lift: lift, exercise: exercise, set: set)
                }
            }
        }
    }

    private func row(
        _ set: LiftSession.Set, _ exercise: LiftSession.Exercise, _ index: Int, after rest: Double?
    ) -> some View {
        let same = exercise.sets.prefix(index + 1).count { $0.role == set.role }
        let hasMore = exercise.sets.count { $0.role == set.role } > 1
        return LabeledContent {
            let words = Text(set.words(exercise.plan))
                .foregroundStyle(set.state == .done ? .mainText : .quietText)
            if let rest {
                Text("\(words)\(Text(", " + restWords(rest)).foregroundStyle(.quietText))")
            } else {
                words
            }
        } label: {
            Text(hasMore ? "\(set.role.name) \(same)" : set.role.name).foregroundStyle(.mainText)
        }
        .monospacedDigit()
        .accessibilityHint("Corrects this set")
    }
}

extension LiftSession.Set {
    /// "5 × 80 kg", or "Not done"
    func words(_ plan: ExercisePlan) -> String {
        guard state == .done, let result else { return "Not done" }
        let unit = plan.slot.target.isSeconds ? " s" : ""
        let reps = [result.reps, result.otherSideReps].compactMap(\.self).map { "\($0)\(unit)" }
            .joined(separator: " and ")
        guard let weight else { return "\(reps) reps" }
        return plan.exercise.equipment == .added
            ? "\(reps), \(weight.text(.added))" : "\(reps) × \(weight.text)"
    }
}

/// What was really done in one set.
private struct SetEditor: View {
    let lift: LiftSession
    let exercise: LiftSession.Exercise
    let set: LiftSession.Set
    @State private var isDone: Bool
    @State private var reps: Int
    @State private var otherSide: Int
    @State private var weight: Weight?
    @Environment(AppModel.self) private var model

    init(lift: LiftSession, exercise: LiftSession.Exercise, set: LiftSession.Set) {
        (self.lift, self.exercise, self.set) = (lift, exercise, set)
        _isDone = State(initialValue: set.state == .done)
        let reps = set.result?.reps ?? set.plan.reps
        _reps = State(initialValue: reps)
        _otherSide = State(initialValue: set.result?.otherSideReps ?? reps)
        _weight = State(initialValue: set.weight)
    }

    private var rules: LiftExercise { exercise.plan.exercise }
    private var isSeconds: Bool { exercise.plan.slot.target.isSeconds }

    var body: some View {
        NavigationStack {
            Form {
                Section { Toggle("Done", isOn: $isDone) }
                if isDone {
                    Section {
                        let unit = isSeconds ? " s" : ""
                        let step = isSeconds ? 5 : 1
                        let name = isSeconds ? "Seconds" : "Reps"
                        stepper(rules.oneSided ? "\(name), first side" : name, reps, 0...999, by: step, unit)
                        { reps = $0 }
                        if rules.oneSided {
                            stepper("\(name), other side", otherSide, 0...999, by: step, unit) {
                                otherSide = $0
                            }
                        }
                        WeightRows(
                            equipment: rules.equipment, unit: weight?.unit ?? lift.start.gym.unit,
                            weight: $weight)
                    } footer: {
                        Text("The weights of later lifts are worked out again.")
                    }
                } else if set.state == .done {
                    Section { Text("The set counts as not done, so the lift had fewer sets.") }
                }
            }
            .navigationTitle(exercise.plan.name)
            .closesKeyboard()
            .sheetButtons {
                model.save { writer in
                    if isDone {
                        try writer.logSet(
                            set.id, in: lift.id, reps: reps, otherSideReps: rules.oneSided ? otherSide : nil,
                            weight: weight)
                    } else if set.state == .done {
                        try writer.reopenSet(set, in: lift.id)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
