import AppLogic
import Core
import Design
import Store
import SwiftUI

/// What the user opens over the lift.
enum LiftPage { case menu, others, weight, finish }

/// A lift under way, in place of the other pages. The next set, or the rest before it, is always already on
/// the screen when the wrist comes up.
struct LiftScreens: View {
    let lifting: LiftModel
    @State private var page: LiftPage?
    /// Opens "Something feels wrong". It is on `Root`, so that "Stop now" stays when an emergency closes this.
    @Binding var isWrong: Bool
    /// Something was said to be sore there since it was opened.
    @Binding var isSore: Bool
    /// The exercise is over already, so nobody is asked about the next one.
    @State private var isAsked = false
    @Environment(WatchModel.self) private var model
    @Environment(\.isLuminanceReduced) private var isDimmed

    var body: some View {
        Group {
            // Never a weight while a stop or being ill is on the screen.
            if isDimmed, lifting.mayGoOn, let lift = lifting.lift, lift.state == .live {
                DimmedLift(lifting: lifting)
            } else if let page {
                switch page {
                case .menu: LiftMenu(lifting: lifting, page: $page, onWrong: openWrong)
                case .others: OtherExercises(lifting: lifting, page: $page)
                case .weight:
                    if let set = lifting.current { WeightPage(lifting: lifting, set: set, page: $page) }
                case .finish: FinishPage(lifting: lifting, page: $page)
                }
            } else {
                screen
            }
        }
        .onChange(of: isWrong) {
            lifting.notePage()
            guard !isWrong else { return }
            lifting.askToStop(because: isSore && !isAsked)
            (isSore, isAsked) = (false, false)
        }
        .onChange(of: page) { lifting.notePage() }
        .onChange(of: lifting.screen) { lifting.notePage() }
        // Nor does a page stay open over it.
        .onChange(of: lifting.mayGoOn) { if !lifting.mayGoOn { page = nil } }
        // The set of a menu may be gone, for example after a message from the phone.
        .onChange(of: lifting.lift?.state) { page = nil }
    }

    @ViewBuilder private var screen: some View {
        switch lifting.screen {
        case .set(let set): SetScreen(lifting: lifting, set: set, page: $page)
        case .rest:
            if let set = lifting.current {
                SetScreen(lifting: lifting, set: set, isResting: true, page: $page)
            }
        case .changeover(let changeover):
            ChangeoverScreen(lifting: lifting, changeover: changeover, page: $page)
        case .skipped(let skip): SkippedScreen(lifting: lifting, skip: skip, onSore: sore)
        case .stop(let exercises, let isRuledOut):
            StopScreen(lifting: lifting, exercises: exercises, isRuledOut: isRuledOut, page: $page)
        case .ill:
            Message(title: "Rest until it passes", text: "Your sets are saved.") {
                Button("Finish the lift") { lifting.finish() }.buttonStyle(.main)
                Button("I'm not sick") { model.saysNotIll() }.buttonStyle(.quiet)
            }
        case .nothingLeft:
            Message(title: lifting.resumable.isEmpty ? "All sets done" : "Nothing left to do") {
                Button("Finish the lift") { lifting.finish() }.buttonStyle(.main)
                if !lifting.resumable.isEmpty {
                    Button("Take one up again") { page = .others }.buttonStyle(.quiet)
                }
                if lifting.exerciseToAddTo != nil {
                    Button("One more set") { lifting.addSet() }.buttonStyle(.quiet)
                }
                Button("Undo") { lifting.undo() }.buttonStyle(.quiet)
            }
        case .summary: LiftSummaryScreen(lifting: lifting)
        }
    }

    // MARK: Something hurts

    private func openWrong() {
        (page, isSore, isAsked, isWrong) = (nil, false, false, true)
    }

    /// "Sore" as the reason for a skip.
    private func sore() {
        lifting.explainSkip(.pain)
        (isSore, isAsked, isWrong) = (false, true, true)
    }
}

// MARK: The set

/// Everything for one set, and one button that logs it as planned. During the planned rest before it, the reps of the last
/// one can be corrected there instead.
private struct SetScreen: View {
    let lifting: LiftModel
    let set: LiftSession.Set
    var isResting = false
    @Binding var page: LiftPage?

