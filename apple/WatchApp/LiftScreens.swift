import AppLogic
import Core
import Design
import Store
import SwiftUI
import WatchKit

/// What the user opens over the lift.
enum LiftPage { case menu, others, weight, finish, heart, rest }

/// A lift under way, in place of the other pages. The next set, or the rest before it, is always already on
/// the screen when the wrist comes up.
struct LiftScreens: View {
    let lifting: LiftModel
    @State private var page: LiftPage?
    /// The question, once it has waited for the tap that was on its way.
    @State private var asking: LoggedTwice?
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
                case .heart: HeartPage(lifting: lifting, page: $page)
                case .rest:
                    if let exercise = lifting.exercise(of: lifting.current) {
                        RestPage(lifting: lifting, exercise: exercise, page: $page)
                    }
                }
            } else if let asking, asking == question {
                OneOrTwoScreen(lifting: lifting, twice: asking)
            } else {
                screen
            }
        }
        .task(id: question) {
            asking = nil
            guard let question, (try? await Task.sleep(for: .seconds(LoggedTwice.wait))) != nil else {
                return
            }
            asking = question
        }
        .onChange(of: asking) { lifting.notePage() }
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

    /// A set may come up while the question is waiting. The log button always gets that page.
    private var question: LoggedTwice? {
        guard !isDimmed, !isWrong, page == nil else { return nil }
        switch lifting.screen {
        case .rest, .changeover, .nothingLeft, .summary: return lifting.loggedTwice
        default: return nil
        }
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

// MARK: One set or two

/// Both devices logged, not having heard of each other. It is there in a rest or at the end, and goes away when the next set
/// comes up.
private struct OneOrTwoScreen: View {
    let lifting: LiftModel
    let twice: LoggedTwice

    var body: some View {
        ScrollView {
            VStack(spacing: isSmallWatch ? 3 : 6) {
                if lifting.lift?.state == .live, let start = lifting.restStart {
                    RestClock(start: start, seconds: lifting.restSeconds)
                }
                Text("One set or two?")
                    .font(.system(.headline, weight: .heavy).width(.expanded))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                if let words = lifting.words(for: twice) {
                    VStack(spacing: 1) {
                        Text(words.exercises).fontWeight(.semibold).foregroundStyle(PieceKind.lift.color)
                        // Both buttons have to be on the smallest watch, without turning the Crown.
                        Text(isSmallWatch ? words.what.replacing(" seconds", with: " s") : words.what)
                            .accessibilityLabel(words.what)
                    }
                    .font(.footnote)
                }
                if lifting.isNotSaved { Text("That wasn't saved").font(.footnote).foregroundStyle(.stop) }
                HStack(spacing: 6) {
                    Button("One") { lifting.settle(twice, areOne: true) }.accessibilityLabel("One set")
                    Button("Two") { lifting.settle(twice, areOne: false) }.accessibilityLabel("Two sets")
                }
                .buttonStyle(QuietButton(minHeight: isSmallWatch ? 44 : 50))
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .scenePadding(.horizontal)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }
}

// MARK: The set

/// Everything for one set, and one button that logs it as planned. During the planned rest before it, all that is large
/// is about this set too. One small line, which says so, is about the last one.
private struct SetScreen: View {
    let lifting: LiftModel
    let set: LiftSession.Set
    var isResting = false
    @Binding var page: LiftPage?

    /// How much of the height the screen may take. Things are left out rather than made small, and the big button is
    /// always whole.
    private enum Room { case all, little, least }

    var body: some View {
        if let exercise = lifting.exercise(of: set) {
            ViewThatFits(in: .vertical) {
                screen(exercise, .all)
                screen(exercise, .little)
                screen(exercise, .least)
                // Only with very large text.
                ScrollView { screen(exercise, .least) }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, isSmallWatch ? 2 : 5)
            .liftToolbar(lifting, onMenu: { page = .menu })
        }
    }

    @ViewBuilder private func screen(_ exercise: LiftSession.Exercise, _ room: Room) -> some View {
        if isResting { rest(exercise, room) } else { content(exercise, room) }
    }

    private func content(_ exercise: LiftSession.Exercise, _ room: Room) -> some View {
        VStack(spacing: room == .all ? 3 : 1) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(exercise.plan.name).font(.subheadline.bold()).foregroundStyle(PieceKind.lift.color)
                Spacer(minLength: 0)
                Text(exercise.name(of: set)).font(.caption2).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .fixedSize(horizontal: false, vertical: true)
            // There is no room for both beside each other.
            if let start = lifting.restStart {
                restClock(since: start)
            } else {
                SetBlocks(exercise: exercise, current: set.id).frame(height: room == .all ? 18 : 12)
            }
            weightButton(exercise, room)
            plates(exercise)
            if room == .all || mustSay { line(exercise, room) }
            Spacer(minLength: 0)
            // With a line that has to be there, the smallest watch has a little less room for it.
            logButton(exercise, height: room == .least && mustSay ? 52 : 64)
        }
    }

    /// The set after the rest, and nothing large about the last one.
    private func rest(_ exercise: LiftSession.Exercise, _ room: Room) -> some View {
        VStack(spacing: room == .all ? 3 : room == .little ? 1 : 0) {
            if let start = lifting.restStart { restClock(since: start) }
            Text("Next: \(exercise.name(of: set, isLong: true))")
                .font(.headline).foregroundStyle(PieceKind.lift.color)
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Next: \(exercise.plan.name), \(exercise.name(of: set, isLong: true))")
            weightButton(exercise, room)
            if room == .least, lifting.isNotSaved {
                small("That wasn't saved", .stop)
            } else {
                plates(exercise)
            }
            if room != .least { line(exercise, room) }
            Spacer(minLength: 0)
            LastSetLine(lifting: lifting)
            Button("Start \(exercise.shortName(of: set))") { lifting.goNow() }
                .buttonStyle(DarkButton(height: room == .all ? 50 : 44))
        }
    }

    private func weightButton(_ exercise: LiftSession.Exercise, _ room: Room) -> some View {
        let height: CGFloat = room == .all ? 42 : room == .little ? 30 : 28
        return WeightButton(exercise: exercise, set: set, reps: lifting.reps(of: set), isResting: isResting) {
            page = .weight
        }
        // It takes what is left over, up to its full size.
        .frame(minHeight: 26, idealHeight: height, maxHeight: 42)
    }

    private func restClock(since start: Date) -> some View {
        Button {
            page = .rest
        } label: {
            RestClock(start: start, seconds: lifting.restSeconds)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Easier to hit than it looks.
                .padding(.vertical, 10).contentShape(.rect).padding(.vertical, -10)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Changes the rest and its reminder")
    }

    /// With the heart rate. The plates are never cut: they lose "a side" first.
    private func plates(_ exercise: LiftSession.Exercise) -> some View {
        let loading =
            lifting.lift.flatMap { exercise.plan.exercise.loading(set.weight, in: $0.start.gym) } ?? " "
        let short = loading.replacing(" a side", with: "")
        return ViewThatFits(in: .horizontal) {
            if let weight = set.weight, exercise.plan.exercise.equipment == .barbell,
                let side = lifting.lift?.start.gym.platesOnSide(
                    for: weight, exerciseID: exercise.plan.exercise.id),
                side.contains(where: { $0.color != nil })
            {
                HStack(spacing: 4) {
                    PlateRack(
                        side.map {
                            let value = Weight(milli: $0.weight, unit: weight.unit)
                            return PlateStamp(
                                value.value.formatted(.number.precision(.fractionLength(0...3))),
                                size: value.value(in: .kg) / 25,
                                paint: $0.color.flatMap { .init(rawValue: $0.rawValue) })
                        }, style: .line)
                    Text("a side")
                    Spacer(minLength: 0)
                    heartRate
                }
            }
            HStack(spacing: 6) {
                Text(loading)
                Spacer(minLength: 0)
                heartRate
            }
            HStack(spacing: 4) {
                Text(short).minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                heartRate
            }
        }
        .font(.footnote).foregroundStyle(.mainText).lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var heartRate: some View {
        if let heart = lifting.recorder?.heart {
            if heart.isMissing {
                Button {
                    page = .heart
                } label: {
                    HeartRate(heart: heart)
                        // Easier to hit than it looks.
                        .padding(12).contentShape(.rect).padding(-12)
                }
                .buttonStyle(.plain)
            } else {
                HeartRate(heart: heart)
            }
        }
    }

    private var hasNoHeartRate: Bool { lifting.recorder?.heart.isMissing == true }

    /// Something in `line` that can't be left out.
    private var mustSay: Bool { lifting.isNotSaved || hasNoHeartRate || needsSafetyBars || set.weight == nil }

    /// Once for each exercise. It is on the page before Start too.
    private var needsSafetyBars: Bool {
        guard !isResting, let exercise = lifting.exercise(of: set),
            lifting.lift?.needsSafetyBars(at: set) == true
        else { return false }
        return !exercise.sets.contains { $0.state == .done }
    }

    @ViewBuilder private func line(_ exercise: LiftSession.Exercise, _ room: Room) -> some View {
        if lifting.isNotSaved {
            small("That wasn't saved", .stop)
        } else if hasNoHeartRate {
            Button {
                page = .heart
            } label: {
                let asks = lifting.recorder?.heart == LiftRecorder.Heart.none(.notAsked)
                let words = asks ? "Allow heart rate" : "No heart rate"
                small(Text("\(words) \(Image(systemName: "chevron.right"))"), .mainText)
                    // Easier to hit than it looks.
                    .padding(.vertical, 7).contentShape(.rect).padding(.vertical, -7)
            }
            .buttonStyle(.plain)
        } else if needsSafetyBars {
            // Two lines where there is room for them.
            Text(room == .all ? NextLift.safetyBars : "Alone? Set the safety bars.")
                .font(.footnote).foregroundStyle(.mainText).lineLimit(room == .all ? 2 : 1)
                .minimumScaleFactor(0.5).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        } else if set.weight == nil {
            small("Start light, up to 7 out of 10", .quietText)
        } else if isResting, let drop {
            small(drop, .mainText)
        } else if room == .all {
            small(
                exercise.lastTime(for: set) ?? (isBeforeWarmUp(exercise) ? "No rest after" : " "), .quietText)
        }
    }

    /// What a missed top set changes.
    private var drop: String? {
        guard let last = lifting.lift?.lastLogged, last.isMissed, last.role == .top, set.role == .backoff,
            let weight = set.weight, let planned = set.plan.weight, weight.milli < planned.milli
        else { return nil }
        return "Lighter sets drop to \(weight.number)"
    }

    private func isBeforeWarmUp(_ exercise: LiftSession.Exercise) -> Bool {
        set.role == .warmup && exercise.openSets.contains { $0.role == .warmup && $0.id != set.id }
    }

    private func small(_ text: String, _ style: SurfaceStyle) -> some View { small(Text(text), style) }

    private func small(_ text: Text, _ style: SurfaceStyle) -> some View {
        text.font(.footnote).foregroundStyle(style).lineLimit(1).minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Without a weight there is nothing to log yet.
    private func logButton(_ exercise: LiftSession.Exercise, height: CGFloat) -> some View {
        Button {
            if set.weight == nil { page = .weight } else { lifting.log(set) }
        } label: {
            if set.weight == nil {
                Text("Choose the weight").font(.headline)
            } else if lifting.isNotSaved {
                Text("Not saved. Tap again").font(.headline)
            } else {
                Label(exercise.reps(lifting.reps(of: set)), systemImage: "checkmark")
                    .font(.system(.title2, weight: .heavy).width(.expanded))
            }
        }
        .buttonStyle(LogButton(height: height))
        .handGestureShortcut(.primaryAction)
        .accessibilityLabel(spoken(exercise))
        .accessibilityAction(named: "Change weight") { page = .weight }
    }

    private func spoken(_ exercise: LiftSession.Exercise) -> String {
        [
            exercise.plan.name, exercise.name(of: set).lowercased(),
            set.weight.map(exercise.plan.exercise.words), exercise.reps(lifting.reps(of: set)),
            set.weight == nil ? "Choose the weight" : "Log it",
        ].compactMap(\.self).joined(separator: ", ")
    }
}

/// The last beat that the watch measured, or a crossed out heart when something is wrong. Then a tap says what.
private struct HeartRate: View {
    let heart: LiftRecorder.Heart

    var body: some View {
        let beats: Int? = if case .beats(let beats) = heart { beats } else { nil }
        HStack(spacing: 3) {
            if heart.isMissing {
                Image(systemName: "heart.slash.fill")
                Image(systemName: "chevron.right").imageScale(.small)
            } else {
                Image(systemName: "heart.fill").imageScale(.small)
                Text(beats.map(String.init) ?? "–").monospacedDigit()
            }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            beats.map { "Heart rate \($0)" } ?? (heart.isMissing ? "No heart rate" : "No heart rate yet"))
    }
}

/// 64 points high, so it can be hit without looking.
private struct LogButton: ButtonStyle {
    var height = 64.0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .foregroundStyle(PieceKind.lift.ink)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(PieceKind.lift.color, in: .rect(cornerRadius: 28))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct WeightButton: View {
    let exercise: LiftSession.Exercise
    let set: LiftSession.Set
    /// What the button of the set logs.
    let reps: Int
    /// With the reps, because no button on the screen has them then, and without the mark for a change.
    let isResting: Bool
    let change: () -> Void

    var body: some View {
        Button(action: change) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                // One text, so that it gets smaller in one piece and no digit is ever cut off.
                words
                Spacer(minLength: 0)
                if !isResting {
                    Image(systemName: "plus.forwardslash.minus").font(.headline).foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.3)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "Weight, \(set.weight.map(exercise.plan.exercise.words) ?? "none yet")"
                + (isResting ? ", \(exercise.reps(reps))" : "") + ". Change")
    }

    /// "122.5 lb × 8"
    private var words: Text {
        let end = Text(isResting ? " × \(reps)" + (exercise.isSeconds ? " sec" : "") : "")
            .font(.system(.title2, weight: .heavy).width(.expanded).monospacedDigit())
        guard let weight = set.weight else { return Text("\(Text("No weight yet").font(.headline))\(end)") }
        let isAdded = exercise.plan.exercise.equipment == .added
        if isAdded, weight.milli == 0 {
            // Words and reps in one size, or the words get too small beside "× 30 sec".
            return Text(
                "Body weight\(isResting ? " × \(exercise.isSeconds ? "\(reps) sec" : "\(reps)")" : "")"
            )
            .font(.system(.title3, weight: .heavy).width(isResting ? .standard : .expanded).monospacedDigit())
        }
        let number = Text((isAdded && weight.milli > 0 ? "+" : "") + weight.number)
            .font(.system(size: 36, weight: .heavy).width(.expanded).monospacedDigit())
        let unit = Text(" " + weight.unit.rawValue + (weight.milli < 0 ? " help" : "")).font(.footnote.bold())
        return Text("\(number)\(unit)\(end)")
    }
}

/// One block for each set of the exercise. The height is the weight against the heaviest of them, raised to
/// a power so that lighter sets look different. Warm-ups are narrower and paler.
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

/// "Rest 1:32 of 3:00". It counts up from the last logged set and goes on when the planned rest is over, quietly: no
/// color, no word about being late. After a while it stops counting.
private struct RestClock: View {
    let start: Date
    /// `nil` if no rest was planned.
    let seconds: Int?

    var body: some View {
        let end = start + LiftSession.longRest
        TimelineView(.explicit([start, end])) { _ in
            if .now < end {
                HStack(spacing: 3) {
                    Text("Rest").foregroundStyle(.secondary)
                    // The timer alone would take all the room there is.
                    Text("00:00").hidden().overlay(alignment: .trailing) {
                        Text(timerInterval: start...end, countsDown: false).multilineTextAlignment(.trailing)
                    }
                    if let seconds { Text("of \(clock(seconds))").foregroundStyle(.secondary) }
                }
            } else {
                Text("Long break")
            }
        }
        .font(.footnote.weight(.semibold).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// "Did 5 reps", with one fewer and one more. Not after a warm-up: nothing depends on its reps, and beside the
/// next set they would read as its plan.
private struct LastSetLine: View {
    let lifting: LiftModel

    var body: some View {
        if let set = lifting.lift?.lastLogged, set.role != .warmup, let reps = set.result?.reps,
            let exercise = lifting.exercise(of: set)
        {
            HStack(spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    Text("Did \(exercise.reps(reps))")
                    Text("Did \(reps)")
                    Text("\(reps)")
                }
                .font(.footnote).foregroundStyle(.quietText).lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Last set: \(exercise.reps(reps)) done")
                Spacer(minLength: 0)
                change("minus", set, to: reps - lifting.repStep, "One fewer in the last set").disabled(
                    reps == 0)
                change("plus", set, to: reps + lifting.repStep, "One more in the last set")
            }
        }
    }

    private func change(_ sign: String, _ set: LiftSession.Set, to reps: Int, _ label: String) -> some View {
        Button {
            lifting.setReps(reps, of: set)
        } label: {
            Image(systemName: sign).frame(width: 14, height: 14)
        }
        .buttonStyle(SmallButton())
        .accessibilityLabel(label)
    }
}

private struct DarkButton: ButtonStyle {
    var height = 50.0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Color(white: 0.13), in: .rect(cornerRadius: 18))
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

    /// What is left out first when the watch is small.
    private enum Room { case all, noPlates, noExtraSet }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(.all)
            content(.noPlates)
            content(.noExtraSet)
            // Only with very large text.
            ScrollView { content(.noExtraSet) }
        }
        .padding(.horizontal, 8)
        .padding(.top, isSmallWatch ? 0 : 6)
        .padding(.bottom, isSmallWatch ? 2 : 8)
        .liftToolbar(lifting, onMenu: { page = .menu })
    }

    private func content(_ room: Room) -> some View {
        VStack(spacing: room == .noExtraSet ? 0 : 3) {
            HStack(spacing: 4) {
                Text("\(changeover.done.plan.name) done").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // It is in ⋯ too.
                if room != .noExtraSet, lifting.exerciseToAddTo != nil {
                    Button("+1 set") { lifting.addSet() }.buttonStyle(SmallButton())
                        .accessibilityLabel("One more set of \(changeover.done.plan.name)")
                }
            }
            .font(.footnote)
            if let next = changeover.done.nextTime(changeover.result) {
                Text("Next time \(next)").font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
            if let set = lifting.current, let exercise = lifting.exercise(of: set) {
                Text(exercise.plan.name).font(.system(.title3, weight: .heavy).width(.expanded))
                    .foregroundStyle(PieceKind.lift.color)
                Text(exercise.load(of: set, reps: lifting.reps(of: set))).font(.headline)
                if room == .all, let gym = lifting.lift?.start.gym,
                    let loading = exercise.plan.exercise.loading(set.weight, in: gym)
                {
                    Text(loading).font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("That's all of it").font(.system(.title3, weight: .heavy).width(.expanded))
            }
            Spacer(minLength: 0)
            LastSetLine(lifting: lifting)
            Button(lifting.current == nil ? "Finish" : "Next") { lifting.goNow() }
                .buttonStyle(
                    MainButton(
                        fill: AnyShapeStyle(PieceKind.lift.color), ink: PieceKind.lift.ink,
                        minHeight: room == .noExtraSet ? 44 : 50)
                )
                .handGestureShortcut(.primaryAction)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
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
                }
                if let start = lifting.restStart { RestClock(start: start, seconds: lifting.restSeconds) }
                Text(weight.map(exercise.plan.exercise.words) ?? "No weight yet")
                    .font(.system(size: 34, weight: .medium).width(.expanded).monospacedDigit())
                Text(exercise.reps(lifting.reps(of: set))).font(.headline).fontWeight(.medium)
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

/// 40 mm
@MainActor private let isSmallWatch = WKInterfaceDevice.current().screenBounds.height < 205
/// The clock has the right half of it.
@MainActor private let liftToolbarHeight = isSmallWatch ? 38.0 : 42.0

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
