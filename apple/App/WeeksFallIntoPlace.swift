import AppLogic
import Core
import Design
import SwiftUI

/// The past as it comes in: each week snaps together, the newest first, and then this week with today's workout and
/// its reason. After that Today opens. Once the past is in, a tap goes there at once. Meanwhile another source can be
/// added, and then Today waits for the tap.
///
/// It is only a picture, and holds nothing up. Only whole weeks are in it, because a day that nobody knows isn't a
/// day of rest. Without one, it says what it has found so far, and Today says what is missing.
///
/// The app counts as set up from the moment that the past is in, so none of this comes back after a launch.
struct WeeksFallIntoPlace: View {
    let goOn: () -> Void
    /// How many weeks are on screen. They come one after the other, also when they are all in at once.
    @State private var shown = 0
    /// Set once "This week" is on screen.
    @State private var thisWeek: ThisWeek.Content?
    /// The past takes longer than a moment, or has no whole week.
    @State private var isLooking = false
    @State private var isAdding = false
    /// The user opened that page, so nothing goes on without them.
    @State private var staysHere = false
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl
    @Environment(\.dynamicTypeSize) private var size

    /// Very large text needs the room.
    private var most: Int { size.isAccessibilitySize ? 2 : 4 }
    private var weeks: [PastWeek] { model.known.pastWeeks(most, readBackTo: model.arrivedFrom) }
    private var isIn: Bool { model.local.isSetUp }

    var body: some View {
        Group {
            if let problem = model.openingProblem, !isIn {
                Stuck(
                    title: "This can't be saved right now.", text: problem, onward: "Go on anyway",
                    again: model.finishOpening
                ) {
                    model.skipOpening()
                    goOn()
                }
            } else if model.couldNotRead, !isIn {
                Stuck(title: "Apple Health can't be read right now.") {
                    Task { await model.readHealth(asking: true) }
                } goOn: {
                    model.finishOpening()
                    if isIn { goOn() }
                }
            } else if model.isStalled, !isIn {
                Stuck(title: "Apple Health is taking long.", text: "The app keeps reading.") {
                    model.finishOpening()
                    if isIn { goOn() }
                }
            } else {
                // Also while there is nothing in it yet.
                ZStack { picture }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                    .onTapGesture { if isIn { goOn() } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(sentence)
                    .accessibilityAddTraits(isIn ? .isButton : [])
                    .accessibilityHint(isIn ? "Opens Today" : "")
                    .accessibilityAction { if isIn { goOn() } }
            }
        }
        .safeAreaInset(edge: .bottom) { ways }
        .sheet(isPresented: $isAdding, onDismiss: { model.isAddingSource = false }) { AddSources() }
        // Everything in it is on Today too, in any size.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onChange(of: model.isPastIn, initial: true) { if model.isPastIn { model.finishOpening() } }
        .task { await play() }
    }

    /// Something went wrong or takes long, and that has its own way on.
    private var isStuck: Bool {
        !isIn && (model.openingProblem != nil || model.couldNotRead || model.isStalled)
    }

    private var ways: some View {
        VStack(spacing: 4) {
            if !isStuck {
                // As high from the start, so that nothing moves when it can be used.
                if isIn {
                    Button("Go to Today", action: goOn).buttonStyle(.main)
                } else {
                    // Not a gray button: this has to be easy to read.
                    Text("Reading your last weeks…")
                        .font(.headline)
                        .foregroundStyle(.quietText)
                        .multilineTextAlignment(.center)
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
            }
            Button("Add another source") { (isAdding, staysHere, model.isAddingSource) = (true, true, true) }
                .frame(minHeight: 44)
        }
        // The largest text would leave no room for the weeks.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .background(.paper)
    }

    @ViewBuilder private var picture: some View {
        if let thisWeek {
            ThisWeek(content: thisWeek).transition(.opacity)
        } else if shown > 0 {
            PastWeeks(weeks: Array(weeks.prefix(shown)), most: most).transition(.opacity)
        } else if isLooking {
            Looking()
        }
    }

    /// The times are those of docs/mockups/opening: a week every 0.65 seconds, and as long as it takes to read.
    private func play() async {
        let start = ContinuousClock.now
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        while !Task.isCancelled {
            if shown < weeks.count {
                shown = reduceMotion ? weeks.count : shown + 1
                await pause(reduceMotion ? 0.1 : 0.65)
            } else if isIn {
                break
            } else {
                await pause(0.06)
                isLooking = isLooking || start.duration(to: .now) > .seconds(0.6)
            }
        }
        isLooking = shown == 0
        await pause(shown == 0 ? 1.4 : reduceMotion ? 1 : 0.45)
        // Last night can change what today is, so what is here stays until it counts. It isn't worth a long wait.
        for _ in 0..<30 where model.isReadingNights { await pause(0.1) }
        if model.hasWeekToShow, !Task.isCancelled {
            withAnimation(.easeOut(duration: 0.2)) { thisWeek = ThisWeek.Content(model) }
            // These need their own time, so the tap goes on.
            if hasVoiceOver || hasSwitchControl || UIAccessibility.isAssistiveTouchRunning { return }
            await pause(3.2)
        }
        if !Task.isCancelled, !staysHere { goOn() }
    }

    /// What VoiceOver says, one sentence at a time.
    private var sentence: String {
        guard let thisWeek else { return "Your newest weeks are coming in from Apple Health." }
        let today = [thisWeek.name.lowercased(), thisWeek.length].compactMap(\.self)
        return "Your weeks are in, and today is \(today.joined(separator: ", "))."
    }
}

/// While there is no whole week to show: what is here so far.
private struct Looking: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "heart.fill").font(.system(size: 44)).padding(.bottom, 10)
            Text("Looking in Apple Health")
                .font(.system(.title2, weight: .heavy).width(.expanded))
                .foregroundStyle(.mainText)
            ForEach(found, id: \.self) { Text($0).font(.body.weight(.medium)).foregroundStyle(.quietText) }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 22)
        .transition(.opacity)
    }

    private var found: [String] {
        let days = model.known.waitForPlan.map { $0.needed - $0.left } ?? 0
        let nights = model.past?.nights ?? 0
        return [
            nights > 0 ? "\(counted(nights, "night")) of sleep" : nil,
            days > 0 ? "\(counted(days, "day")) of history" : nil,
        ].compactMap(\.self)
    }
}

