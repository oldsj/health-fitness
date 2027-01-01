import AppLogic
import Core
import Design
import Store
import SwiftUI

private struct LiftSheet<Content: View>: View {
    let title: String
    let phone: PhoneLift
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    content
                    if phone.isNotSaved { Text("That wasn’t saved. Try again.").font(.headline) }
                }
                .padding(22).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(.paper)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents(size.isAccessibilitySize ? [.large] : [.height(490), .large])
    }
}

private struct LiftStepper: View {
    let value: String
    let less: String
    let more: String
    let minus: (() -> Void)?
    let plus: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        layout {
            if !size.isAccessibilitySize { step("minus", less, minus) }
            Text(value).font(.largeTitle.bold().monospacedDigit())
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            if !size.isAccessibilitySize { step("plus", more, plus) }
            if size.isAccessibilitySize {
                HStack(spacing: 30) {
                    step("minus", less, minus)
                    step("plus", more, plus)
                }
            }
        }
    }

    private func step(_ symbol: String, _ label: String, _ action: (() -> Void)?) -> some View {
        Button {
            action?()
        } label: {
            Image(systemName: symbol).font(.headline)
        }
        .buttonStyle(.quiet).frame(width: 62)
        .accessibilityLabel(label)
        .disabled(action == nil).opacity(action == nil ? 0.4 : 1)
    }
}

struct LiftWeightPage: View {
    let phone: PhoneLift
    let lift: LiftSession
    let next: LiftFlow.Reps
    @State private var values: [Int] = []
    @State private var index = 0
    @Environment(\.dismiss) private var dismiss

    private var exercise: LiftExercise { next.exercise.plan.exercise }
    private var gym: Gym { lift.start.gym }
    private var scope: String {
        switch next.set.role {
        case .warmup: "This warm-up only"
        case .ramp: "This set only"
        case .top: "The lighter sets follow this weight."
        case .backoff: "This and later lighter sets"
        case .work: "This and later sets of \(next.exercise.plan.name.lowercasedFirst)"
        }
    }

    var body: some View {
        LiftSheet(title: "Weight", phone: phone) {
            if values.indices.contains(index) {
                let weight = Weight(milli: values[index], unit: gym.unit)
                LiftStepper(
                    value: weight.text(exercise.equipment), less: "Lighter", more: "Heavier",
                    minus: index == 0 ? nil : { index -= 1 },
                    plus: index + 1 == values.count ? nil : { index += 1 })
                LazyVGrid(
                    columns: Array(repeating: GridItem(spacing: 6), count: size.isAccessibilitySize ? 2 : 4)
                ) {
                    ForEach([-10, -5, 5, 10], id: \.self) { step in
                        let target = values.firstIndex(of: weight.milli + step * 1000)
                        Button(step > 0 ? "+\(step)" : "−\(-step)") {
                            if let target { index = target }
                        }
                        .buttonStyle(.quiet).disabled(target == nil).opacity(target == nil ? 0.35 : 1)
                    }
                }
                LiftPlates(weight: weight, exercise: exercise, gym: gym)
                VStack(spacing: 4) {
                    if exercise.equipment == .barbell {
                        Text("\(number(gym.bar(for: exercise.id))) \(gym.unit.rawValue) bar")
                    } else if exercise.equipment == .dumbbells {
                        Text("In each hand")
                    }
                    Text(scope)
                }.font(.subheadline).foregroundStyle(.quietText).multilineTextAlignment(.center)
                Button("Done") {
                    if weight == next.set.weight
                        || phone.tap({ try $0.setWeight(weight, of: next.set, now: .now) })
                    {
                        dismiss()
                    }
                }.buttonStyle(.main)
            } else {
                Text("No weights fit this exercise. Check Your gym.")
            }
        }
        .onAppear {
            values = lift.book.loads(for: exercise.id)?.values ?? []
            let initial = next.set.weight.map { Int(($0.value(in: gym.unit) * 1000).rounded()) } ?? 0
            index = values.indices.min { abs(values[$0] - initial) < abs(values[$1] - initial) } ?? 0
        }
    }

    @Environment(\.dynamicTypeSize) private var size
}

