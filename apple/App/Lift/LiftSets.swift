import AppLogic
import Core
import Design
import Store
import SwiftUI

struct LiftSets: View {
    let phone: PhoneLift
    let lift: LiftSession
    @Binding var panel: LiftPanel?
    @ScaledMetric(relativeTo: .subheadline) private var width = 54.0

    private var live: Bool { lift.state == .live }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Your sets").sectionHeading()
                Spacer()
                Text(lift.setsDone).font(.subheadline).foregroundStyle(.quietText)
            }
            ForEach(lift.exercises) { exercise in
                Divider()
                let warm = exercise.sets.filter { $0.role == .warmup }
                let work = exercise.sets.filter { $0.role != .warmup }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(exercise.plan.name).font(.headline)
                        Spacer()
                        Text(status(exercise, work.count)).font(.footnote).foregroundStyle(.quietText)
                    }.accessibilityElement(children: .combine)
                    if !warm.isEmpty {
                        Text("Warm-ups").font(.footnote).foregroundStyle(.quietText)
                        row(warm, exercise, warm: true)
                    }
                    row(work, exercise, warm: false)
                    if !live {
                        let results = work.filter { $0.state == .done }.map { $0.words(exercise.plan) }
                        if !results.isEmpty {
                            Text(results.joined(separator: " · ")).font(.subheadline)
                                .foregroundStyle(.quietText).monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    private func status(_ exercise: LiftSession.Exercise, _ count: Int) -> String {
        if exercise.isSkipped { return "Skipped" }
        let line = "\(exercise.doneWork) of \(count) done"
        return exercise.reason == nil ? line : line + " · Stopped"
    }

    private func row(_ sets: [LiftSession.Set], _ exercise: LiftSession.Exercise, warm: Bool) -> some View {
        let heaviest = max(1, sets.compactMap { $0.weight?.milli }.max() ?? 1)
        let columns = [GridItem(.adaptive(minimum: max(44, warm ? width * 0.8 : width)), spacing: 7)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(sets) { set in
                let current = live && set.id == phone.flow.current?.id
                let done = set.state == .done
                let omitted = !done && (!live || !exercise.isOpen || set.state == .dropped)
                let share = Double(max(0, set.weight?.milli ?? heaviest)) / Double(heaviest)
                let label =
                    done ? set.words(exercise.plan) : exercise.load(of: set, reps: phone.flow.reps(of: set))
                let position = exercise.position(set)
                let state = done ? "Done" : omitted ? "Skipped" : current ? "Next" : "Planned"
                let block = LiftBlock(
                    set: set, current: current, omitted: omitted, share: share,
                    number: (sets.firstIndex(of: set) ?? 0) + 1)
                let words = "\(exercise.plan.name), \(position), \(label). \(state)"
                if let action = action(set, exercise) {
                    Button(action: action) { block }
                        .buttonStyle(.plain)
                        .accessibilityLabel(words)
                        .accessibilityHint(
                            current
                                ? (phone.flow.screen == .set(set) ? "Log this set" : "Start this set")
                                : done
                                    ? "Change reps"
                                    : omitted ? "Resume this exercise" : "Do this exercise first"
                        )
                } else {
                    block.accessibilityElement(children: .ignore).accessibilityLabel(words)
                }
            }
        }
    }

    /// Leave other blocks as information. The flow can change the last set and choose an exercise's next open set.
    private func action(_ set: LiftSession.Set, _ exercise: LiftSession.Exercise) -> (() -> Void)? {
        guard live else { return nil }
        let flow = phone.flow
        if flow.done?.set.id == set.id { return { panel = .last } }
        if case .skipped = flow.screen { return nil }
        if let next = flow.planned, next.set.id == set.id {
            let log = flow.screen == .set(set)
            return {
                if log && set.weight == nil { panel = .weight } else { phone.takeStep(next, log: log) }
            }
        }
        if exercise.next?.id == set.id, flow.others.contains(exercise) {
            return { phone.tap { $0.doFirst(exercise, now: .now) } }
        }
        if set.state != .done, set.role != .warmup, flow.resumable.contains(exercise) {
            return { phone.tap { try $0.resume(exercise, now: .now) } }
        }
        return nil
    }
}

private struct LiftBlock: View {
    let set: LiftSession.Set
    let current: Bool
    let omitted: Bool
    let share: Double
    let number: Int
    @ScaledMetric(relativeTo: .subheadline) private var height = 44.0

    private var warm: Bool { self.set.role == .warmup }
    private var fill: AnyShapeStyle {
        if omitted { return AnyShapeStyle(.quietFill) }
        let gold = PieceKind.lift.color
        if set.state == .done { return AnyShapeStyle(gold) }
        return AnyShapeStyle(gold.opacity(warm ? 0.13 : 0.26))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: warm ? 7 : 9)
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Group {
                if let result = set.result {
                    if result.reps == set.goal {
                        Image(systemName: "checkmark").bold()
                    } else {
                        Text("\(result.reps)/\(set.goal)").minimumScaleFactor(0.7)
                    }
                } else if omitted {
                    Text("–")
                } else {
                    Text("\(number)")
                }
            }
            .font(.subheadline.bold().monospacedDigit())
            .foregroundStyle(
                set.state == .done ? AnyShapeStyle(PieceKind.lift.ink) : AnyShapeStyle(.mainText)
            )
            .frame(
                maxWidth: warm ? height * 0.76 : .infinity,
                minHeight: height * max(0.58, pow(share, 1.7))
            )
            .background(fill, in: shape)
            .overlay { if current { shape.strokeBorder(.mainText, lineWidth: 2.5) } }
        }
        .frame(maxWidth: .infinity, minHeight: max(44, height))
        .contentShape(.rect)
    }
}