    var body: some View {
        if let exercise = lifting.exercise(of: set) {
            ViewThatFits(in: .vertical) {
                content(exercise, hasLast: true)
                // On the smallest watch. The button never gets smaller, and never needs a scroll.
                content(exercise, hasLast: false)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 5)
            .liftToolbar(lifting, onMenu: { page = .menu })
        }
    }

    private func content(_ exercise: LiftSession.Exercise, hasLast: Bool) -> some View {
        VStack(spacing: hasLast ? 3 : 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(exercise.plan.name).font(.subheadline.bold()).foregroundStyle(PieceKind.lift.color)
                Spacer(minLength: 0)
                Text(exercise.name(of: set)).font(.caption2).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            HStack(spacing: 6) {
                SetBlocks(exercise: exercise, current: set.id)
                if let start = lifting.restStart { RestClock(start: start) }
            }
            .frame(height: hasLast ? 18 : 12)
            WeightButton(exercise: exercise, set: set) { page = .weight }
                .frame(height: hasLast ? 42 : 34)
            details(exercise, hasLast: hasLast)
            Spacer(minLength: 0)
            if isResting {
                HStack(spacing: 6) {
                    RepsButton(lifting: lifting, height: 64)
                    Button("Go now") { lifting.goNow() }
                        .buttonStyle(DarkButton(isNarrow: true, height: 64))
                }
            } else {
                logButton(exercise)
            }
        }
    }

    @ViewBuilder private func details(_ exercise: LiftSession.Exercise, hasLast: Bool) -> some View {
        let loading = lifting.lift.flatMap { exercise.plan.exercise.loading(set.weight, in: $0.start.gym) }
        if let loading { small(loading, .mainText) }
        if lifting.isNotSaved {
            small("That wasn't saved", .stop)
        } else if lifting.recorder?.wasTakenOver == true {
            small("Heart rate stopped. Your sets are saved.", .quietText)
        } else if lifting.lift?.needsSafetyBars(at: set) == true {
            // Two lines where there is room for them.
            Text(hasLast ? NextLift.safetyBars : "Alone? Set the safety bars.")
                .font(.footnote).foregroundStyle(.mainText).lineLimit(hasLast ? 2 : 1).minimumScaleFactor(0.7)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        } else if set.weight == nil {
            small("Start light, up to 7 out of 10", .quietText)
        } else if isResting, let drop {
            small(drop, .mainText)
        } else if hasLast {
            small(
                exercise.lastTime(for: set) ?? (isBeforeWarmUp(exercise) ? "No rest after" : " "), .quietText)
        }
    }

    /// What a missed top set changes.
    private var drop: String? {
        guard let last = lifting.lift?.lastLogged, last.isMissed, last.role == .top, set.role == .backoff,
            let weight = set.weight, let planned = set.plan.weight, weight.milli < planned.milli
        else { return nil }
        return "Back-offs drop to \(weight.number)"
    }

    private func isBeforeWarmUp(_ exercise: LiftSession.Exercise) -> Bool {
        set.role == .warmup && exercise.openSets.contains { $0.role == .warmup && $0.id != set.id }
    }

    private func small(_ text: String, _ style: SurfaceStyle) -> some View {
        Text(text).font(.footnote).foregroundStyle(style).lineLimit(1).minimumScaleFactor(0.7)
    }

    /// Without a weight there is nothing to log yet.
    private func logButton(_ exercise: LiftSession.Exercise) -> some View {
        Button {
            if set.weight == nil { page = .weight } else { lifting.log() }
        } label: {
            if set.weight == nil {
                Text("Choose the weight").font(.headline)
            } else if lifting.isNotSaved {
                Text("Not saved. Tap again").font(.headline)
            } else {
                Label(exercise.reps(set.goal), systemImage: "checkmark")
                    .font(.system(.title2, weight: .heavy).width(.expanded))
            }
        }
        .buttonStyle(LogButton())
        .handGestureShortcut(.primaryAction)
        .accessibilityLabel(spoken(exercise))
        .accessibilityAction(named: "Change weight") { page = .weight }
    }

