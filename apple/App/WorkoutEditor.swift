import AppLogic
import Core
import Design
import Store
import SwiftUI

/// One workout: its name, its exercises in order, and the time for it.
struct WorkoutEditor: View {
    @State var draft: WorkoutDraft
    @State private var original: WorkoutDraft?
    /// Two weights become one. Asked one at a time, with the ones that stay so far.
    @State private var question: WeightQuestion?
    @State private var keeping: Set<RecordID> = []
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name") {
                        TextField("Name", text: $draft.name).multilineTextAlignment(.trailing)
                    }
                }
                let plan = draft.plan
                Section {
                    ForEach(draft.slots, id: \.id) { slot in
                        NavigationLink {
                            SlotEditor(draft: $draft, id: slot.id)
                        } label: {
                            SlotRow(
                                draft: draft, slot: slot, plan: plan?.exercises.first { $0.slotID == slot.id }
                            )
                        }
                        .swipeActions(edge: .leading) { Button("Copy") { draft.copySlot(slot.id) } }
                    }
                    .onMove { draft.slots.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { draft.slots.remove(atOffsets: $0) }
                    NavigationLink {
                        ExercisePicker(draft: $draft)
                    } label: {
                        Label("Add exercises", systemImage: "plus")
                    }
                } header: {
                    HStack {
                        Text("Exercises")
                        Spacer()
                        if draft.slots.count > 1 { EditButton().font(.subheadline).textCase(nil) }
                    }
                } footer: {
                    if let plan, !draft.slots.isEmpty {
                        Text(
                            "About \(plan.minutes) min with warm-ups and rests. The first two count as the main ones."
                        )
                    }
                }
                Section {
                    Toggle(
                        "Its own time limit",
                        isOn: Binding {
                            draft.minutes != nil
                        } set: {
                            draft.minutes = $0 ? 40 : nil
                        })
                    if let minutes = draft.minutes {
                        Stepper(
                            value: Binding {
                                minutes
                            } set: {
                                draft.minutes = $0
                            }, in: 10...180, step: 5
                        ) {
                            LabeledContent("At most", value: "\(minutes) min").monospacedDigit()
                        }
                    }
                } footer: {
                    Text(
                        """
                        If it takes longer, the app shortens rests first, then leaves out the least important \
                        sets. You see each cut before you start and can put it back. Without a limit here it \
                        uses the time for a lift from Settings, \(model.week?.liftMinutes ?? 40) min.
                        """)
                }
            }
            .navigationTitle(draft.name.isEmpty ? "Workout" : draft.name)
            .closesKeyboard()
            .sheetButtons(isReady: draft.isReady, save: save)
            .interactiveDismissDisabled(original != nil && draft != original)
            .onAppear { original = original ?? draft }
            .confirmationDialog(
                "Which weight stays?",
                isPresented: Binding {
                    question != nil
                } set: {
                    if !$0 { question = nil }
                },
                titleVisibility: .visible, presenting: question?.choices.first
            ) { choice in
                ForEach(choice.tracks.sorted { $0.key < $1.key }, id: \.key) { id, track in
                    Button(track.weight?.text(equipment(choice)) ?? "Find a new one") {
                        keeping.insert(id)
                        if save() { dismiss() }
                    }
                }
            } message: { choice in
                Text(
                    """
                    \(draft.exercise(choice.exercise.text)?.name ?? "This exercise") now has the same sets in two \
                    workouts, so it goes on with one weight.
                    """)
            }
        }
    }

    private func equipment(_ choice: TrackChoice) -> LiftEquipment {
        draft.exercise(choice.exercise.text)?.rules.equipment ?? .barbell
    }

    private func save() -> Bool {
        do {
            question = nil
            return try model.save(draft, keeping: keeping)
        } catch {
            question = error
            return false
        }
    }
}

private struct SlotRow: View {
    let draft: WorkoutDraft
    let slot: LiftSlot
    let plan: PlannedExercise?

    var body: some View {
        let exercise = draft.exercise(slot.exerciseID)
        VStack(alignment: .leading, spacing: 2) {
            Text(exercise?.name ?? "Exercise").font(.headline)
            if let plan, plan.sets.first?.weight != nil, let rules = exercise?.rules {
                ForEach(plan.lines(rules.equipment, oneSided: rules.oneSided, slot: slot), id: \.self) {
                    Text($0)
                }
            } else {
                Text(slot.words)
                Text("Find the weight in the first lift")
            }
        }
        .foregroundStyle(.mainText)
        .accessibilityElement(children: .combine)
    }
}

