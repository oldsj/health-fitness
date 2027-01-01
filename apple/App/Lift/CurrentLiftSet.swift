import AppLogic
import Core
import Design
import Store
import SwiftUI

struct CurrentLiftSet: View {
    let phone: PhoneLift
    let lift: LiftSession
    let next: LiftFlow.Reps
    @Binding var panel: LiftPanel?
    @ScaledMetric(relativeTo: .largeTitle) private var digits = 49.0

    private var exercise: LiftExercise { next.exercise.plan.exercise }
    private var ready: Bool { phone.flow.screen == .set(next.set) }
    private var amount: String { next.exercise.amount(next.count) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let start = phone.flow.restStart(at: .now) {
                rest(start)
            }
            Text(next.exercise.plan.name)
                .font(.system(.largeTitle, weight: .heavy).width(.expanded))
                .tracking(-0.8).accessibilityAddTraits(.isHeader)
            Text(ready ? next.position : "Next: \(next.position)")
                .font(.title3.bold()).foregroundStyle(.quietText)
            figures
            if let weight = next.set.weight {
                LiftPlates(weight: weight, exercise: exercise, gym: lift.start.gym)
                if exercise.equipment == .dumbbells { Text("In each hand").foregroundStyle(.quietText) }
            } else {
                Text("Start light, up to 7 out of 10.").foregroundStyle(.quietText)
            }
            if exercise.oneSided { Text("\(amount) each side").font(.headline) }
            if lift.needsSafetyBars(at: next.set) { Text(NextLift.safetyBars).font(.subheadline) }
            action.padding(.top, 8)
            LastLiftSet(phone: phone, panel: $panel)
            Divider()
            if ready {
                HStack(alignment: .firstTextBaseline) {
                    // Reserved for “Film this set” when the camera can attach a clip to a live set.
                    Spacer(minLength: 0)
                    // Warm-ups that were left out before don't come back after the sets.
                    let after = next.exercise.openSets.drop { $0.id != next.set.id }.dropFirst().first
                    if let after = after ?? next.exercise.openWork.first(where: { $0.id != next.set.id }) {
                        Text("Next · \(next.exercise.position(after, short: true))")
                    } else if let other = phone.flow.others.first {
                        Text("Next · \(other.plan.name)")
                    } else {
                        Text("Last set")
                    }
                }
                .font(.subheadline).foregroundStyle(.quietText).padding(.vertical, 6)
            }
        }
    }

    private func rest(_ start: Date) -> some View {
        let reminder = phone.flow.reminder ?? .off
        let target = phone.flow.restSeconds(at: .now)
        return Button {
            panel = .rest
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    LiftTimer(start: start, seconds: target)
                    Spacer(minLength: 0)
                    bell(reminder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    LiftTimer(start: start, seconds: target)
                    bell(reminder)
                }
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(.quietText)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Changes the rest and reminder")
    }

    private func bell(_ reminder: RestReminder) -> some View {
        Label(reminder.label, systemImage: reminder == .off ? "bell.slash" : "bell")
            .accessibilityLabel("Reminder \(reminder.label)")
    }

    private var figures: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                weight
                Text("×").font(.title).foregroundStyle(.quietText)
                reps
            }.fixedSize()
            VStack(alignment: .leading, spacing: 2) {
                weight
                reps
            }
        }
        .font(.system(size: digits, weight: .heavy).monospacedDigit())
        .buttonStyle(.plain)
        .padding(.vertical, 4)
    }

    private var weight: some View {
        Button {
            panel = .weight
        } label: {
            Group {
                if let weight = next.set.weight {
                    if exercise.equipment == .added && weight.milli == 0 {
                        Text("Body weight").font(.title.bold())
                    } else {
                        let plus = exercise.equipment == .added && weight.milli > 0 ? "+" : ""
                        let unit = weight.unit.rawValue + (weight.milli < 0 ? " help" : "")
                        let value = Text(plus + number(abs(weight.milli))).tracking(-1.4)
                        Text("\(value)\(Text(" " + unit).font(.headline))").minimumScaleFactor(0.6)
                    }
                } else {
                    Text("Choose weight").font(.title2.bold())
                }
            }
            .frame(minWidth: 44, minHeight: 44, alignment: .leading).contentShape(.rect)
        }
        .accessibilityLabel("Change weight, " + (next.set.weight?.text(exercise.equipment) ?? "none yet"))
    }

    private var reps: some View {
        let step = phone.flow.repStep(of: next.set)
        let unit = next.exercise.holds ? "sec" : next.count == 1 ? "rep" : "reps"
        return Button {
            phone.tap { $0.planReps(max(step, next.count - step), of: next.set, now: .now) }
        } label: {
            HStack(spacing: 6) {
                Text("\(next.count)\(Text(" " + unit).font(.headline))").minimumScaleFactor(0.6)
                Image(systemName: "minus").font(.subheadline.bold()).foregroundStyle(.quietText)
                    .frame(width: 26, height: 26).background(.quietFill, in: .circle)
            }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .disabled(next.count <= step)
        .accessibilityLabel(next.exercise.holds ? "Five seconds less" : "One fewer rep")
        .accessibilityValue("\(amount) planned")
    }

    @ViewBuilder private var action: some View {
        if ready, next.set.weight == nil {
            Button("Choose the weight") { panel = .weight }.buttonStyle(LogButton())
        } else {
            Button {
                phone.takeStep(next, log: ready)
            } label: {
                if ready {
                    Label("Log \(amount)", systemImage: "checkmark")
                } else {
                    Text("Start \(next.short)")
                }
            }
            .buttonStyle(LogButton())
            .accessibilityHint(
                "\(next.exercise.plan.name), \(next.position), \(next.exercise.load(of: next.set, reps: next.count))"
            )
        }
    }
}