    private func spoken(_ exercise: LiftSession.Exercise) -> String {
        [
            exercise.plan.name, exercise.name(of: set).lowercased(),
            set.weight.map(exercise.plan.exercise.words), exercise.reps(set.goal),
            set.weight == nil ? "Choose the weight" : "Log it",
        ].compactMap(\.self).joined(separator: ", ")
    }
}

/// 64 points high, so it can be hit without looking.
private struct LogButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .foregroundStyle(PieceKind.lift.ink)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(PieceKind.lift.color, in: .rect(cornerRadius: 28))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct WeightButton: View {
    let exercise: LiftSession.Exercise
    let set: LiftSession.Set
    let change: () -> Void

    var body: some View {
        Button(action: change) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let weight = set.weight {
                    let isAdded = exercise.plan.exercise.equipment == .added
                    if isAdded, weight.milli == 0 {
                        Text("Body weight").font(.system(.title3, weight: .heavy).width(.expanded))
                    } else {
                        Text((isAdded && weight.milli > 0 ? "+" : "") + weight.number)
                            .font(.system(size: 36, weight: .heavy).width(.expanded).monospacedDigit())
                        Text(weight.unit.rawValue + (weight.milli < 0 ? " help" : "")).font(.footnote.bold())
                    }
                } else {
                    Text("No weight yet").font(.headline)
                }
                Spacer(minLength: 0)
                Image(systemName: "plus.forwardslash.minus").font(.headline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Weight, \(set.weight.map(exercise.plan.exercise.words) ?? "none yet"). Change")
    }
}

/// One block for each set of the exercise. The height is the weight against the heaviest of them, raised to
/// a power so that back-off sets look different. Warm-ups are narrower and paler.
struct SetBlocks: View {
    let exercise: LiftSession.Exercise
    let current: RecordID?

