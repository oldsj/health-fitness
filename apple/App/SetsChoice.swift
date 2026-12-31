import AppLogic
import Core
import Design
import Store
import SwiftUI

extension SetStyle {
    var name: String {
        switch self {
        case .straight: "All the same"
        case .top: "Top set, then lighter sets"
        case .ramp: "Each heavier"
        }
    }
}

/// How the sets of one exercise go, where today's lift is on the screen. It is saved in the workout, as the editor does,
/// so it also holds next time.
struct SetsChoice: View {
    let workoutID: String
    let slotID: String
    /// `nil` while the lift is going on. That one keeps the sets it began with.
    var next: NextLift?
    @State private var draft: WorkoutDraft?
    @State private var editing: Editing?
    @State private var question: WeightQuestion?
    @State private var keeping: Set<RecordID> = []
    @Environment(AppModel.self) private var model

    private struct Editing: Identifiable {
        let draft: WorkoutDraft
        var id: String { draft.id }
    }

    private var workout: NamedWorkout? { model.lifting.workouts.first { $0.workout.id == workoutID } }

    var body: some View {
        if let workout, let slot = workout.workout.slots.first(where: { $0.id == slotID }),
            let exercise = RecordID(slot.exerciseID).flatMap({ model.lifting.exercises[$0] }),
            exercise.rules.hasWeight
        {
            let style = slot.scheme.style
            VStack(alignment: .leading, spacing: 2) {
                Menu {
                    ForEach([SetStyle.straight, .top], id: \.self) { other in
                        Button {
                            change(workout, to: other, exercise)
                        } label: {
                            Text(other.name)
                            Text(words(slot, other, exercise))
                            if other == style { Image(systemName: "checkmark") }
                        }
                    }
                    Divider()
                    Button("Change reps and more") { editing = Editing(draft: newDraft(workout)) }
                } label: {
                    HStack(spacing: 6) {
                        Text("Sets: \(style.name)").multilineTextAlignment(.leading)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .foregroundStyle(.mainText)
                if style == .straight, planned?.last?.startedHeavy == true {
                    Text(
                        "Last time you did one heavy set, then lighter ones. You can make that the plan here."
                    )
                    .font(.subheadline).foregroundStyle(.quietText)
                }
            }
            .asksWhichWeight($question, in: draft) { id in
                keeping.insert(id)
                save()
            }
            .sheet(item: $editing) { WorkoutEditor(draft: $0.draft) }
        }
    }

    private var planned: PlannedExercise? { next?.plan.exercises.first { $0.slotID == slotID } }

    /// What it would be today. When today holds the weight back, or the lift has begun, only the sets and reps.
    private func words(_ slot: LiftSlot, _ style: SetStyle, _ exercise: SavedExercise) -> String {
        var slot = slot
        slot.change(to: style, exercise)
        guard let next, planned?.isHeld == false,
            let other = next.planned(slot, on: model.known.today),
            let rules = next.book.exercises[other.exerciseID]
        else { return slot.words }
        return other.setsInWords(rules, slot: slot) { $0.text(rules.equipment) }
    }

    private func newDraft(_ workout: NamedWorkout) -> WorkoutDraft {
        WorkoutDraft(workout, in: model.lifting, unit: .init(model.week?.weightUnit ?? .kg))
    }

    private func change(_ workout: NamedWorkout, to style: SetStyle, _ exercise: SavedExercise) {
        var changed = newDraft(workout)
        guard let index = changed.slots.firstIndex(where: { $0.id == slotID }) else { return }
        changed.slots[index].change(to: style, exercise)
        (draft, keeping) = (changed, [])
        save()
    }

    private func save() {
        guard let draft else { return }
        do {
            question = nil
            _ = try model.save(draft, keeping: keeping)
        } catch {
            question = error
        }
    }
}

/// The same while a lift is going on. It changes nothing before the next one.
struct SetsFromNextTime: View {
    let lift: LiftSession

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                Text("This holds from next time. The lift you're doing stays as it is.")
                    .font(.subheadline).foregroundStyle(.quietText)
                ForEach(lift.exercises) { exercise in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(exercise.plan.name).font(.headline)
                        SetsChoice(workoutID: lift.start.workoutID.text, slotID: exercise.plan.slot.id)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10)
        } label: {
            Text("Sets from next time").font(.headline).frame(minHeight: 48)
        }
    }
}

extension View {
    /// Two weights become one. Asks which one stays, one exercise at a time.
    func asksWhichWeight(
        _ question: Binding<WeightQuestion?>, in draft: WorkoutDraft?, keep: @escaping (RecordID) -> Void
    ) -> some View {
        confirmationDialog(
            "Which weight stays?",
            isPresented: Binding {
                question.wrappedValue != nil
            } set: {
                if !$0 { question.wrappedValue = nil }
            },
            titleVisibility: .visible, presenting: question.wrappedValue?.choices.first
        ) { choice in
            let equipment = draft?.exercise(choice.exercise.text)?.rules.equipment ?? .barbell
            ForEach(choice.tracks.sorted { $0.key < $1.key }, id: \.key) { id, track in
                Button(track.weight?.text(equipment) ?? "Find a new one") { keep(id) }
            }
        } message: { choice in
            Text(
                """
                \(draft?.exercise(choice.exercise.text)?.name ?? "This exercise") now has the same sets in two \
                workouts, so it goes on with one weight.
                """)
        }
    }
}
