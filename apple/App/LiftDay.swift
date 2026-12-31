import AppLogic
import Core
import Design
import Store
import SwiftUI

extension AppModel {
    /// A suggested workout for some other day isn't a lift on today's plan.
    var todaysLift: NextLift? {
        guard known.hasPlan, !pick.isDone, pick.pick.kind == .lift || pick.second?.workout.kind == .lift
        else { return nil }
        return nextLift
    }
}

struct LiftLink: View {
    var landing = false
    var open: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(\.liftPresented) private var presented

    var body: some View {
        if model.canOpenLift {
            Button {
                presented.wrappedValue = true
            } label: {
                label
            }.buttonStyle(.plain)
        } else if (model.phoneLift == nil || !model.liftPaused)
            && (landing || model.liftGoingOn != nil || model.todaysLift != nil)
        {
            Group {
                if let open {
                    Button(action: open) { label }
                } else {
                    NavigationLink {
                        LiftDay()
                    } label: {
                        label
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var label: some View {
        HStack(spacing: 10) {
            IconShape(PieceKind.lift).frame(width: 24, height: 24).accessibilityHidden(true)
            Text(
                model.phoneLift?.flow.screen == .summary
                    ? "Lift done"
                    : model.liftGoingOn == nil ? "Today’s lift" : "Lift in progress"
            ).font(.headline)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.quietText)
        }
        .frame(minHeight: 52)
        .contentShape(.rect)
    }
}

/// Read the live session on every watch update, even if it started or ended with this page open.
struct LiftDay: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if model.phoneLift != nil, model.liftPaused {
                    Text("No training today").sectionHeading()
                } else if model.canOpenLift {
                    LiftLink()
                    if let lift = model.phoneLift?.flow.lift, lift.state == .live {
                        SetsFromNextTime(lift: lift)
                    }
                } else if let lift = model.liftGoingOn {
                    TrainingColumns {
                        VStack(alignment: .leading, spacing: 10) {
                            heading(lift.start.workoutName, lift.setsDone, "On your watch")
                            current(lift)
                        }
                    } second: {
                        liveSets(lift)
                    }
                    SetsFromNextTime(lift: lift)
                } else if let next = model.todaysLift {
                    TrainingColumns {
                        VStack(alignment: .leading, spacing: 16) {
                            heading(
                                model.lifting.workoutName(next.plan.workoutID),
                                counted(next.plan.workSets, "set"), "Today’s lift")
                            Text(next.why(model.lifting, on: model.known.today)).font(.headline)
                            if let phone = model.phoneLift {
                                StartLift(phone: phone)
                            } else if !next.plan.exercises.isEmpty {
                                Text("Open the app on your watch to start.").foregroundStyle(.quietText)
                            }
                            if !next.needSafetyBars(model.lifting.name).isEmpty {
                                Text(NextLift.safetyBars).font(.headline)
                            }
                        }
                    } second: {
                        PlannedSets(next: next, canChange: true)
                    }
                    DisclosureGroup {
                        LiftCard(next: next, showsSetsChoice: false).padding(.top, 10)
                    } label: {
                        Text("Weights and workout options").font(.headline)
                            .frame(minHeight: 48)
                    }
                } else {
                    ScreenTitle("Lift")
                    Text(model.pick.isDone ? "Done for today" : "No lift planned for today.")
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
        }
        .background(.paper)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func heading(_ title: String, _ count: String, _ caption: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(caption).font(.headline).foregroundStyle(.quietText)
                ScreenTitle(title)
                Text(count).font(.title3.bold()).monospacedDigit()
            }
            Spacer(minLength: 0)
            PieceView(DayPiece(Weekday(rawValue: model.known.today.weekday)!, .lift, state: .done))
                .frame(maxWidth: 80).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func current(_ lift: LiftSession) -> some View {
        if let set = lift.current, let exercise = lift.exercise(of: set.id) {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text(set.role == .warmup ? "Warm-up" : "Up next").font(.headline).foregroundStyle(.quietText)
                Text(exercise.plan.name).sectionHeading()
                let amount = exercise.plan.slot.target.isSeconds ? "\(set.goal) s" : counted(set.goal, "rep")
                let weight = set.weight.map { $0.text(exercise.plan.exercise.equipment) }
                Text([amount, weight].compactMap(\.self).joined(separator: " at ")).font(.title3.bold())
                if lift.needsSafetyBars(at: set) { Text(NextLift.safetyBars) }
            }
        }
        if let set = lift.lastLogged, let exercise = lift.exercise(of: set.id) {
            Text("Last set · \(exercise.plan.name), \(set.words(exercise.plan))").foregroundStyle(.quietText)
        }
        if let start = lift.restStart(at: .now) {
            LabeledContent("Rest") { RestClock(start: start) }.font(.headline)
        }
        Text("Log sets on your watch.").font(.subheadline).foregroundStyle(.quietText)
    }

    private func liveSets(_ lift: LiftSession) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your sets").sectionHeading().padding(.bottom, 8)
            ForEach(lift.exercises) { exercise in
                let sets = exercise.sets.filter { $0.role != .warmup }
                let skipped = exercise.isSkipped || exercise.reason != nil
                SetRow(
                    name: exercise.plan.name,
                    lines: [skipped ? "Stopped" : "\(exercise.doneWork) of \(sets.count) done"],
                    blocks: sets.map { set in
                        let omitted = set.state == .dropped || (skipped && set.state == .open)
                        let reps = set.result.map { String($0.reps) } ?? String(set.goal)
                        return SetBlock(
                            label: omitted ? "–" : reps, done: set.state == .done,
                            current: set.id == lift.current?.id)
                    })
            }
        }
    }
}