/// What went wrong, with a way to try again and one to go on.
private struct Stuck: View {
    let title: String
    var text: String?
    var onward = "Go on without it"
    /// `nil` while the last try is still going on.
    var again: (() -> Void)?
    let goOn: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            Spacer()
            Text(title).font(.title3.weight(.semibold))
            if let text { Text(text).foregroundStyle(.quietText) }
            Spacer()
            if let again {
                Button("Try again", action: again).buttonStyle(.main)
                Button(onward, action: goOn).frame(minHeight: 44)
            } else {
                Button(onward, action: goOn).buttonStyle(.main)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
    }
}

/// A title with a word on its right, if there is room for it.
private struct PictureTitle: View {
    let title: String
    let note: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                words
                Spacer(minLength: 12)
                Text(note).font(.body.weight(.medium)).foregroundStyle(.quietText)
            }
            words
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var words: some View {
        Text(title)
            .font(.system(.title, weight: .heavy).width(.expanded))
            .tracking(-0.6)
            .foregroundStyle(.mainText)
    }
}

// MARK: The past

private struct PastWeeks: View {
    let weeks: [PastWeek]
    /// The rows that there is room for, so that nothing moves when another one comes in.
    let most: Int

    var body: some View {
        VStack(spacing: 0) {
            PictureTitle(title: "Your weeks", note: "Apple Health").padding(.bottom, 14)
            ForEach(0..<most, id: \.self) { index in
                Group {
                    if index < weeks.count {
                        WeekRow(week: weeks[index], ago: index + 1)
                    } else {
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 84, maxHeight: 142, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(.quietFill).frame(height: 1.5) }
            }
            Text("Bringing in your newest weeks first")
                .font(.subheadline)
                .foregroundStyle(.quietText)
                .multilineTextAlignment(.center)
                .padding(.vertical, 14)
                .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 22)
        .padding(.top, 14)
    }
}

/// "Last week", "3 runs · 2 lifts · 14 mi" beside its seven pieces.
private struct WeekRow: View {
    let week: PastWeek
    let ago: Int
    @State private var isIn = false
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 20) {
            ComingWeek(week.piece, isIn: isIn || reduceMotion, isSmall: true).frame(width: 113)
            VStack(alignment: .leading, spacing: 3) {
                Text(ago == 1 ? "Last week" : "\(ago) weeks ago").font(.title3.weight(.semibold))
                Text(words).foregroundStyle(.quietText)
            }
            .modifier(Reveal(isIn: isIn, delay: 0.19))
        }
        .onAppear { withAnimation(reduceMotion ? nil : .weekSnap) { isIn = true } }
    }

    private var words: String {
        let counts = HealthWorkout.Kind.allCases.filter { week.count($0) > 0 }
            .map { counted(week.count($0), $0.name) }
        guard !counts.isEmpty else { return "No workouts" }
        let unit = (model.week ?? WeekSettings(locale: .current)).distanceUnit
        return (counts + (week.km > 0 ? [unit.text(km: week.km)] : [])).joined(separator: " · ")
    }
}