/// One exercise in one workout: sets, reps and weight on top, and what holds for it in every workout below.
struct SlotEditor: View {
    @Binding var draft: WorkoutDraft
    let id: String
    @Environment(\.dismiss) private var dismiss

    /// The page can still be drawn once more after its exercise was removed.
    private var slot: LiftSlot? { draft.slots.first { $0.id == id } }

    var body: some View {
        if let slot, let exercise = draft.exercise(slot.exerciseID) {
            let rules = exercise.rules
            Form {
                weight(slot, rules)
                sets(slot)
                RuleRows(draft: $draft, slot: slot, exercise: exercise)
                Section {
                    Toggle("Fine to leave out when time is short", isOn: change(\.isOptional, slot))
                    Picker("Counts as", selection: change(\.size, slot)) {
                        Text("By its place").tag(LiftSlot.Size?.none)
                        Text("A main one").tag(LiftSlot.Size?.some(.main))
                        Text("A smaller one").tag(LiftSlot.Size?.some(.smaller))
                    }
                } header: {
                    Text("When time is short")
                }
                Section {
                    Button("Copy in this workout") {
                        draft.copySlot(id)
                        dismiss()
                    }
                    Button("Remove from this workout", role: .destructive) {
                        dismiss()
                        draft.removeSlot(id)
                    }
                }
            }
            .navigationTitle(exercise.name)
            .navigationBarTitleDisplayMode(.inline)
            .closesKeyboard()
        }
    }

    private func change<Value>(_ path: WritableKeyPath<LiftSlot, Value>, _ slot: LiftSlot) -> Binding<Value> {
        Binding {
            (self.slot ?? slot)[keyPath: path]
        } set: { value in
            guard let index = draft.slots.firstIndex(where: { $0.id == id }) else { return }
            draft.slots[index][keyPath: path] = value
        }
    }

    // MARK: Weight

    private func weight(_ slot: LiftSlot, _ rules: LiftExercise) -> some View {
        let loads = draft.loads(slot.exerciseID)
        let weight = draft.weights[id]
        return Section {
            WeightRows(
                equipment: rules.equipment, unit: draft.gym.unit,
                weight: Binding {
                    draft.weights[id]
                } set: { new in
                    if let new, new.milli < 0, draft.gym.assistance[slot.exerciseID, default: []].isEmpty {
                        draft.gym.assistance[slot.exerciseID] = Gym.usualHelp(draft.gym.unit)
                    }
                    draft.setWeight(new, of: id)
                }, loads: loads)
            if let weight, let loads, !loads.contains(weight), let fit = loads.fit(weight) {
                Button("Use \(fit.text(rules.equipment))") { draft.setWeight(fit, of: id) }
            }
        } header: {
            Text("Next weight")
        } footer: {
            Text(note(weight, loads, slot, rules))
        }
    }

    private func note(_ weight: Weight?, _ loads: LoadableWeights?, _ slot: LiftSlot, _ rules: LiftExercise)
        -> String
    {
        guard let weight else {
            return """
                Leave it open if you don't know it. In the first lift, start light and add weight each set until it \
                feels like 7 out of 10.
                """
        }
        if let loads, !loads.contains(weight) {
            guard let fit = loads.fit(weight) else { return "Your gym has nothing like that." }
            return
                "Your gym can't load \(weight.text(rules.equipment)). The nearest is \(fit.text(rules.equipment))."
        }
        if rules.equipment == .barbell, let plates = draft.gym.plates(weight, slot.exerciseID) {
            return "\(plates.capitalizedFirst)."
        }
        return ""
    }

    // MARK: Sets

    private enum Style: Hashable { case straight, top, ramp }

    private func style(_ slot: LiftSlot) -> Binding<Style> {
        Binding {
            switch (self.slot ?? slot).scheme {
            case .straight: .straight
            case .topAndBackoff: .top
            case .ramp: .ramp
            }
        } set: { style in
            guard let index = draft.slots.firstIndex(where: { $0.id == id }) else { return }
            let count = max(2, slot.scheme.setCount)
            draft.slots[index].scheme =
                switch style {
                case .straight: .straight(sets: count)
                case .top:
                    .topAndBackoff(
                        backoffs: count - 1, reps: slot.target.isSeconds ? slot.target : RepTarget(8))
                case .ramp: .ramp(percents: Self.percents(count - 1))
                }
        }
    }

