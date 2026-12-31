import AppLogic
import Core
import Design
import Store
import SwiftUI

/// The Lift tab: the user's workouts, their gym and what they have lifted.
struct LiftScreen: View {
    @State private var sheet: Sheet?
    @State private var showingLift = false
    @State private var deleting: NamedWorkout?
    @State private var isBringingIn = false
    @Environment(AppModel.self) private var model

    private enum Sheet: Identifiable {
        case workout(WorkoutDraft)
        case gym(Gym)
        var id: String {
            switch self {
            case .workout(let draft): draft.id
            case .gym: "gym"
            }
        }
    }

    private var lifting: Lifting { model.lifting }
    private var unit: WeightUnit { .init(model.week?.weightUnit ?? .kg) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TrainingColumns {
                        VStack(alignment: .leading, spacing: 12) {
                            ScreenTitle("Lift")
                            LiftLink { showingLift = true }
                            if let lift = model.phoneLift?.flow.lift ?? model.liftGoingOn {
                                Text(lift.start.workoutName + " · " + lift.setsDone).font(.headline)
                            } else if let next = model.todaysLift {
                                let plan = next.plan
                                Text(
                                    lifting.workoutName(plan.workoutID) + " · "
                                        + counted(plan.workSets, "set")
                                )
                                .font(.headline)
                                Text(next.why(lifting, on: model.known.today)).foregroundStyle(.quietText)
                                if let phone = model.phoneLift { StartLift(phone: phone) }
                            }
                        }
                    } second: {
                        if model.liftGoingOn == nil, let next = model.todaysLift {
                            PlannedSets(next: next)
                        }
                    }
                }
                .listRowBackground(Color.clear)
                if lifting.workouts.isEmpty { start } else { workouts }
                Section {
                    Button {
                        sheet = .gym(lifting.gym?.body.gear ?? .usual(unit))
                    } label: {
                        let gear = lifting.gym?.body.gear ?? .usual(unit)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Your gym").font(.headline)
                            Text(
                                lifting.gym == nil
                                    ? "Bars, plates and dumbbells"
                                    : "Bar \(number(gear.bar)) \(gear.unit.rawValue), \(counted(gear.plates.count, "size")) of plates, dumbbells \(gear.dumbbells.range(gear.unit))"
                            )
                            .font(.subheadline).foregroundStyle(.quietText)
                        }
                        .foregroundStyle(.mainText)
                    }
                } footer: {
                    Text("Every weight the app shows is one that you can load with these.")
                }
                if !lifting.past.isEmpty {
                    Section("Past lifts") {
                        ForEach(lifting.past.prefix(5)) { PastLiftRow(lift: $0) }
                        if lifting.past.count > 5 {
                            NavigationLink("All \(lifting.past.count)") {
                                List(lifting.past) { PastLiftRow(lift: $0) }
                                    .navigationTitle("Past lifts")
                                    .navigationBarTitleDisplayMode(.inline)
                            }
                        }
                    }
                }
            }
            .navigationDestination(isPresented: $showingLift) { LiftDay() }
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(.paper)
            .liftFileImporter(isPresented: $isBringingIn)
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .workout(let draft): WorkoutEditor(draft: draft)
            case .gym(let gym): GymEditor(gym: gym)
            }
        }
        .confirmationDialog(
            "Delete \(deleting?.name ?? "")?",
            isPresented: Binding {
                deleting != nil
            } set: {
                if !$0 { deleting = nil }
            },
            titleVisibility: .visible, presenting: deleting
        ) { workout in
            Button("Delete the workout", role: .destructive) {
                save(lifting.workouts.filter { $0.workout.id != workout.workout.id })
            }
        } message: { _ in
            Text("What you've lifted stays. So does the weight of each exercise, for when it comes back.")
        }
    }

    private func save(_ workouts: [NamedWorkout]) { model.save { try $0.saveRoutine(workouts) } }

    private var start: some View {
        Section {
            Button {
                model.save { try $0.startWithTwoWorkouts(lifting, unit: unit) }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start with a simple A and B").font(.headline)
                    Text("Three exercises each: legs, a push and a pull. Change anything you like.")
                        .font(.subheadline).foregroundStyle(.quietText)
                }
                .foregroundStyle(.mainText)
            }
            Button("Make your own") { sheet = .workout(WorkoutDraft(in: lifting, unit: unit)) }
            Button("Bring in StrongLifts history") { isBringingIn = true }
        } header: {
            Text("Your workouts")
        } footer: {
            Text("With more than one, the one you did longest ago comes next.")
        }
    }

    private var workouts: some View {
        Section {
            ForEach(lifting.workouts, id: \.workout.id) { workout in
                Button {
                    sheet = .workout(WorkoutDraft(workout, in: lifting, unit: unit))
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(workout.name).font(.headline)
                            Text(
                                workout.workout.slots.map { lifting.name($0.exerciseID) }.joined(
                                    separator: ", ")
                            )
                            .font(.subheadline).foregroundStyle(.quietText)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
                    }
                    .foregroundStyle(.mainText)
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { deleting = workout }
                    Button("Copy") { model.save { try $0.copyWorkout(workout.workout.id) } }
                }
            }
            .onMove { from, to in
                var workouts = lifting.workouts
                workouts.move(fromOffsets: from, toOffset: to)
                save(workouts)
            }
            Button {
                sheet = .workout(WorkoutDraft(in: lifting, unit: unit))
            } label: {
                Label("Add a workout", systemImage: "plus")
            }
        } header: {
            HStack {
                Text("Your workouts")
                Spacer()
                if lifting.workouts.count > 1 {
                    EditButton().font(.subheadline).textCase(nil).foregroundStyle(.mainText)
                        .buttonStyle(TextButton())
                }
            }
        } footer: {
            Text("The one you did longest ago comes next.")
        }
    }
}

/// Counts up from the last set, and stops at a long break.
struct RestClock: View {
    let start: Date

    var body: some View {
        let end = start + LiftSession.longRest
        TimelineView(.explicit([start, end])) { _ in
            if .now < end {
                Text(timerInterval: start...end, countsDown: false).monospacedDigit()
                    .multilineTextAlignment(.trailing)
            } else {
                Text("A long break")
            }
        }
    }
}