struct PlannedSets: View {
    let next: NextLift
    /// Each exercise has the choice between equal sets and lighter ones after the first.
    var canChange = false
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your sets").sectionHeading().padding(.bottom, 8)
            if next.plan.exercises.isEmpty {
                Text("Nothing in it is fine to do today.").font(.headline)
            }
            ForEach(next.plan.exercises, id: \.slotID) { exercise in
                let rules = next.book.exercises[exercise.exerciseID]
                let slot = next.book.workout(next.plan.workoutID)?.slots.first { $0.id == exercise.slotID }
                SetRow(
                    name: model.lifting.name(exercise.exerciseID),
                    lines: lines(exercise, rules, slot),
                    blocks: exercise.sets.map { SetBlock(label: String(max($0.reps, $0.aim))) },
                    showsDivider: !canChange)
                if canChange {
                    SetsChoice(workoutID: next.plan.workoutID, slotID: exercise.slotID, next: next)
                    Divider().padding(.top, 8)
                }
            }
            ForEach(next.plan.skipped, id: \.slotID) { skipped in
                Text(skipped.words(model.lifting)).padding(.top, 8)
            }
        }
    }

    /// The weight of every set, and the warm-ups on their own.
    private func lines(_ planned: PlannedExercise, _ rules: LiftExercise?, _ slot: LiftSlot?) -> [String] {
        guard let rules else { return [] }
        func words(_ weight: Weight) -> String { weight.text(rules.equipment) }
        return [
            planned.setsInWords(rules, slot: slot, weight: words), planned.warmUpInWords(weight: words),
        ].compactMap(\.self)
    }
}

struct SetBlock {
    let label: String
    var done = false
    var current = false
}

struct SetRow: View {
    let name: String
    let lines: [String]
    let blocks: [SetBlock]
    var showsDivider = true
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let stack = size.isAccessibilitySize || blocks.count > 3
            let layout =
                stack
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.headline)
                    ForEach(lines.indices, id: \.self) { i in
                        Text(lines[i]).font(.subheadline).monospacedDigit().foregroundStyle(.quietText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                if !size.isAccessibilitySize {
                    ForEach(0..<((blocks.count + 5) / 6), id: \.self) { row in
                        HStack(spacing: 5) {
                            ForEach(blocks.indices.dropFirst(row * 6).prefix(6), id: \.self) { i in
                                block(blocks[i])
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 11)
            if showsDivider { Divider() }
        }
        .accessibilityElement(children: .combine)
    }

    private func block(_ block: SetBlock) -> some View {
        Text(block.label).font(.subheadline.bold()).monospacedDigit()
            .foregroundStyle(block.done ? PieceKind.lift.ink : Color.primary)
            .frame(minWidth: 30, minHeight: 38)
            .background(
                block.done ? PieceKind.lift.color : PieceKind.lift.color.opacity(0.25),
                in: .rect(cornerRadius: 9)
            )
            .overlay {
                if block.current { RoundedRectangle(cornerRadius: 9).strokeBorder(.mainText, lineWidth: 2) }
            }
            .accessibilityLabel(block.current ? "Next, \(block.label)" : block.label)
    }
}
