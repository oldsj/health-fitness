import AppLogic
import Core
import Design
import Store
import SwiftUI

// MARK: Before the first lift

/// Why the watch is about to ask for Health, and once whether it should say when a rest is over.
struct LiftAccess: View {
    let lifting: LiftModel
    let onDone: () -> Void
    @State private var isAsking = false

    var body: some View {
        Group {
            if lifting.questions.first == .reminder {
                Message(title: "When your rest is over", text: "Should your watch tell you?") {
                    ForEach([RestReminder.tap, .sound, .off], id: \.self) { choice in
                        Button(choice.answer) { answer { await lifting.choose(choice) } }
                    }
                    .buttonStyle(QuietButton(minHeight: 44))
                    Text("Change it in a lift with a tap on the rest.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Message(
                    title: "Before your first lift",
                    text: "Allow Health, so the watch can save your heart rate and the workout."
                ) {
                    Button("OK") { answer { await lifting.ask() } }.buttonStyle(.main)
                }
            }
        }
        .disabled(isAsking)
    }

    private func answer(_ save: @escaping () async -> Void) {
        isAsking = true
        Task {
            await save()
            isAsking = false
            if lifting.questions.isEmpty { onDone() }
        }
    }
}

/// What Start begins, and the user's other workouts.
struct LiftPlanPage: View {
    let today: LiftToday
    let onChoose: (NamedWorkout) -> Void

    var body: some View {
        let next = today.lift
        List {
            Section {
                ForEach(next.plan.exercises, id: \.slotID) { planned in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(today.names[planned.exerciseID] ?? "").font(.headline)
                        if let exercise = next.book.exercises[planned.exerciseID] {
                            Text(planned.sets(exercise)).font(.footnote)
                            if let loading = exercise.loading(planned.sets.first?.weight, in: next.book.gym) {
                                Text(loading).font(.footnote).foregroundStyle(.secondary)
                            }
                            if let warmUp = planned.warmUpInWords(weight: exercise.words) {
                                Text(warmUp).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Section {
                ForEach(today.others, id: \.workout.id) { other in
                    Button("Do \(other.name) instead") { onChoose(other) }
                }
            }
        }
        .navigationTitle(today.name)
    }
}

// MARK: The menu

struct LiftMenu: View {
    let lifting: LiftModel
    @Binding var page: LiftPage?
    let onWrong: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 5) {
                if let set = lifting.current, let exercise = lifting.exercise(of: set) {
                    let name = exercise.plan.name.lowercased()
                    Button("\(exercise.doneWork > 0 ? "Stop" : "Skip") \(name)") {
                        page = nil
                        lifting.skipExercise(of: set)
                    }
                }
                Button("Something feels wrong", action: onWrong)
                if lifting.exerciseToAddTo != nil {
                    Button("One more set") { if lifting.addSet() { page = nil } }
                }
                if !lifting.others.isEmpty || !lifting.resumable.isEmpty {
                    Button(lifting.others.isEmpty ? "Take one up again" : "Do another first") {
                        page = .others
                    }
                }
                if let set = lifting.current, set.role == .warmup {
                    Button("Skip the warm-up") {
                        page = nil
                        lifting.skipWarmUps(of: set)
                    }
                }
                if lifting.current != nil {
                    Button("Change the weight") { page = .weight }
                    Button("Rest and reminder") { page = .rest }
                }
                Button("Finish the lift") { page = .finish }
            }
            .buttonStyle(QuietButton(minHeight: 44))
            .scenePadding(.horizontal)
        }
        .closeButton { page = nil }
    }
}

/// How long to rest after the sets of this exercise, and what happens then. Both hold from now on.
struct RestPage: View {
    let lifting: LiftModel
    let exercise: LiftSession.Exercise
    @Binding var page: LiftPage?
    /// Saved a moment after the last tap.
    @State private var seconds: Int?

