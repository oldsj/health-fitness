import AppLogic
import Core
import Design
import Store
import SwiftUI

/// One vertical list of pages, turned with the Crown. It always opens on the pick.
struct Root: View {
    @Bindable var model: WatchModel
    @State private var page = PageName.today
    @State private var isWrong = false
    @State private var isSore = false
    @State private var wasAway = true
    @Environment(\.scenePhase) private var phase

    private enum PageName: Hashable { case today, steps, feel, spots, change, week }

    private static func why(_ error: StoreError?) -> String {
        switch error {
        case .fromNewerApp: "Update the app on your watch."
        case .noSpace: "The watch is full. Free up some space and try again. Nothing was deleted."
        default: "Nothing was deleted. Try again, or restart the watch."
        }
    }

    var body: some View {
        NavigationStack {
            switch model.phase {
            case .opening: Color.black
            // The recorder goes on without our data, so Pause and End have to stay, and "Keep it?" after them.
            case .failed where showsRun && !model.isEmergency:
                RunScreens(recorder: model.recorder, isWrong: $isWrong)
            case .failed(let error):
                Message(title: "Can't open your data", text: Self.why(error)) {
                    Button("Try again") { Task { await model.refresh() } }.buttonStyle(.main)
                }
            case .ready:
                if model.isEmergency {
                    NoTraining()
                } else if showsRun {
                    RunScreens(recorder: model.recorder, isWrong: $isWrong)
                } else if model.isPossibleClot, model.lifting.lift?.state == .live {
                    PossibleClot { isWrong = true }
                } else if model.lifting.isOn {
                    LiftScreens(lifting: model.lifting, isWrong: $isWrong, isSore: $isSore)
                } else if model.explainsRun {
                    BeforeFirstRun(goOn: model.goOn, notNow: model.notNow)
                } else if let known = model.known {
                    pages(known)
                } else {
                    noPlan
                }
            }
        }
        .environment(model)
        .fullScreenCover(isPresented: $isWrong) { FeelsWrong(isSore: $isSore).environment(model) }
        .showsProblem(of: model)
        .alert("A run can't be read", isPresented: .constant(model.recorder.hasUnreadRun)) {
            Button("OK") { model.recorder.noted() }
        } message: {
            Text("Nothing was deleted. A newer version of the app may open it.")
        }
        .onChange(of: phase, initial: true) {
            model.isOnScreen = phase == .active
            if phase == .background { wasAway = true }
            guard phase == .active else { return }
            if wasAway { (page, wasAway) = (.today, false) }
            Task { await model.refresh() }
        }
        .onChange(of: model.phoneTaps) { if canLeavePage { page = .today } }
    }

    /// Pages where nothing is half answered. The others stay as they are.
    private var canLeavePage: Bool { [.steps, .feel, .week].contains(page) && !isWrong }

    /// A lift can come from the phone during a run. A question about an older run can wait.
    private var showsRun: Bool { model.isRunning || (model.recorder.isOn && !model.lifting.isOn) }

    private func pages(_ known: Known) -> some View {
        TabView(selection: $page) {
            Group {
                if model.isOutOnRun {
                    outOnRun
                } else if let pick = model.pick {
                    PickPage(known: known, pick: pick)
                } else if let own = model.own {
                    OwnPage(known: known, own: own)
                } else {
                    Message(
                        title: "Waiting for your phone",
                        text: "It has news about a sore spot. Nothing starts here until that is in."
                    ) {}
                }
            }
            .tag(PageName.today)
            if let run = model.pick?.pick, run.run?.blocks.isEmpty == false, model.pick?.isDone == false {
                StepsPage(workout: run, unit: model.unit).tag(PageName.steps)
            } else if let lift = model.lifting.next {
                LiftPlanPage(today: lift) { model.lifting.choose($0) }.tag(PageName.steps)
            }
            FeelPage { isWrong = true }.tag(PageName.feel)
            SpotsPage(known: known).tag(PageName.spots)
            if let pick = model.pick, !pick.isDone || pick.hasMore {
                ChangePage(known: known, pick: pick) { (page, model.startsNow) = (.today, $0) }
                    .tag(PageName.change)
            }
            if let pick = model.pick, !known.hasPossibleClot {
                let days = known.cells(pick).map { cell in
                    var day = DayPiece(cell)
                    if day.state == .today, day.kind == .lift, let lift = model.lifting.next?.lift {
                        day.sets = lift.plan.workSets
                    }
                    return day
                }
                WeekPage(week: WeekPiece(days: days)).tag(PageName.week)
            }
        }
        .tabViewStyle(.verticalPage)
    }