extension PastWeek {
    /// Only whole weeks are here, so an empty day is one without a workout. A walk doesn't hide a workout.
    fileprivate var piece: WeekPiece {
        WeekPiece(
            days: zip(Weekday.allCases, days).map { day, done in
                DayPiece(
                    day,
                    (done.first { $0 != .walk && $0 != .other } ?? done.first { $0 == .walk })?.piece
                        ?? .rest, state: .done)
            })
    }
}

extension HealthWorkout.Kind {
    /// Which kind of run it was isn't known.
    fileprivate var piece: PieceKind {
        switch self {
        case .run: .easyRun
        case .ride: .ride
        case .walk: .walk
        case .lift: .lift
        case .other: .rest
        }
    }
}

// MARK: This week

private struct ThisWeek: View {
    /// Today as it was when this came on screen. What comes in later is on Today, and doesn't change it under the
    /// user's eyes.
    struct Content {
        let week: WeekPiece
        let weekday: String
        /// As its piece in the week, which after a workout is what was done.
        let name: String
        /// "4 mi" or "45 min"
        let length: String?
        let reason: String?
        let isReadingNights: Bool

        @MainActor init(_ model: AppModel) {
            let pick: Recommendation = model.pick
            let today = Weekday(rawValue: model.known.today.weekday)!
            week = model.picture()
            weekday = today.name
            name = week.days.first { $0.weekday == today }?.name ?? pick.pick.name
            let unit = model.week?.distanceUnit ?? .km
            length =
                pick.isDone
                ? "Done"
                : pick.pick.run.map { unit.planned(km: $0.km) }
                    ?? (pick.pick.kind == .lift ? nil : pick.pick.minutes.map { "\($0) min" })
            reason = pick.isDone ? nil : pick.reason.text
            isReadingNights = model.isReadingNights
        }
    }

    let content: Content
    @State private var isIn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PictureTitle(title: "This week", note: content.weekday)
            ComingWeek(content.week, isIn: isIn || reduceMotion)
                .frame(maxWidth: 330, minHeight: 110)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .layoutPriority(-1)
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        name
                        Spacer(minLength: 12)
                        length
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        name
                        length
                    }
                }
                if let reason = content.reason {
                    Text(reason)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.mainText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // A poor night can still change it.
                if content.isReadingNights {
                    Text("Your last nights are still coming in").foregroundStyle(.quietText)
                }
            }
            .modifier(Reveal(isIn: isIn, delay: 0))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 20)
        .onAppear { withAnimation(reduceMotion ? nil : .weekSnap) { isIn = true } }
    }

    private var name: some View {
        Text(content.name)
            .font(.system(.largeTitle, weight: .heavy).width(.expanded))
            .tracking(-0.8)
    }

    @ViewBuilder private var length: some View {
        if let length = content.length {
            Text(length).font(.system(.title, weight: .bold).width(.expanded)).tracking(-0.8)
        }
    }
}

/// Words that come up beside a week as it snaps together.
private struct Reveal: ViewModifier {
    let isIn: Bool
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isIn || reduceMotion ? 1 : 0)
            .offset(y: isIn || reduceMotion ? 0 : 9)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.34).delay(delay), value: isIn)
    }
}
