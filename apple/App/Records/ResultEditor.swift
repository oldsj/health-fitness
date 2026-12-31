import AppLogic
import Core
import Design
import Store
import SwiftUI

/// What the sheet opens with: a new result, or a typed one to correct.
struct ResultEntry: Identifiable {
    let id = UUID()
    /// The one that it corrects.
    let old: RecordID?
    let draft: ResultDraft

    @MainActor init(new model: AppModel) {
        old = nil
        let lift = model.runs ? nil : model.firstExercise.map(ResultDraft.Item.lift)
        draft = ResultDraft(lift ?? .run(.k5), on: model.known.today, unit: model.weightUnit)
    }

    @MainActor init?(_ row: RecordRow, _ model: AppModel) {
        guard let saved = model.records?.result(row.id), let id = RecordID(row.id),
            let draft = ResultDraft(saved, unit: model.weightUnit)
        else { return nil }
        (old, self.draft) = (id, draft)
    }
}

extension AppModel {
    fileprivate var weightUnit: WeightUnit {
        lifting.gym?.body.gear.unit ?? (week?.weightUnit).map { WeightUnit($0) } ?? .kg
    }

    fileprivate var firstExercise: RecordID? {
        lifting.workouts.first?.workout.slots.first.flatMap { RecordID($0.exerciseID) }
    }
}

struct ResultEditor: View {
    let old: RecordID?
    /// Called with the card that it is on.
    let onSave: (RecordKey) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ResultDraft
    @State private var time: String
    @State private var more = false

    init(entry: ResultEntry, onSave: @escaping (RecordKey) -> Void) {
        (old, self.onSave) = (entry.old, onSave)
        _draft = State(initialValue: entry.draft)
        if case .run(let distance) = entry.draft.item, let milli = entry.draft.milli {
            _time = State(initialValue: runTime(milli, for: distance))
        } else {
            _time = State(initialValue: "")
        }
    }

    private var distance: RunDistance? { if case .run(let distance) = draft.item { distance } else { nil } }
    private var exercise: SavedExercise? {
        guard case .lift(let id) = draft.item else { return nil }
        return model.lifting.exercises[id] ?? KnownExercise.all.first { $0.id == id }?.saved
    }
    private var saved: SavedResult? { draft.saved(isAdded: exercise?.rules.equipment == .added) }

    /// The user's own exercises, or the ones that the app knows as long as there are none.
    private var exercises: [(id: RecordID, name: String)] {
        var all = model.lifting.exercises.mapValues(\.name)
        if all.isEmpty { all = Dictionary(uniqueKeysWithValues: KnownExercise.all.map { ($0.id, $0.name) }) }
        if case .lift(let id) = draft.item { all[id] = exercise?.name ?? "Exercise" }
        return all.map { ($0.key, $0.value) }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    var body: some View {
        NavigationStack {
            Page(
                title: old == nil ? "Add a result" : "Edit result",
                note: more ? nil : "The app finds your bests automatically. Adding one here is optional.",
                button: "Done", isReady: saved != nil
            ) {
                guard let saved else { return }
                let isSaved = model.changeRecords {
                    if let old { try $0.save(saved, id: old) } else { try $0.save(saved) }
                }
                guard isSaved else { return }
                onSave(draft.key)
                dismiss()
            } content: {
                Section {
                    Picker("What", selection: Binding(get: { draft.item }, set: { draft.choose($0) })) {
                        Section("Runs") {
                            ForEach(RunDistance.allCases, id: \.self) {
                                Text($0.name).tag(ResultDraft.Item.run($0))
                            }
                        }
                        Section("Lifts") {
                            ForEach(exercises, id: \.id) { Text($0.name).tag(ResultDraft.Item.lift($0.id)) }
                        }
                        Section("Jumps") {
                            ForEach(JumpKind.allCases, id: \.self) {
                                Text($0.name).tag(ResultDraft.Item.jump($0))
                            }
                        }
                    }
                    .onChange(of: draft.item) { time = "" }
                    // Such an exercise starts with body weight.
                    .onChange(of: draft.item, initial: true) {
                        if exercise?.rules.equipment == .added, draft.milli == nil { draft.milli = 0 }
                    }
                    number
                    DisclosureGroup("More", isExpanded: $more) { details }
                } footer: {
                    if let distance, !time.isEmpty, saved == nil {
                        Text(
                            distance.meters < 1000
                                ? "Check the time. Use seconds, like 31.2, or minutes and seconds, like 1:05.3."
                                : "Check the time. Use minutes and seconds, like 24:05.")
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    @ViewBuilder private var number: some View {
        if let distance {
            LabeledContent("Time") {
                TextField("Time", text: $time, prompt: Text("Min:sec"))
                    .multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
                    .monospacedDigit()
                    .onChange(of: time) { draft.milli = distance.milliseconds(time) }
            }
        } else if let exercise {
            // The same rows as for a set, so that an exercise with the body can be typed with help too.
            WeightRows(
                equipment: exercise.rules.equipment, unit: draft.weightUnit,
                weight: Binding(
                    get: { draft.milli.map { Weight(milli: $0, unit: draft.weightUnit) } },
                    set: { draft.milli = $0?.milli }),
                prompt: "Enter a number", needsNumber: true
            )
            .id(draft.item)
            Stepper(counted(draft.reps, "rep"), value: $draft.reps, in: 1...999)
        } else {
            let isBroad = draft.item == .jump(.broad)
            let label = "\(isBroad ? "Distance" : "Height"), \(draft.jumpUnit.rawValue)"
            LabeledContent(label) {
                NumberField(label: label, prompt: "Enter a number", milli: $draft.milli)
            }
        }
    }

    @ViewBuilder private var details: some View {
        DatePicker(
            "Day", selection: Binding(get: { draft.day.date }, set: { draft.day = LocalDate($0) }),
            in: ...model.known.today.date, displayedComponents: .date)
        if distance != nil {
            Toggle("Race", isOn: $draft.isRace)
                .onChange(of: draft.isRace) {
                    if !draft.isRace && draft.method == .race { draft.method = .handTimed }
                }
        }
        if exercise == nil {
            Picker("Measured", selection: $draft.method) {
                let usual = ResultDraft.methods(draft.item)
                // One from a file can have another.
                ForEach(usual.contains(draft.method) ? usual : usual + [draft.method], id: \.self) { method in
                    Text(method == .race ? "Race clock" : method.label).tag(method)
                }
            }
            .onChange(of: draft.method) { if draft.method == .race { draft.isRace = true } }
        }
        TextField("Note", text: $draft.note, axis: .vertical)
    }
}