struct LiftRepsPage: View {
    let phone: PhoneLift
    let done: LiftFlow.Reps
    @State private var changed: Int?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let count = changed ?? done.count
        let step = phone.flow.repStep(of: done.set)
        LiftSheet(title: "Last set", phone: phone) {
            Text("\(done.exercise.plan.name) · \(done.position)").font(.headline)
            if let weight = done.set.weight {
                Text(weight.text(done.exercise.plan.exercise.equipment)).foregroundStyle(.quietText)
            }
            LiftStepper(
                value: done.exercise.amount(count),
                less: done.exercise.holds ? "Five seconds less" : "One fewer rep",
                more: done.exercise.holds ? "Five seconds more" : "One more rep",
                minus: count == 0 ? nil : { changed = max(0, count - step) },
                plus: { changed = count + step })
            Button("Done") {
                if count == done.count || phone.tap({ try $0.setReps(count, of: done.set, now: .now) }) {
                    dismiss()
                }
            }.buttonStyle(.main)
        }
    }
}

struct LiftRestPage: View {
    let phone: PhoneLift
    let exercise: LiftSession.Exercise
    @State private var changed: Int?
    @State private var picked: RestReminder?
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let seconds = changed ?? phone.flow.restSeconds(of: exercise)
        let reminder = picked ?? phone.flow.reminder ?? .off
        LiftSheet(title: exercise.plan.name, phone: phone) {
            VStack(spacing: 4) {
                Text("Usual rest between sets").font(.headline)
                if case .rest(let rest) = phone.flow.screen,
                    rest.seconds != phone.flow.restSeconds(of: exercise)
                {
                    Text("Current target \(clock(rest.seconds))").foregroundStyle(.quietText)
                }
            }
            LiftStepper(
                value: clock(seconds), less: "Rest 15 seconds less", more: "Rest 15 seconds longer",
                minus: change(seconds - LiftSession.restStep), plus: change(seconds + LiftSession.restStep))
            VStack(alignment: .leading, spacing: 2) {
                Text("Reminder").font(.headline)
                ForEach(RestReminder.allCases, id: \.self) { choice in
                    Button {
                        picked = choice
                    } label: {
                        HStack {
                            Text(choice.label)
                            Spacer()
                            if choice == reminder { Image(systemName: "checkmark") }
                        }
                        .frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(choice == reminder ? .isSelected : [])
                }
            }
            Button("Done") {
                saving = true
                Task {
                    defer { saving = false }
                    if let changed, changed != phone.flow.restSeconds(of: exercise),
                        !phone.tap({ try $0.setRest(changed, of: exercise, now: .now) })
                    {
                        return
                    }
                    if let picked, picked != phone.flow.reminder {
                        await phone.choose(picked)
                        if phone.isNotSaved { return }
                    }
                    dismiss()
                }
            }.buttonStyle(.main).disabled(saving)
        }
    }

    private func change(_ seconds: Int) -> (() -> Void)? {
        guard LiftSession.restBounds.contains(seconds) else { return nil }
        return { changed = seconds }
    }
}

struct LiftHeart: View {
    let phone: PhoneLift
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            if let beats = phone.heart?.beats {
                Label("\(beats) bpm", systemImage: "heart.fill")
                    .accessibilityLabel("Watch, \(beats) beats per minute")
            } else {
                Label("No heart rate", systemImage: "heart.slash")
            }
        }
        .buttonStyle(TextButton()).font(.subheadline.weight(.medium)).foregroundStyle(.quietText)
        .accessibilityHint("About heart rate on your watch")
    }
}

struct LiftHeartPage: View {
    let phone: PhoneLift
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        LiftSheet(title: "Heart rate", phone: phone) {
            if let beats = phone.heart?.beats {
                Text("\(beats) bpm").font(.largeTitle.bold())
                Text("Your watch is measuring your heart rate.")
            } else {
                Text("No heart rate").sectionHeading()
                Text(reason)
                Text("You can still log your sets.").foregroundStyle(.quietText)
            }
            Button("Done") { dismiss() }.buttonStyle(.main)
        }
    }

    private var reason: String {
        switch phone.heart?.state {
        case .measuring, .waiting: "Waiting for a reading from your watch."
        case .notAsked: "Tap Allow heart rate on your watch to let the app ask for access to Health."
        case .refused:
            "Your watch needs permission to save workouts. On the watch, open Settings, then Health, then Apps."
        case .notStarted: "Your watch couldn’t start measuring. Open the lift there to try again."
        case .takenOver: "Another app started a workout. Your watch measures for one workout at a time."
        case .ended: "Your watch stopped measuring."
        case .noBeat:
            "Your watch hasn’t found a beat lately. Check the fit and heart rate access in Health settings."
        case .untilNextSet: "Your watch will try to measure when you log a set there."
        case nil:
            switch model.watch {
            case .none: "Heart rate comes from an Apple Watch."
            case .noApp: "Install this app on your watch to see your heart rate."
            case .ready, .unknown:
                "No reading has come from your watch. Open the lift there and keep the watch nearby."
            }
        }
    }
}