extension PhoneLift {
    /// The large button and the outlined block are two ways to take the same step.
    func takeStep(_ shown: LiftFlow.Reps, log: Bool) {
        tap { flow in
            guard flow.mayGoOn, flow.planned == shown else { return nil }
            switch flow.screen {
            case .set where log && shown.set.weight != nil: return try flow.log(shown.set, now: .now)
            case .rest where !log, .changeover where !log: return try flow.goNow(.now)
            default: return nil
            }
        }
    }
}

struct LogButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.title2, weight: .heavy).width(.expanded))
            .foregroundStyle(.paper).multilineTextAlignment(.center)
            .padding(12).frame(maxWidth: .infinity, minHeight: 84)
            .background(.mainText, in: .rect(cornerRadius: 23))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct LastLiftSet: View {
    let phone: PhoneLift
    @Binding var panel: LiftPanel?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if let last = phone.flow.lift?.lastLogged, phone.flow.canUndo {
            let layout =
                size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(spacing: 6))
            layout {
                if let done = phone.flow.done {
                    Button {
                        panel = .last
                    } label: {
                        let unit = done.exercise.holds ? " sec" : ""
                        Text(
                            "Last set: \(done.count)\(unit) done  \(Text("Change").bold().foregroundStyle(.mainText))"
                        )
                        .foregroundStyle(.quietText)
                    }
                    .accessibilityLabel(
                        "Last set, \(done.exercise.plan.name), \(done.exercise.amount(done.count)) done. Change reps"
                    )
                }
                if !size.isAccessibilitySize { Spacer(minLength: 0) }
                Button("Undo", systemImage: "arrow.uturn.backward") {
                    phone.tap { try $0.undo(last, now: .now) }
                }
                .fontWeight(.semibold).accessibilityHint("Reopens the last set")
            }
            .font(.subheadline).buttonStyle(TextButton())
        }
    }
}

struct LiftTimer: View {
    let start: Date
    let seconds: Int?

    var body: some View {
        TimelineView(.periodic(from: start, by: 1)) { context in
            let elapsed = max(0, Int(context.date.timeIntervalSince(start)))
            if Double(elapsed) >= LiftSession.longRest {
                Text("Long break")
            } else {
                let goal = seconds.map { " of " + clock($0) } ?? ""
                Text("Rest \(clock(elapsed))\(goal)").monospacedDigit()
                    .accessibilityLabel(
                        "Rest \(spoken(elapsed))" + (seconds.map { " of " + spoken($0) } ?? ""))
            }
        }
    }

    private func spoken(_ seconds: Int) -> String {
        [seconds < 60 ? nil : counted(seconds / 60, "minute"), counted(seconds % 60, "second")]
            .compactMap(\.self).joined(separator: " ")
    }
}