    private var noPlan: some View {
        Message(
            title: "No plan yet",
            text: model.isTooOld
                ? "Your phone has a newer version. Update the app on your watch."
                : "Open this app on your phone and tap Use Apple Health."
        ) {
            Button("Something feels wrong") { isWrong = true }.buttonStyle(.quiet).padding(.top, 8)
        }
    }

    /// This app only waits, in case something hurts.
    private var outOnRun: some View {
        Message(title: "Out on your run", text: model.starter.whileRunning) {
            Button("Something feels wrong") { isWrong = true }.buttonStyle(.main)
            Button("Show today's run") { model.isBack = true }.buttonStyle(.quiet)
        }
    }
}

/// Last in the Crown order so that the workout controls stay where they were.
struct WeekPage: View {
    let week: WeekPiece

    var body: some View {
        FlatWeek(week)
            .padding(.horizontal, 4)
            .navigationTitle("This week")
            .toolbarTitleDisplayMode(.inline)
    }
}

extension Known {
    /// When the phone was last heard from, if that is long ago.
    var lastUpdate: String? {
        if age > config.plan.derivedMaxDays { return "Open the app on your phone." }
        guard age >= config.plan.derivedOKDays else { return nil }
        return "Last update \(Weekday(rawValue: today.adding(days: -age).weekday)!.name)"
    }
}

/// Today's pick.
private struct PickPage: View {
    let known: Known
    let pick: Recommendation
    @State private var isStarting = false
    /// Before the first lift: what the screen said when it was tapped.
    @State private var asking: WatchModel.LiftOnScreen?
    @State private var checking: SpotCheck?
    /// What was on screen before the workout was saved, until its piece is in.
    @State private var landing: DayPiece?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isIn = false
    @Environment(WatchModel.self) private var model

    private var today: DayPiece {
        var today =
            known.cells(pick).first { $0.day == known.today }.map(DayPiece.init)
            ?? DayPiece(Weekday(rawValue: known.today.weekday)!, .rest, state: .done)
        // What this lift has.
        if today.state == .today, today.kind == .lift, let lift = model.lifting.next?.lift {
            today.sets = lift.plan.workSets
        }
        return today
    }
    private var kind: WorkoutKind { pick.pick.kind }
    private var isRun: Bool { kind.isRun && !pick.isDone }

    var body: some View {
        if known.hasPossibleClot { possibleClot } else { page }
    }

    /// Without the piece, so that the number to call is on the first screen. Nothing starts here.
    private var possibleClot: some View {
        Message(title: "No training", text: PainStatus.possibleClot, style: .stop) {
            if let check { Button(check.name, action: check.action).buttonStyle(.quiet) }
        }
        .navigationTitle(today.weekday.short)
        .toolbarTitleDisplayMode(.inline)
        .sheet(item: $checking) { CheckIn(spot: $0.spot, ask: $0.ask).environment(model) }
    }

    private var page: some View {
        TodayScreen(
            day: landing ?? today, notes: notes, reason: pick.reason.text, last: known.lastUpdate,
            isSaved: landing != nil, isIn: isIn, next: next,
            start: onStart.map { start in { start(false) } },
            startIndoors: isRun ? onStart.map { start in { start(true) } } : nil, check: check,
            others: others, whyNot: whyNot
        )
        .disabled(isStarting)
        .sheet(item: $checking) { CheckIn(spot: $0.spot, ask: $0.ask).environment(model) }
        .sheet(
            isPresented: Binding(
                get: { asking != nil },
                set: {
                    // Closed without an answer. After OK it is `nil` already.
                    guard !$0, asking != nil else { return }
                    asking = nil
                    model.takeBackTap()
                })
        ) {
            LiftAccess(lifting: model.lifting) {
                guard let shown = asking else { return }
                asking = nil
                model.startLift(shown)
            }
        }
        .onChange(of: model.startsNow, initial: true) {
            guard let shown = model.startsNow, model.isStillToday(shown) else { return }
            onStart?(false)
        }
        .onChange(of: today) { before, now in
            guard !reduceMotion, landing == nil, before.id == now.id, before.state == .today,
                now.state == .done,
                now.kind != .rest
            else { return }
            landing = before
            withAnimation(.pieceDrop) {
                isIn = true
            } completion: {
                (landing, isIn) = (nil, false)
            }
        }
    }