    var body: some View {
        let now = seconds ?? lifting.restSeconds(of: exercise)
        ScrollView {
            VStack(spacing: 5) {
                Text("Rest for \(exercise.plan.name.lowercased())")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
                Text(clock(now))
                    .font(.system(.title, weight: .heavy).width(.expanded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .accessibilityLabel("Rest \(clock(now))")
                HStack(spacing: 5) {
                    step("minus", "Shorter", now - LiftSession.restStep)
                    step("plus", "Longer", now + LiftSession.restStep)
                }
                Text("When it is over").font(.footnote).foregroundStyle(.secondary).padding(.top, 4)
                ForEach(RestReminder.allCases, id: \.self) { choice in
                    let isChosen = (lifting.reminder ?? .off) == choice
                    Button {
                        Task { await lifting.choose(choice) }
                    } label: {
                        HStack(spacing: 4) {
                            if isChosen { Image(systemName: "checkmark").font(.footnote.bold()) }
                            Text(choice.name)
                        }
                    }
                    .buttonStyle(QuietButton(minHeight: 40))
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            .scenePadding(.horizontal)
        }
        .closeButton { page = nil }
        .task(id: seconds) {
            guard seconds != nil, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            save()
        }
        // Also when the wrist goes down.
        .onDisappear(perform: save)
    }

    private func save() {
        if let seconds { lifting.setRest(seconds, of: exercise) }
    }

    private func step(_ symbol: String, _ name: String, _ new: Int) -> some View {
        Button {
            seconds = new
        } label: {
            Image(systemName: symbol).font(.title3.bold())
        }
        .buttonStyle(QuietButton(minHeight: 40, sides: 2))
        .disabled(!LiftSession.restBounds.contains(new))
        .accessibilityLabel(name)
    }
}

/// Why there is no heart rate, as far as the app can know, and what to do.
struct HeartPage: View {
    let lifting: LiftModel
    @Binding var page: LiftPage?

    var body: some View {
        if case .none(let reason)? = lifting.recorder?.heart {
            Message(title: reason == .notAsked ? "Heart rate" : "No heart rate", text: reason.words) {
                if reason == .notAsked {
                    Button("Allow Health") {
                        page = nil
                        Task { await lifting.askInLift() }
                    }
                    .buttonStyle(.main)
                }
                if lifting.recorder?.hasFailed == true, lifting.recorder?.mayStart(.asked) == true {
                    Button("Try again") {
                        page = nil
                        lifting.tryToRecord(.asked)
                    }
                    .buttonStyle(.main)
                }
                Button("Back") { page = nil }.buttonStyle(.quiet)
            }
        } else {
            // It came back.
            Color.clear.onAppear { page = nil }
        }
    }
}

/// What to do before the exercise whose turn it is, and what was skipped or stopped.
struct OtherExercises: View {
    let lifting: LiftModel
    @Binding var page: LiftPage?

    var body: some View {
        List {
            ForEach(lifting.others) { exercise in
                row(exercise, exercise.openWork.first.map { exercise.load(of: $0) }) {
                    lifting.doFirst(exercise)
                }
            }
            ForEach(lifting.resumable) { exercise in
                row(exercise, words(exercise)) { lifting.resume(exercise) }
            }
        }
        .closeButton { page = .menu }
    }

    private func words(_ exercise: LiftSession.Exercise) -> String {
        if exercise.reason == .pain { return "It hurt. Only if it's fine now" }
        return exercise.doneWork > 0 ? "You stopped it. Go on" : "You skipped it. Do it after all"
    }

    private func row(
        _ exercise: LiftSession.Exercise, _ words: String?, choose: @escaping () -> Void
    ) -> some View {
        Button {
            page = nil
            choose()
        } label: {
            VStack(alignment: .leading) {
                Text(exercise.plan.name)
                if let words { Text(words).font(.footnote).foregroundStyle(.secondary) }
            }
        }
    }
}

struct FinishPage: View {
    let lifting: LiftModel
    @Binding var page: LiftPage?

    var body: some View {
        if let lift = lifting.lift {
            Message(title: "Finish now?", text: text(lift)) {
                Button("Finish") { lifting.finish() }.buttonStyle(.main)
                Button("Go on") { page = nil }.buttonStyle(.quiet)
            }
        }
    }

    private func text(_ lift: LiftSession) -> String {
        guard lift.hasWork else {
            let hasWarmUps = lift.exercises.contains { $0.sets.contains { $0.state == .done } }
            return hasWarmUps ? "Only warm-ups, so nothing is kept." : "No sets yet, so nothing is kept."
        }
        guard lift.doneSets > 0 else {
            return "Only sets that you added. They count, and \(lift.start.workoutName) stays next."
        }
        let isFull = lift.asPastLift.countsAsDone(lift.book.config)
        return "\(lift.doneSets) of \(lift.plannedSets) sets done. "
            + (isFull
                ? "That counts as a full lift." : "Under half, so \(lift.start.workoutName) stays next.")
            + " Nothing counts as missed."
    }
}

// MARK: Weight

/// The Crown or − and + go through what the gym can load. Done changes this set and the open ones after it.
struct WeightPage: View {
    let lifting: LiftModel
    let set: LiftSession.Set
    @Binding var page: LiftPage?
    @State private var index = 0.0
    @State private var values: [Int] = []
    @FocusState private var isFocused: Bool

    private var unit: WeightUnit { lifting.lift?.start.gym.unit ?? .kg }
    private var weight: Weight? {
        let index = Int(index.rounded())
        return values.indices.contains(index) ? Weight(milli: values[index], unit: unit) : nil
    }

    var body: some View {
        if let exercise = lifting.exercise(of: set), let lift = lifting.lift {
            VStack(spacing: 4) {
                Text(exercise.name(of: set)).font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    step("minus", "Lighter", -1)
                    Text(weight.map { number($0, exercise) } ?? "–")
                        .font(.system(size: 34, weight: .heavy).width(.expanded).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    step("plus", "Heavier", 1)
                }
                if let weight {
                    if exercise.plan.exercise.equipment == .barbell,
                        let plates = lift.start.gym.platesPerSide(
                            for: weight, exerciseID: exercise.plan.exercise.id)
                    {
                        PlatesDrawing(
                            plates: plates, heaviest: lift.start.gym.plates.map(\.weight).max() ?? 1)
                    }
                    Text(
                        exercise.plan.exercise.loading(weight, in: lift.start.gym)
                            ?? exercise.plan.exercise.words(for: weight)
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                    if let backoff = backoff(exercise, lift, weight) {
                        Text("Lighter sets follow: \(backoff.number)").font(.footnote)
                    }
                }
                Spacer(minLength: 0)
                Button("Done") {
                    if let weight { lifting.setWeight(weight, of: set) }
                    page = nil
                }
                .buttonStyle(MainButton(fill: AnyShapeStyle(PieceKind.lift.color), ink: PieceKind.lift.ink))
                .handGestureShortcut(.primaryAction)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            .ignoresSafeArea(edges: .bottom)
            .focusable()
            .focused($isFocused)
            .digitalCrownRotation(
                $index, from: 0, through: Double(max(0, values.count - 1)), by: 1, sensitivity: .low,
                isContinuous: false, isHapticFeedbackEnabled: true
            )
            .closeButton { (lifting.picked, page) = (nil, nil) }
            .onAppear { load(exercise, lift) }
            // It outlives this page, which goes away with the wrist down.
            .onChange(of: index) { lifting.picked = weight == set.weight ? nil : weight }
            .accessibilityElement(children: .contain)
            .accessibilityValue(weight.map(exercise.plan.exercise.words) ?? "")
            .accessibilityAdjustableAction { move($0 == .increment ? 1 : -1) }
        }
    }

    private func load(_ exercise: LiftSession.Exercise, _ lift: LiftSession) {
        values = lift.book.loads(for: exercise.plan.exercise.id)?.values ?? []
        // One from another gym or unit goes to the nearest that can be loaded here.
        let now =
            (lifting.picked ?? set.weight).map {
                $0.unit == unit ? $0.milli : Int($0.value(in: unit) * 1_000)
            } ?? (exercise.plan.exercise.equipment == .added ? 0 : nil)
        let start = now.flatMap { now in values.indices.min { abs(values[$0] - now) < abs(values[$1] - now) }
        }
        index = Double(start ?? 0)
        isFocused = true
    }

    /// Help is less weight, so it says which of the two it is.
    private func number(_ weight: Weight, _ exercise: LiftSession.Exercise) -> String {
        guard exercise.plan.exercise.equipment == .added else { return weight.number }
        return weight.milli == 0 ? "0" : (weight.milli > 0 ? "+" : "−") + weight.number
    }

    private func backoff(
        _ exercise: LiftSession.Exercise, _ lift: LiftSession, _ weight: Weight
    ) -> Weight? {
        guard set.role == .top, let plan = exercise.plan.planned else { return nil }
        let lifted = LiftSetResult(
            .top, planned: weight, weight: weight, reps: set.plan.reps, otherSideReps: set.plan.reps)
        return lift.book.backoffWeight(after: lifted, in: plan)
    }

    private func move(_ steps: Double) {
        index = min(Double(max(0, values.count - 1)), max(0, index.rounded() + steps))
    }

    private func step(_ symbol: String, _ name: String, _ steps: Double) -> some View {
        Button {
            move(steps)
        } label: {
            Image(systemName: symbol).font(.title3.bold())
        }
        .buttonStyle(QuietButton(minHeight: 44, sides: 2))
        .frame(width: 44)
        .accessibilityLabel(name)
    }
}

/// One side of the bar.
private struct PlatesDrawing: View {
    let plates: [Int]
    let heaviest: Int

    var body: some View {
        HStack(spacing: 2) {
            Rectangle().frame(width: 26, height: 4)
            ForEach(Array(plates.enumerated()), id: \.offset) { _, plate in
                let size = pow(Double(plate) / Double(max(1, heaviest)), 0.4)
                RoundedRectangle(cornerRadius: 2).fill(PieceKind.lift.color)
                    .frame(width: 5 + 5 * size, height: 30 * size)
            }
            Rectangle().frame(width: 26, height: 4)
        }
        .foregroundStyle(.gray)
        .frame(height: 30)
        .accessibilityHidden(true)
    }
}

// MARK: The end

struct LiftSummaryScreen: View {
    let lifting: LiftModel
    @State private var isIn = false

    /// As after a hard run, so that both mean the same.
    private static let efforts = [("Easy", 3.0), ("Fairly hard", 6.0), ("Hard", 8.0), ("All I had", 10.0)]

    var body: some View {
        if let lift = lifting.lift {
            ScrollView {
                VStack(spacing: 6) {
                    FlatPlace(
                        day: DayPiece(Weekday(rawValue: lift.day.date.weekday)!, .lift, state: .today),
                        isIn: isIn
                    )
                    .frame(height: 60)
                    Text("\(lift.start.workoutName) done")
                        .font(.system(.title3, weight: .heavy).width(.expanded))
                        .accessibilityAddTraits(.isHeader)
                    Text(lift.setsDone).font(.footnote)
                    Button("Done") { lifting.close() }
                        .buttonStyle(
                            MainButton(fill: AnyShapeStyle(PieceKind.lift.color), ink: PieceKind.lift.ink)
                        )
                        .handGestureShortcut(.primaryAction)
                    // Below the button, which has to be there without a scroll.
                    if let once = lift.countedOnce {
                        Text(once).font(.footnote).foregroundStyle(.secondary)
                    }
                    effort(lift)
                    if !lifting.results.isEmpty { nextTime(lift) }
                }
                .multilineTextAlignment(.center)
                .scenePadding(.horizontal)
            }
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                withAnimation(.pieceDrop) { isIn = true }
            }
        }
    }

    @ViewBuilder private func effort(_ lift: LiftSession) -> some View {
        Text("How hard was it?").font(.headline).padding(.top, 6)
        LazyVGrid(columns: [GridItem(spacing: 5), GridItem()], spacing: 5) {
            ForEach(Self.efforts, id: \.1) { name, value in
                let isChosen = lift.effort == value
                Button {
                    lifting.rate(value)
                } label: {
                    HStack(spacing: 3) {
                        if isChosen { Image(systemName: "checkmark").font(.footnote.bold()) }
                        Text(name).font(.footnote)
                    }
                }
                .buttonStyle(QuietButton(minHeight: 40, sides: 3))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    private func nextTime(_ lift: LiftSession) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Next time").font(.headline).padding(.top, 6)
            ForEach(lift.exercises) { exercise in
                if let next = exercise.nextTime(lifting.results.first { $0.exercise == exercise.id }) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(exercise.plan.name)
                        Spacer(minLength: 4)
                        Text(next).foregroundStyle(.secondary)
                    }
                    .font(.footnote)
                    .multilineTextAlignment(.leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
