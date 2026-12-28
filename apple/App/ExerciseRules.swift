import AppLogic
import Core
import Design
import Store
import SwiftUI

/// What holds for an exercise in every workout: how it goes up, rests, what it's done with, and what a sore
/// spot does to it.
struct RuleRows: View {
    @Binding var draft: WorkoutDraft
    let slot: LiftSlot
    let exercise: SavedExercise

    private var id: String { slot.exerciseID }
    private var rules: LiftExercise { exercise.rules }
    private var unit: WeightUnit { draft.gym.unit }

    private func change(_ change: (inout LiftExercise) -> Void) {
        guard var exercise = draft.exercise(id) else { return }
        exercise.change(change)
        draft.setExercise(exercise, id)
    }

    var body: some View {
        Section {
            if !rules.hasWeight {
                LabeledContent("Goes up by", value: "Reps only, no weight")
            } else if rules.equipment == .barbell || rules.equipment == .added {
                LabeledContent("Goes up by") {
                    HStack(spacing: 12) {
                        NumberField(
                            label: "Goes up by", prompt: number(draft.usualStep(rules.equipment)),
                            milli: Binding {
                                rules.step?.milli
                            } set: { step in
                                let unit = rules.step?.unit ?? unit
                                change {
                                    $0.step = step.flatMap { $0 > 0 ? Weight(milli: $0, unit: unit) : nil }
                                }
                            })
                        Text((rules.step?.unit ?? unit).rawValue).foregroundStyle(.quietText)
                    }
                }
            } else {
                LabeledContent("Goes up by", value: "The next one there is")
            }
            stepper("After good lifts", rules.successesPerStep ?? 1, 1...5) { count in
                change { $0.successesPerStep = count == 1 ? nil : count }
            }
            rest("Rest", rules.rest ?? draft.usualRest(slot)) { seconds in change { $0.rest = seconds } }
            rest("Rest after missed reps", rules.restAfterMiss ?? 300) { seconds in
                change { $0.restAfterMiss = seconds }
            }
            if draft.slots.count(where: { $0.exerciseID == id }) > 1 || draft.isShared(id) {
                Picker("Its weight", selection: scope) {
                    Text("One, if the reps are the same").tag(TrackScope.auto)
                    Text("One for all").tag(TrackScope.shared)
                    Text("Its own in each").tag(TrackScope.perWorkout)
                }
            }
        } header: {
            Text("In every workout")
        } footer: {
            Text(
                "With a range of reps, the reps go up first. When every set reaches the top, the weight goes up."
            )
        }
        Section {
            switch rules.equipment {
            case .barbell:
                LabeledContent("Its bar") {
                    HStack(spacing: 12) {
                        NumberField(
                            label: "Its bar", prompt: number(draft.gym.bar),
                            milli: Binding {
                                draft.gym.otherBars[id]
                            } set: {
                                draft.gym.otherBars[id] = $0
                            })
                        Text(unit.rawValue).foregroundStyle(.quietText)
                    }
                }
            case .dumbbells: EmptyView()
            case .machine: weights("Weights on the machine", $draft.gym.pins)
            case .added: weights("Help from a machine or band", $draft.gym.assistance)
            }
            if rules.equipment != .added {
                Toggle(
                    "Warm-up sets",
                    isOn: Binding {
                        rules.warmsUp
                    } set: { on in
                        change { $0.warmsUp = on }
                    })
            }
            Toggle(
                "One side at a time",
                isOn: Binding {
                    rules.oneSided
                } set: { on in
                    change { $0.oneSided = on }
                })
        }
        Section {
            NavigationLink {
                AreaEditor(
                    areas: Binding {
                        rules.areas
                    } set: { areas in
                        change { $0.areas = areas }
                    })
            } label: {
                LabeledContent("What it loads", value: rules.loadedAreas)
            }
            NavigationLink {
                SwapEditor(
                    draft: draft, id: id,
                    swaps: Binding {
                        rules.substitutes
                    } set: { new in
                        change { $0.substitutes = new }
                    })
            } label: {
                LabeledContent(
                    "Instead of it",
                    value: rules.substitutes.compactMap { draft.exercise($0.exerciseID)?.name }.first
                        ?? "Nothing")
            }
        } header: {
            Text("With a sore spot")
        } footer: {
            Text("If a sore spot rules this exercise out, the app puts in the first one that is fine for it.")
        }
    }

    private var scope: Binding<TrackScope> {
        Binding {
            exercise.trackScope
        } set: { scope in
            var exercise = exercise
            exercise.trackScope = scope
            draft.setExercise(exercise, id)
        }
    }

    private func rest(_ name: String, _ seconds: Int, set: @escaping (Int) -> Void) -> some View {
        Stepper(
            value: Binding {
                seconds
            } set: {
                set($0)
            }, in: 0...900, step: 30
        ) {
            LabeledContent(name, value: clock(seconds)).monospacedDigit()
        }
    }

    private func weights(_ title: String, _ all: Binding<[String: [Int]]>) -> some View {
        NavigationLink {
            WeightList(
                title: title, unit: unit,
                weights: Binding {
                    all.wrappedValue[id] ?? []
                } set: {
                    all.wrappedValue[id] = $0
                })
        } label: {
            LabeledContent(title, value: (all.wrappedValue[id] ?? []).range(unit))
        }
    }
}

extension LiftExercise {
    var loadedAreas: String {
        let high = areas.filter { $0.value == .high }.keys.sorted()
        return high.isEmpty ? "Nothing much" : high.map(\.name).formatted(.list(type: .and)).capitalizedFirst
    }
}

/// How much an exercise loads each part of the body.
private struct AreaEditor: View {
    @Binding var areas: [BodyArea: AreaLoad]