    /// Even steps up to the last set.
    private static func percents(_ count: Int) -> [Int] {
        (0..<count).map { max(40, 100 - 15 * (count - $0)) }
    }

    @ViewBuilder private func sets(_ slot: LiftSlot) -> some View {
        let scheme = change(\.scheme, slot)
        Section {
            Picker("Kind of sets", selection: style(slot)) {
                Text("All the same").tag(Style.straight)
                Text("Top set, then lighter").tag(Style.top)
                Text("Each heavier").tag(Style.ramp)
            }
            // Its own page, because a menu cuts the words short with large text.
            .pickerStyle(.navigationLink)
            switch slot.scheme {
            case .straight(let count):
                stepper("Sets", count, 1...12) { scheme.wrappedValue = .straight(sets: $0) }
            case .topAndBackoff: EmptyView()
            case .ramp(let percents):
                stepper("Sets before the last", percents.count, 1...6) {
                    scheme.wrappedValue = .ramp(percents: Self.percents($0))
                }
                ForEach(percents.indices, id: \.self) { index in
                    stepper("Set \(index + 1)", percents[index], 10...95, by: 5, "% of the last") {
                        var changed = percents
                        changed[index] = $0
                        scheme.wrappedValue = .ramp(percents: changed)
                    }
                }
            }
            TargetRows(
                name: slot.scheme.isTop ? "Reps in the top set" : "Reps", target: change(\.target, slot))
        } header: {
            Text("Sets and reps")
        }
        if case .topAndBackoff(let count, let reps) = slot.scheme {
            Section {
                stepper("Sets", count, 1...10) {
                    scheme.wrappedValue = .topAndBackoff(backoffs: $0, reps: reps)
                }
                TargetRows(
                    name: "Reps",
                    target: Binding {
                        reps
                    } set: {
                        scheme.wrappedValue = .topAndBackoff(backoffs: count, reps: $0)
                    })
                stepper("Lighter by", slot.backoffDrop ?? draft.usualDrop, 5...50, by: 5, "%") {
                    change(\.backoffDrop, slot).wrappedValue = $0
                }
            } header: {
                Text("Lighter sets")
            } footer: {
                Text("They follow the top set you really did. Only the top set moves the weight.")
            }
        }
    }
}

extension SetScheme {
    fileprivate var isTop: Bool { if case .topAndBackoff = self { true } else { false } }
}

/// A stepper with its number, which wraps with large text.
@MainActor func stepper(
    _ name: String, _ value: Int, _ range: ClosedRange<Int>, by step: Int = 1, _ unit: String = "",
    set: @escaping @MainActor (Int) -> Void
) -> some View {
    Stepper(
        value: Binding {
            value
        } set: {
            set($0)
        }, in: range, step: step
    ) {
        StepperLabel(name: name, value: "\(value)\(unit)")
    }
}

/// The number goes under the name with large text, so that no word is broken.
private struct StepperLabel: View {
    let name: String
    let value: String
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if size.isAccessibilitySize {
            VStack(alignment: .leading) {
                Text(name)
                Text(value).foregroundStyle(.quietText)
            }
            .monospacedDigit()
        } else {
            LabeledContent(name, value: value).monospacedDigit()
        }
    }
}

/// How many reps, or seconds: one number, or a range to build up in.
private struct TargetRows: View {
    let name: String
    @Binding var target: RepTarget

    var body: some View {
        let isRange = target.high > target.low
        let step = target.isSeconds ? 5 : 1
        let most = target.isSeconds ? 300 : 50
        let unit = target.isSeconds ? " s" : ""
        stepper(isRange ? "\(name), from" : name, target.low, step...most, by: step, unit) { low in
            let width = target.high - target.low
            target = RepTarget(low, to: min(most, low + width), isSeconds: target.isSeconds)
        }
        if isRange {
            stepper("Up to", target.high, (target.low + step)...(most + step), by: step, unit) {
                target = RepTarget(target.low, to: $0, isSeconds: target.isSeconds)
            }
        }
        Toggle(
            "A range",
            isOn: Binding {
                isRange
            } set: { on in
                let width = target.isSeconds ? 30 : max(3, target.low / 2)
                target = RepTarget(target.low, to: on ? target.low + width : nil, isSeconds: target.isSeconds)
            })
    }
}