/// Never a sheet. A rest can run out while a finger is on the main button.
struct LiftQuestion: View {
    let phone: PhoneLift
    /// The question, once it has waited for the tap that was on its way.
    @State private var asking: LoggedTwice?
    @Environment(\.dynamicTypeSize) private var size

    private var question: LoggedTwice? { phone.flow.loggedTwice }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let asking, asking == question {
                let words = phone.flow.words(for: asking)
                Text("Was that one set or two?").sectionHeading()
                Text(words.exercises).font(.headline)
                Text(words.what).foregroundStyle(.quietText)
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                layout {
                    Button("One set") { answer(asking, areOne: true) }
                    Button("Two sets") { answer(asking, areOne: false) }
                }.buttonStyle(.quiet)
            }
        }
        .padding(.vertical, asking == nil ? 0 : 8)
        .task(id: question) {
            asking = nil
            guard let question, (try? await Task.sleep(for: .seconds(LoggedTwice.wait))) != nil else {
                return
            }
            asking = question
        }
        .onChange(of: asking) { phone.notePage() }
    }

    private func answer(_ twice: LoggedTwice, areOne: Bool) {
        phone.tap { try $0.settle(twice, areOne: areOne, now: .now) }
    }
}

struct LiftEnd: View {
    let phone: PhoneLift
    let lift: LiftSession
    let done: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size

    private static let efforts = [("Easy", 3.0), ("Fairly hard", 6.0), ("Hard", 8.0), ("All I had", 10.0)]

    var body: some View {
        TrainingColumns {
            VStack(spacing: 8) {
                ScreenTitle("Lift done")
                Text(lift.setsDone).font(.headline).foregroundStyle(.quietText)
                if let once = lift.countedOnce {
                    Text(once).font(.subheadline).foregroundStyle(.quietText).multilineTextAlignment(.center)
                }
                WeekView(model.picture()).frame(maxWidth: .widestButton)
            }.frame(maxWidth: .infinity)
        } second: {
            VStack(alignment: .leading, spacing: 16) {
                LiftQuestion(phone: phone)
                Text("How hard was it?").sectionHeading()
                LazyVGrid(columns: Array(repeating: GridItem(), count: size.isAccessibilitySize ? 1 : 2)) {
                    ForEach(Self.efforts, id: \.1) { name, effort in
                        let chosen = lift.effort == effort
                        Button {
                            phone.tap { try $0.rate(effort, now: .now) }
                        } label: {
                            HStack(spacing: 4) {
                                if chosen { Image(systemName: "checkmark") }
                                Text(name)
                            }
                        }.buttonStyle(.quiet).accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
                LiftSets(phone: phone, lift: lift, panel: .constant(nil))
                Button("Done") {
                    phone.close()
                    done()
                }
                .buttonStyle(.main)
                .disabled(phone.flow.loggedTwice != nil)
            }
        }
    }
}