    var body: some View {
        let color = PieceKind.lift.color
        let most = exercise.sets.compactMap { $0.weight?.milli }.max() ?? 0
        GeometryReader { frame in
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(exercise.sets) { set in
                    let share = most > 0 ? Double(max(0, set.weight?.milli ?? most)) / Double(most) : 1
                    let shape = RoundedRectangle(cornerRadius: 3)
                    shape
                        .fill(set.state == .done ? AnyShapeStyle(color) : AnyShapeStyle(color.opacity(0.28)))
                        .overlay { if set.id == current { shape.strokeBorder(.white, lineWidth: 1.5) } }
                        .opacity(set.role == .warmup ? 0.6 : set.state == .dropped ? 0.4 : 1)
                        .frame(
                            maxWidth: set.role == .warmup ? 12 : .infinity,
                            minHeight: max(5, frame.size.height * pow(share, 1.7)),
                            maxHeight: max(5, frame.size.height * pow(share, 1.7)))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

// MARK: Rest

/// Counts up from the last logged set, quietly: no color, no sound, no word about being late. After a while it stops
/// counting.
private struct RestClock: View {
    let start: Date

    var body: some View {
        let end = start + LiftSession.longRest
        TimelineView(.explicit([start, end])) { _ in
            if .now < end {
                // The timer alone would take all the room there is.
                Text("00:00").hidden().overlay(alignment: .trailing) {
                    Text(timerInterval: start...end, countsDown: false).multilineTextAlignment(.trailing)
                }
            } else {
                Text("Long break")
            }
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .fixedSize()
        .accessibilityLabel(
            .now < end
                ? Text("Rest \(Text(timerInterval: start...end, countsDown: false))") : Text("Long break"))
    }
}

/// The reps just logged. Each tap takes one off, and after the first the Crown does it too.
private struct RepsButton: View {
    let lifting: LiftModel
    var height = 50.0
    @State private var turned = 0.0
    @FocusState private var isFocused: Bool

    var body: some View {
        if let set = lifting.lift?.lastLogged, let reps = set.result?.reps,
            let exercise = lifting.exercise(of: set)
        {
            Button {
                lifting.fewer()
            } label: {
                VStack(spacing: 0) {
                    Text(exercise.reps(reps)).font(.headline)
                    Text(set.isMissed ? "of \(set.plan.reps)" : "Fewer? Tap").font(.caption2)
                        .lineLimit(1).minimumScaleFactor(0.5).opacity(0.85)
                }
            }
            .buttonStyle(DarkButton(isCrowned: lifting.hasCrown, height: height))
            .focusable(lifting.hasCrown)
            .focused($isFocused)
            .digitalCrownRotation(
                $turned, from: 0, through: Double(max(set.goal, reps) + 5 * lifting.repStep),
                by: Double(lifting.repStep), sensitivity: .low, isContinuous: false,
                isHapticFeedbackEnabled: true
            )
            .onChange(of: reps, initial: true) { turned = Double(reps) }
            .onChange(of: turned) {
                let new = Int(turned.rounded())
                if lifting.hasCrown, new != reps { lifting.setReps(new) }
            }
            .onChange(of: lifting.hasCrown, initial: true) { isFocused = lifting.hasCrown }
            .accessibilityLabel("\(exercise.reps(reps)) logged. One fewer")
        }
    }
}

private struct DarkButton: ButtonStyle {
    var isCrowned = false
    /// Only as wide as its words, and the button beside it gets the rest.
    var isNarrow = false
    var height = 50.0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(.white)
            .padding(.horizontal, isNarrow ? 8 : 4)
            .frame(maxWidth: isNarrow ? nil : .infinity, minHeight: height)
            .background(Color(white: 0.13), in: .rect(cornerRadius: 18))
            .overlay {
                if isCrowned { RoundedRectangle(cornerRadius: 18).strokeBorder(.green, lineWidth: 2) }
            }
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Beside words. It takes taps a little around it too.
private struct SmallButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.bold())
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(Color(white: 0.2), in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .padding(.vertical, 6)
            .contentShape(.rect)
            .padding(.vertical, -6)
    }
}

// MARK: Between exercises

/// There is no rest after an exercise's last set, so this is where its reps can still be corrected.
private struct ChangeoverScreen: View {
    let lifting: LiftModel
    let changeover: LiftModel.Changeover
    @Binding var page: LiftPage?

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(changeover.done.plan.name) done").foregroundStyle(.secondary)
                    if let next = changeover.done.nextTime(changeover.result) {
                        Text("Next time \(next)").fontWeight(.semibold)
                    }
                }
                .font(.footnote)
                Spacer(minLength: 0)
                if lifting.exerciseToAddTo != nil {
                    Button("+1 set") { lifting.addSet() }.buttonStyle(SmallButton())
                        .accessibilityLabel("One more set of \(changeover.done.plan.name)")
                }
            }
            Spacer(minLength: 0)
            if let set = lifting.current, let exercise = lifting.exercise(of: set) {
                Text(exercise.plan.name).font(.system(.title3, weight: .heavy).width(.expanded))
                    .foregroundStyle(PieceKind.lift.color)
                Text(exercise.load(of: set)).font(.headline)
                if let gym = lifting.lift?.start.gym,
                    let loading = exercise.plan.exercise.loading(set.weight, in: gym)
                {
                    Text(loading).font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("That's all of it").font(.system(.title3, weight: .heavy).width(.expanded))
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                RepsButton(lifting: lifting)
                Button(lifting.current == nil ? "Finish" : "Next") { lifting.goNow() }
                    .buttonStyle(
                        MainButton(fill: AnyShapeStyle(PieceKind.lift.color), ink: PieceKind.lift.ink)
                    )
                    .handGestureShortcut(.primaryAction)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(8)
        .liftToolbar(lifting, onMenu: { page = .menu })
    }
}

/// Why, if the user wants to say. It goes away by itself.
private struct SkippedScreen: View {
    let lifting: LiftModel
    let skip: LiftModel.Skip
    let onSore: () -> Void

    private var isStopped: Bool { skip.exercise.doneWork > 0 }

    var body: some View {
        ScrollView {
            VStack(spacing: 5) {
                Text("\(skip.exercise.plan.name) \(isStopped ? "stopped" : "skipped")").font(.headline)
                Text(isStopped ? "Not counted as a miss." : "Same weight next time.")
                    .font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 5) {
                    Button("In use") { lifting.explainSkip(.other) }
                    Button("No time") { lifting.explainSkip(.time) }
                }
                HStack(spacing: 5) {
                    Button("Sore", action: onSore)
                    Button("Tired") { lifting.explainSkip(.tired) }
                }
                Button(lifting.current == nil ? "Finish" : "Next") { lifting.moveOn() }.buttonStyle(.main)
            }
            .buttonStyle(QuietButton(minHeight: 40))
            .multilineTextAlignment(.center)
            .scenePadding(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize)
        .liftToolbar(lifting)
    }
}

/// Something hurts. What a sore spot rules out can't be gone on with.
private struct StopScreen: View {
    let lifting: LiftModel
    let exercises: [LiftSession.Exercise]
    let isRuledOut: Bool
    @Binding var page: LiftPage?

    var body: some View {
        let names = exercises.map { $0.plan.name.lowercased() }.formatted(.list(type: .and))
        // All of its sets are done, but its weight shouldn't go up.
        let isOver = !exercises.contains(where: \.isOpen)
        Message(
            title: isOver ? "Did \(names) hurt?" : "Stop \(names)" + (isRuledOut ? "" : "?"),
            text: isOver
                ? "Then it stays at the same weight next time."
                : "Your sets are saved, and it isn't a miss."
        ) {
            Button(isOver ? "Yes" : "Carry on with the rest") { lifting.stopExercises(exercises) }
                .buttonStyle(.main)
            Button("Finish the lift") { lifting.finish() }.buttonStyle(.quiet)
            if !isRuledOut {
                Button(isOver ? "No, keep going" : "Keep going") { lifting.keepGoing() }.buttonStyle(.quiet)
            }
        }
    }
}

// MARK: Always On

/// With the wrist down: the same places, thinner and dimmer, without anything filled in and without buttons.
private struct DimmedLift: View {
    let lifting: LiftModel

    var body: some View {
        if let set = lifting.current, let exercise = lifting.exercise(of: set), let lift = lifting.lift {
            let weight = lifting.picked ?? set.weight
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(exercise.plan.name).font(.headline).foregroundStyle(PieceKind.lift.color)
                    Spacer(minLength: 0)
                    if let start = lifting.restStart { RestClock(start: start) }
                }
                Text(weight.map(exercise.plan.exercise.words) ?? "No weight yet")
                    .font(.system(size: 34, weight: .medium).width(.expanded).monospacedDigit())
                Text(exercise.reps(set.goal)).font(.headline).fontWeight(.medium)
                Text(lifting.picked == nil ? exercise.name(of: set) : "Not set yet").font(.footnote)
                if let loading = exercise.plan.exercise.loading(weight, in: lift.start.gym) {
                    Text(loading).font(.footnote)
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 2) {
                Text("All sets done").font(.headline).foregroundStyle(PieceKind.lift.color)
                Text("Finish the lift").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: The buttons at the top

/// The clock has the right half of it.
private let liftToolbarHeight = 42.0

private struct RoundButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(Color(white: 0.18), in: .circle)
            // Easier to hit than it looks.
            .contentShape(Rectangle().inset(by: -6))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension View {
    /// ⋯ and Undo, at the top left. Undo is there from the first logged set on. The system's bar has room
    /// for only one of them there, and takes more of the height.
    fileprivate func liftToolbar(_ lifting: LiftModel, onMenu: (() -> Void)? = nil) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 7) {
                if let onMenu {
                    Button("Skip, switch or finish", systemImage: "ellipsis", action: onMenu)
                }
                if lifting.canUndo {
                    Button("Undo", systemImage: "arrow.uturn.backward") { lifting.undo() }
                }
                Spacer(minLength: 0)
            }
            .buttonStyle(RoundButton())
            .padding(.leading, 10)
            .frame(height: liftToolbarHeight - 2, alignment: .bottom)
            .padding(.bottom, 2)
        }
        .ignoresSafeArea()
        .toolbarVisibility(.hidden, for: .navigationBar)
    }

    func closeButton(_ close: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Back", systemImage: "xmark", action: close)
            }
        }
    }
}