    /// Nil for a workout that doesn't start here.
    private var onStart: ((_ isIndoor: Bool) -> Void)? {
        if let lift = model.lifting.next {
            guard lift.canStart else { return nil }
            return { _ in startLift() }
        }
        guard isRun, !model.couldNotStart else { return nil }
        return start
    }

    private func start(isIndoor: Bool) {
        isStarting = true
        let shown = model.runOnScreen
        Task {
            await model.start(shown, isIndoor: isIndoor)
            isStarting = false
        }
    }

    private func startLift() {
        isStarting = true
        let shown = model.liftOnScreen
        Task {
            if await model.lifting.hasToAsk() { asking = shown } else { model.startLift(shown) }
            isStarting = false
        }
    }

    /// Run and Lift, without the one that is the pick. One tap makes it today's workout and starts it.
    private var others: [TodayScreen.Other] {
        var result: [TodayScreen.Other] = []
        if let run = model.others.run {
            let workout = run.option.workout
            result.append(
                other(
                    "Run", run, [run.option.name, run.option.line(model.unit, on: known.today)],
                    // As far as the user likes, but how far is best today.
                    (workout.isFree ? Array(workout.how(model.unit).dropFirst()) : [])
                        + [
                            workout.run?.isRunWalk == true ? "With walking breaks" : nil,
                            workout.run?.noHills == true ? "No hills" : nil,
                            workout.maxHeartRate.map { "Heart rate under \($0)" }, run.toMind,
                        ].compactMap(\.self)
                ) { start(isIndoor: false) })
        }
        if let lift = model.others.lift, let next = lift.lift {
            result.append(
                other(
                    "Lift", lift, (lift.option.workout.isLight ? [lift.option.name] : []) + [next.summary],
                    next.notes + [next.safetyBars].compactMap(\.self), startLift))
        }
        return result
    }

    private func other(
        _ name: String, _ other: OtherStart, _ line: [String], _ notes: [String],
        _ start: @escaping () -> Void
    ) -> TodayScreen.Other {
        let isShown = pick.safety ?? []
        return TodayScreen.Other(
            id: other.option.note == nil ? name : "\(name) anyway", line: line.joined(separator: ", "),
            against: other.option.note?.text, notes: other.safety.filter { !isShown.contains($0) } + notes
        ) {
            if model.choose(other) { start() }
        }
    }

    private var whyNot: [String] {
        // The reason of a day that isn't done is on the screen already.
        model.others.whyNot.filter { pick.isDone || $0 != pick.reason.text }
            + (model.others.needsWorkouts ? ["To lift, add your workouts on your phone."] : [])
    }

    private var notes: [String] {
        // What is there on top after a lift, or on a day of rest. Nobody has to do it.
        let offer =
            known.config.plan.level != .aggressive
            ? nil : pick.optional.map { "If you like: \($0.asExtra), \($0.length(model.unit))" }
        let changed = model.hasChanged ? "Today has changed. Look again before you start." : nil
        if pick.isDone {
            guard let run = known.history.runs.last, run.day == known.today, run.km > 0 else {
                return [offer, changed].compactMap(\.self)
            }
            return [changed].compactMap(\.self) + [
                "\(model.unit.text(km: run.km)) in \(Int(run.minutes.rounded())) min"
            ]
        }
        var lines: [String] = []
        switch kind {
        case .rest:
            let next = pick.tomorrow.main
            lines = [
                "Tomorrow: "
                    + [next.name.lowercased(), next.length(model.unit)].filter { !$0.isEmpty }
                    .joined(separator: ", ")
            ]
        case .lift where model.lifting.next != nil:
            lines =
                model.lifting.next.map { [$0.summary] + $0.notes + [$0.safetyBars].compactMap(\.self) } ?? []
        case .lift, .ride, .walk: lines = pick.pick.how(model.unit)
        // The steps are on the next page, unless there are none or the user has to start the run by hand.
        default: lines = model.couldNotStart || pick.pick.isFree ? pick.pick.how(model.unit) : []
        }
        if let missed = pick.missedDay, missed.isOpen, missed.restDay == known.today, kind != .rest {
            lines.insert(missed.words(on: known.today), at: 0)
        }
        if let second = pick.second {
            lines.append("Then: \(second.workout.name.lowercased()), \(second.workout.length(model.unit))")
        }
        if let offer { lines.append(offer) }
        // From race week on. On the day itself the pick says it.
        if let goal = pick.goal, (1...7).contains(goal.daysLeft) { lines.append(goal.countdown) }
        if let changed { lines.append(changed) }
        return (pick.safety ?? []) + lines
    }