    var body: some View {
        Form {
            Section {
                ForEach(BodyArea.allCases, id: \.self) { area in
                    Picker(area.name.capitalizedFirst, selection: $areas[area]) {
                        Text("No").tag(AreaLoad?.none)
                        Text("A little").tag(AreaLoad?.some(.low))
                        Text("A lot").tag(AreaLoad?.some(.high))
                    }
                }
            } footer: {
                Text("While one of these is sore, the app lightens, swaps or leaves out the exercise.")
            }
        }
        .navigationTitle("What it loads")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What to do instead, in order.
private struct SwapEditor: View {
    let draft: WorkoutDraft
    let id: String
    @Binding var swaps: [LiftExercise.Substitute]

    private var high: Set<BodyArea> { draft.exercise(id).map { $0.rules.highAreas } ?? [] }

    /// Only what spares at least one of the parts that this one loads a lot.
    private var others: [(id: RecordID, name: String, spares: Set<BodyArea>)] {
        let taken = Set(swaps.map(\.exerciseID) + [id])
        return draft.allExercises.filter { !taken.contains($0.id.text) }.compactMap { exercise in
            let spares = high.subtracting(exercise.saved.rules.areas.keys)
            return spares.isEmpty && !high.isEmpty ? nil : (exercise.id, exercise.saved.name, spares)
        }
    }

    var body: some View {
        List {
            if !swaps.isEmpty {
                Section("In this order") {
                    ForEach(swaps, id: \.exerciseID) { swap in
                        Text(draft.exercise(swap.exerciseID)?.name ?? "Exercise")
                    }
                    .onMove { swaps.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { swaps.remove(atOffsets: $0) }
                }
            }
            Section("Add") {
                ForEach(others, id: \.id) { other in
                    Button {
                        swaps.append(.init(other.id))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(other.name).font(.headline)
                            if !other.spares.isEmpty {
                                Text(
                                    "Spares \(other.spares.sorted().map(\.name).formatted(.list(type: .and)))"
                                )
                                .font(.subheadline).foregroundStyle(.quietText)
                            }
                        }
                        .foregroundStyle(.mainText)
                    }
                }
            }
        }
        .navigationTitle("Instead of it")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if swaps.count > 1 { EditButton() } }
    }
}

extension LiftExercise {
    fileprivate var highAreas: Set<BodyArea> { Set(areas.filter { $0.value == .high }.keys) }
}

/// Adds as many exercises as the user taps.
struct ExercisePicker: View {
    @Binding var draft: WorkoutDraft
    @State private var search = ""
    /// Added on this visit, with their place in the workout, so that a second tap takes them out again.
    @State private var added: [RecordID: String] = [:]
    @State private var isMaking = false

    var body: some View {
        let found = draft.allExercises.filter { $0.matches(search) }
        List {
            Section {
                Button {
                    isMaking = true
                } label: {
                    Label(search.isEmpty ? "Make your own" : "Make “\(search)”", systemImage: "plus")
                }
            }
            ForEach([MuscleKind.legs, .push, .pull, .other], id: \.self) { kind in
                let group = found.filter { $0.saved.kind == kind }
                if !group.isEmpty { Section(kind.name) { ForEach(group, id: \.id) { row($0) } } }
            }
        }
        .searchable(
            text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find an exercise"
        )
        .navigationTitle("Add exercises")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $isMaking) {
            NewExercise(name: search) {
                draft.add($0)
                search = ""
            }
        }
    }

    private func row(_ exercise: ListedExercise) -> some View {
        let isIn = draft.slots.contains { $0.exerciseID == exercise.id.text }
        return Button {
            if let slot = added.removeValue(forKey: exercise.id) {
                draft.removeSlot(slot)
            } else if !isIn {
                added[exercise.id] = draft.add(exercise.id)
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.saved.name).font(.headline)
                    Text(exercise.saved.rules.equipment.name).font(.subheadline).foregroundStyle(.quietText)
                }
                Spacer(minLength: 0)
                if isIn { Image(systemName: "checkmark").bold().accessibilityHidden(true) }
            }
            .foregroundStyle(.mainText)
        }
        .accessibilityAddTraits(isIn ? .isSelected : [])
    }
}

extension SavedExercise {
    fileprivate var kind: MuscleKind {
        rules.mainMuscles.sorted { $0.rawValue < $1.rawValue }.first?.kind ?? .other
    }
}

/// An exercise that isn't in the list.
struct NewExercise: View {
    @State var name: String
    let add: (SavedExercise) -> Void
    @State private var equipment = LiftEquipment.barbell
    @State private var muscles: Set<Muscle> = []
    @State private var isOneSided = false
    @Environment(\.dismiss) private var dismiss

    private var title: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        Form {
            Section {
                LabeledContent("Name") { TextField("Name", text: $name).multilineTextAlignment(.trailing) }
                Picker("Done with", selection: $equipment) {
                    ForEach(LiftEquipment.choices, id: \.self) { Text($0.name).tag($0) }
                }
                Toggle("One side at a time", isOn: $isOneSided)
            }
            Section {
                ForEach(Muscle.allCases, id: \.self) { muscle in
                    Toggle(
                        muscle.name,
                        isOn: Binding {
                            muscles.contains(muscle)
                        } set: { on in
                            if on { muscles.insert(muscle) } else { muscles.remove(muscle) }
                        })
                }
            } header: {
                Text("What it works most")
            } footer: {
                Text(
                    "From this the app guesses what it loads, for days when something is sore. You can change that later."
                )
            }
        }
        .navigationTitle("Your own exercise")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    add(
                        SavedExercise(
                            name: title, equipment: equipment, mainMuscles: muscles, oneSided: isOneSided))
                    dismiss()
                }
                .disabled(title.isEmpty || muscles.isEmpty)
            }
        }
    }
}