    private var next: [String] {
        let start: String? =
            switch kind {
            case .rest: nil
            case .lift: model.lifting.next == nil ? "Add your workouts on your phone" : nil
            case .ride, .walk: "Start it in Workout"
            default: model.couldNotStart ? model.starter.byHand : nil
            }
        let isWaiting = pick.facts.recovery?.status == .waiting
        return [start, isWaiting ? "Waiting for last night's sleep" : nil].compactMap(\.self)
    }

    private var check: (name: String, action: () -> Void)? {
        known.spotToAskAbout(now: .now).map { spot, ask in
            (
                ask.moment == .afterSession ? "Check your \(spot.name)" : "How is your \(spot.name)?",
                { checking = SpotCheck(spot: spot, ask: ask) }
            )
        }
    }
}

/// Each part of the run. Repeats are one block.
private struct StepsPage: View {
    let workout: Core::Workout
    let unit: WeekSettings.DistanceUnit

    var body: some View {
        List {
            ForEach(Array((workout.run?.blocks ?? []).enumerated()), id: \.offset) { _, block in
                Section {
                    ForEach(Array(block.steps.enumerated()), id: \.offset) { _, step in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(length(step)).font(.headline)
                            if let how = how(step) { Text(how).font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                } header: {
                    if block.repeats > 1 { Text("\(block.repeats) times") }
                }
            }
            if workout.run?.noHills == true { Text("No hills") }
        }
        .navigationTitle("Steps")
    }

    private func length(_ step: RunDetails.Step) -> String {
        let how =
            switch step.kind {
            case .run: workout.kind == .race ? "" : "run"
            case .hard: step.role == .quick ? "quick" : "hard"
            case .easy: "easy"
            case .walk: "walk"
            }
        let length =
            switch step.length {
            case .km(let km): workout.kind == .race ? unit.text(km: km) : unit.planned(km: km)
            case .seconds(let seconds):
                seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds) sec"
            case .tap: "Until you tap,"
            }
        return "\(length) \(how)"
    }

    private func how(_ step: RunDetails.Step) -> String? {
        switch step.kind {
        case .walk: nil
        // The effort of a long run isn't that of its quick parts.
        case .hard where step.role == .quick: "Fast and relaxed"
        case .hard: workout.run.map { "Effort \($0.effort) of 10" }
        case .run, .easy: workout.maxHeartRate.map { "Heart rate under \($0)" } ?? "Easy enough to talk"
        }
    }
}

/// Fine, Tired or Sick, and below them the way to report what is wrong, all without scrolling. Sick stays on
/// until the user says that it has passed.
private struct FeelPage: View {
    let onWrong: () -> Void
    @Environment(WatchModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                if model.known?.wellbeing.isIll == true {
                    Text("You said you're sick. No training until it has passed.").font(.footnote)
                    if ill.isEmpty {
                        // The report is still on its way, and only the day says so.
                        Text("You said this on your phone. Say there when it has passed.").font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Button("It has passed") { model.saysNotIll() }.buttonStyle(QuietButton(minHeight: 44))
                    }
                } else {
                    HStack(spacing: 6) {
                        feel("Fine", .fine)
                        feel("Tired", .tired)
                    }
                    feel("Sick", .ill)
                }
                Button("Something feels wrong", action: onWrong).buttonStyle(QuietButton(minHeight: 44))
            }
            .multilineTextAlignment(.center)
            .scenePadding(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle("How do you feel?")
        .toolbarTitleDisplayMode(.inline)
    }

    private func feel(_ name: String, _ feel: DayFeel.Feel) -> some View {
        let isChosen = model.known?.wellbeing.feel?.rawValue == feel.rawValue
        return Button {
            model.save { try $0.saveFeel(feel, on: Day(model.day)) }
        } label: {
            HStack(spacing: 4) {
                if isChosen { Image(systemName: "checkmark").font(.footnote.bold()) }
                // One word, beside the check mark too: it gets smaller before it breaks.
                Text(name).lineLimit(1).minimumScaleFactor(0.5)
            }
        }
        .buttonStyle(QuietButton(minHeight: 44, sides: 4))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var ill: [OpenReport] { model.reports.filter { $0.what == .ill } }

}
