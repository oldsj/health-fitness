import AppLogic
import Core
import Design
import Store
import SwiftUI

/// The Today tab: the pick and why, and below it what the user tells the app and what went into it.
struct TodayPage: View {
    @State private var sheet: Sheet?
    @State private var copy: CopyFile?
    /// What was on screen before the workout was saved, until its piece is in.
    @State private var landing: Shown?
    @State private var isIn = false
    @State private var selected: Weekday?
    // The link moves between columns when the width changes. Its destination stays here.
    @State private var showingLift = false
    private var wide: Bool { width == .regular && !size.isAccessibilitySize }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.horizontalSizeClass) private var width

    private enum Sheet: Identifiable {
        case feel, wrong, openSpot, change, moreHealth
        case checkIn(Known.Spot)
        case visit(Known.Spot)

        var id: String {
            switch self {
            case .feel: "feel"
            case .wrong: "wrong"
            case .openSpot: "openSpot"
            case .change: "change"
            case .moreHealth: "moreHealth"
            case .checkIn(let spot): spot.id.text
            case .visit(let spot): "visit \(spot.id.text)"
            }
        }
    }

    private struct Shown: Equatable {
        var day: LocalDate
        var week: WeekPiece
        var how: [String]
        var reason: String?
        var next: String?
        var missed: MissedDay?
        var sets: NextLift?
        var start: StartToday?
    }

    private var known: Known { model.known }
    private var pick: Recommendation { model.pick }
    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }
    private var isRest: Bool { pick.pick.kind == .rest && !pick.isDone }

    var body: some View {
        NavigationStack {
            Group {
                if !known.wellbeing.emergencies.isEmpty {
                    NoTraining()
                } else if model.isCatchingUp, !known.waitsForServer {
                    catchingUp
                } else if !known.hasPlan {
                    waiting
                } else {
                    today
                }
            }
            .navigationDestination(isPresented: $showingLift) { LiftDay() }
            #if DEBUG
                .navigationDestination(for: SuggestionRow.Destination.self) { _ in
                    SuggestionPage(source: model.suggestions, unit: unit)
                }
            #endif
            .navigationTitle(known.hasPlan ? "" : known.today.text())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                NavigationLink {
                    SettingsScreen()
                } label: {
                    Label("Settings", systemImage: "ellipsis")
                }
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .feel: FeelSheet { self.sheet = .wrong }
            case .wrong: FeelsWrongScreen()
            case .openSpot: OpenSpotScreen()
            case .change:
                ChangeToday {
                    self.sheet = .visit($0)
                } onDescribe: {
                    self.sheet = .openSpot
                }
            case .moreHealth: MoreHealth()
            case .checkIn(let spot): CheckInScreen(spot: spot, asks: spot.asks(known, now: .now))
            case .visit(let spot): VisitScreen(spot: spot, correcting: nil)
            }
        }
        .copyExporter($copy)
        .onChange(of: model.offersMore, initial: true) {
            if model.offersMore, sheet == nil { sheet = .moreHealth }
        }
    }

    /// No pick yet. What the user says and what they were told about a sore spot don't wait for it.
    private var catchingUp: some View {
        ScrollView {
            VStack(spacing: 24) {
                ProgressView("Reading your last workouts…").frame(minHeight: 160)
                possibleClot
                rows
            }
            .padding(.horizontal, 22)
        }
        .safeAreaInset(edge: .bottom) { feel }
    }

    /// A new phone suggests nothing before it has what the server has, because a stop can be among it.
    @ViewBuilder private var waitingForServer: some View {
        if let server = model.server {
            VStack(spacing: 10) {
                Text("Getting sore spots and lifts from your server").font(.headline)
                Text(
                    """
                    Today's workout comes after that, because a sore spot can rule one out. To go on without them, \
                    tap Stop sending in Settings.
                    """
                )
                .foregroundStyle(.quietText)
                Button(server.isSending ? "Getting them…" : "Try again") { Task { await server.send() } }
                    .buttonStyle(.quiet)
                    .disabled(server.isSending)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
    }

    /// A phone that has had the app for a day goes on with what it knows, and today is made again when the rest is here.
    @ViewBuilder private var stillGetting: some View {
        if model.server?.link?.isGettingRest == true, !known.waitsForServer {
            Text("Still getting sore spots and lifts from your server. Today can still change.")
                .font(.subheadline)
                .foregroundStyle(.quietText)
                .multilineTextAlignment(.center)
        }
    }

    /// No pick, because there is too little to go by. Everything else is here.
    private var waiting: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                possibleClot
                SafetyLines(model.own.safety)
                if known.wellbeing.isEasyOnly { OnlyEasy() }
                if isAboutSoreSpots { rows }
                stillGetting
                if known.waitsForServer { waitingForServer }
                todaysRuns
                if known.needsWeek {
                    WeekWanted()
                } else if !known.hasPossibleClot {
                    RecordYourOwn(isWaiting: known.waitsForServer)
                }
                VStack(spacing: 10) {
                    if !isAboutSoreSpots { rows }
                    if known.hasPossibleClot {
                        // The line above says why.
                        fact("No training today", nil)
                    } else if model.runs {
                        fact(
                            model.own.race != nil
                                ? "Race day"
                                : model.own.run == nil
                                    ? "No run today"
                                    : model.own.runAdvice == nil ? "Record a run" : "If you run all the same",
                            mostToRun)
                    }
                    if let nextLift = model.nextLift {
                        LiftCard(next: nextLift, advice: model.own.liftAdvice?.text)
                        if let phone = model.phoneLift { StartLift(phone: phone) }
                    } else if model.lifts, !known.hasPossibleClot {
                        fact(
                            "Record a lift",
                            model.own.liftNote?.text
                                ?? "Add your workouts under Lift, to log them here or on your watch.")
                    }
                    questions
                    // What it says about starting a race isn't a plan.
                    if known.beforeRace != nil { GoalRows() }
                    nightsQuestion
                    ForEach(known.spots.filter { $0.status.state == .worse }) { GettingWorse(spot: $0) }
                }
                if !known.needsWeek, !known.waitsForServer { WaitingForHistory() }
                group("What is here so far") { soFar }
                testDays
            }
            .padding(.horizontal, 22)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .background(.paper)
        .safeAreaInset(edge: .bottom) { feel }
    }

    /// With a pick its reason says it.
    @ViewBuilder private var possibleClot: some View {
        if known.hasPossibleClot { Text(PainStatus.possibleClot).font(.headline).foregroundStyle(.stop) }
    }

    /// A stop, a check-in or a new sore spot is among the rows. That comes before anything else.
    private var isAboutSoreSpots: Bool {
        known.hasNewSoreSpot
            || known.spots.contains { $0.status.state == .stop || $0.status.needsCheckIn }
    }

    /// "3 km, easy only. Start it on your watch, in this app."
    private var mostToRun: String {
        guard model.own.race != nil || model.own.run != nil else { return model.mostToRun }
        return [
            model.own.runAdvice?.text,
            ([(model.own.run == nil ? "" : "Up to ") + model.mostToRun] + (model.own.run?.words ?? [])
                + (model.own.race?.run?.noHills == true ? ["no hills"] : [])).joined(separator: ", ") + ".",
            model.own.runNote?.text,
            model.hasWatch
                ? "Start it on your watch, in this app."
                : "Start it in the Workout app. It shows up here by itself.",
        ].compactMap(\.self).joined(separator: " ")
    }

    private var today: some View {
        let (week, weekday) = (model.picture(), Weekday(rawValue: known.today.weekday)!)
        let now = Shown(
            day: known.today, week: week, how: how(pick.pick) + night,
            // A possible blood clot also says it after today's workout.
            reason: week.hasReason(on: weekday) || known.hasPossibleClot ? pick.reason.text : nil, next: next,
            missed: pick.missedDay, sets: model.liftGoingOn == nil ? lift : nil, start: model.startsToday)
        let shown = landing ?? now
        return VStack(spacing: 0) {
            ScrollViewReader { page in
                ScrollView {
                    TrainingColumns {
                        VStack(spacing: 10) {
                            TodayScreen(
                                week: shown.week, today: weekday, how: shown.how, rest: rest,
                                reason: shown.reason, next: shown.next, isIn: isIn,
                                select: { selected = $0.weekday }
                            ) {
                                SafetyLines(pick.safety)
                                stillGetting
                                if let start = shown.start {
                                    // Until the piece is in, nothing moves, but nothing starts either.
                                    StartWorkout(workout: start).allowsHitTesting(landing == nil)
                                        .padding(.top, 6)
                                }
                                if !wide || shown.sets == nil {
                                    LiftLink(landing: landing?.week.today?.kind == .lift) {
                                        showingLift = true
                                    }
                                }
                                if !wide, let sets = shown.sets {
                                    LiftLines(next: sets).padding(.bottom, 10)
                                }
                                if let missed = shown.missed { missedDay(missed) }
                                if (pick.isDone || isRest) && landing == nil {
                                    tomorrow
                                }
                                #if DEBUG
                                    if TestData.isInvented, landing == nil {
                                        SuggestionRow(suggestion: model.suggestions.suggestion)
                                    }
                                #endif
                            }
                            weekLinks
                            checkIn
                        }
                        .id("day")
                    } second: {
                        VStack(alignment: .leading, spacing: 14) {
                            if let selected,
                                let day = shown.week.days.first(where: { $0.weekday == selected })
                            {
                                HStack {
                                    Text(day.weekday.name).sectionHeading()
                                    Spacer()
                                    Button("Back to today") {
                                        self.selected = nil
                                    }.buttonStyle(TextButton())
                                }
                                Text(day.words).font(.headline).foregroundStyle(.quietText)
                                DayOptions(weekday: selected, showsEditor: !wide, showsStart: false)
                                Divider().padding(.top, 10)
                                Text("Today").sectionHeading()
                            } else if wide {
                                if let sets = shown.sets {
                                    PlannedSets(next: sets)
                                    LiftLink { showingLift = true }
                                }
                                if (!pick.isDone && !isRest) || landing != nil {
                                    Button("Change today") { sheet = .change }.buttonStyle(.quiet)
                                }
                                upcoming(shown.week, after: weekday)
                            }
                            more
                        }
                        .id("details")
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 10)
                    .padding(.bottom, 24)
                }
                .onChange(of: selected) {
                    page.scrollTo(selected == nil || wide ? "day" : "details", anchor: .top)
                }
                .onChange(of: wide) {
                    if selected != nil { page.scrollTo(wide ? "day" : "details", anchor: .top) }
                }
            }
            Divider()
            wrong
        }
        .background(.paper)
        .onChange(of: known.today) { selected = nil }
        .task(id: model.isWaitingForLastNight) {
            // It comes in a few minutes after waking up, often while the app is open.
            while model.isWaitingForLastNight, (try? await Task.sleep(for: .seconds(60))) != nil {
                await model.readHealth()
            }
        }
        .onChange(of: now) { before, now in
            guard !reduceMotion, landing == nil, before.day == now.day, let open = before.week.today,
                let done = now.week.days.first(where: { $0.id == open.id }), done.state == .done,
                done.kind != .rest
            else { return }
            landing = before
            withAnimation(.pieceDrop) {
                isIn = true
            } completion: {
                isIn = false
                withAnimation(.easeInOut(duration: 0.25)) { landing = nil }
            }
        }
    }

    /// Last night in a small line, and what today was before it was in. A poor night before a race is
    /// normal and changes nothing, so then there is no word about it.
    private var night: [String] {
        guard pick.pick.kind != .race, !pick.isDone else { return [] }
        // Only the first time. The opening doesn't wait for them, and a poor one changes the pick.
        if model.isReadingNights { return ["Your last nights are still coming in"] }
        let before = known.beforeLastNight(pick).map { was in
            "Last night is in. Before that, today was \(was.kind == .rest ? "a day of rest" : was.words(unit))."
        }
        return [pick.facts.recovery?.line, before].compactMap(\.self)
    }

    private var lift: NextLift? { model.todaysLift }

    private var weekLinks: some View {
        VStack(spacing: 6) {
            let layout =
                size.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 6))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                NavigationLink {
                    WeekScreen(week: model.picture(), change: changes)
                } label: {
                    HStack(spacing: 6) {
                        Text("This week").font(.headline)
                        Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.quietText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .background(.quietFill, in: .rect(cornerRadius: 14))
                ChangeWeek()
            }
        }
    }

    private var tomorrow: some View {
        let next = pick.tomorrow.main
        let title = ["Tomorrow", next.name].filter { !$0.isEmpty }.joined(separator: " · ")
        let length = next.length(unit)
        return VStack(spacing: 6) {
            Text(title).font(.headline)
            if !length.isEmpty { Text(length).font(.callout).foregroundStyle(.quietText) }
        }
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private func upcoming(_ week: WeekPiece, after weekday: Weekday) -> some View {
        let days = week.days.filter { $0.weekday > weekday }
        if !days.isEmpty {
            if landing == nil && (pick.isDone || isRest) { Text("Up next").sectionHeading() }
            ForEach(days) { day in
                Button {
                    selected = day.weekday
                } label: {
                    HStack(spacing: 12) {
                        DayBadge(kind: day.kind, weekday: day.weekday)
                        fact(
                            day.weekday.rawValue == weekday.rawValue + 1
                                && (landing != nil || !pick.isDone && !isRest)
                                ? "Tomorrow" : day.weekday.name,
                            day.words, isLink: true)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 66)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Divider()
            }
        }
    }

    private func how(_ workout: Core::Workout) -> [String] {
        guard !pick.isDone else { return [] }
        guard workout.kind == .lift, let lift else { return workout.how(unit) }
        let limits = workout.how(unit, showsLiftMode: false)
        return limits + (lift.needs.mode == .light ? ["About 10% lighter, a third fewer sets"] : [])
    }

    /// Below the name of a day of rest.
    private var rest: String {
        if known.hasPossibleClot { return "No training until someone has looked at it." }
        if let optional = pick.optional {
            return "Nothing to do. If you like, \(optional.asExtra) of \(optional.length(unit))."
        }
        return pick.limits.allowsWalk ? "Nothing to do. A walk is fine." : "Nothing to do."
    }

    /// What to do where `StartButton` has nothing to start.
    private var next: String? {
        guard model.liftGoingOn == nil, model.startsToday == nil else { return nil }
        return switch pick.pick.kind {
        case .rest: nil
        case .lift where model.nextLift == nil:
            "Add your workouts under Lift to log it here or on your watch. From another app it shows up by itself."
        case .lift where lift?.plan.exercises.isEmpty == true: "Nothing in it is fine to do today."
        // The reason says what is against it.
        case .lift: nil
        case let kind where kind.isRun: nil
        default: "Start it in the Workout app. It shows up here by itself."
        }
    }

    @ViewBuilder private var checkIn: some View {
        if landing != nil || !pick.isDone || known.wellbeing.isIll {
            VStack(spacing: 8) {
                Divider()
                if size.isAccessibilitySize {
                    Button(known.wellbeing.isIll ? "Sick" : "How do you feel?") { sheet = .feel }
                        .buttonStyle(.main)
                } else {
                    FeelButtons()
                }
            }
        }
    }

    private var wrong: some View {
        Button("Something feels wrong") { sheet = .wrong }
            .buttonStyle(TextButton(fullWidth: true))
            .padding(.horizontal, 22)
            .fixedSize(horizontal: false, vertical: true)
            .background(.paper)
    }

    private var feel: some View {
        VStack(spacing: 0) {
            checkIn.padding(.horizontal, 22)
            wrong
        }
        .background(.paper)
    }

    // MARK: Below the pick

    private var todaysRuns: some View {
        RunLinks(runs: known.weekRuns.filter { $0.run.day == known.today })
    }

    @ViewBuilder private var more: some View {
        VStack(spacing: 10) {
            todaysRuns
            if known.wellbeing.isEasyOnly { OnlyEasy() }
            if let second = pick.second {
                fact(
                    "Then \(second.workout.name.lowercased())",
                    [
                        second.workout.length(unit),
                        second.hoursAfter.map { "at least \($0) hours later" } ?? "right after is fine",
                    ].filter { !$0.isEmpty }.joined(separator: ", "))
            }
            // Only after a lift, or instead of nothing on a day of rest, which says so itself.
            if !isRest, let offer = pick.optional {
                fact(
                    "If you like, \(offer.asExtra)",
                    "\(offer.length(unit))\(pick.isDone ? "" : ", after the lift"). It's no part of the plan."
                )
            }
            if pick.pick.kind == .lift, !pick.isDone, model.lifting.workouts.isEmpty {
                fact("Your workouts", "Add them under Lift, and today's weights show here.")
            }
            rows
            GoalRows()
            questions
            nightsQuestion
            ForEach(known.spots.filter { $0.status.state == .worse }) { GettingWorse(spot: $0) }
            if pick.isDone ? pick.hasMore : !wide || isRest || selected != nil {
                Button(pick.isDone ? "Another workout" : "Change today") { sheet = .change }
                    .buttonStyle(.quiet)
            }
        }
        .padding(.bottom, 24)
        VStack(alignment: .leading, spacing: 24) {
            group("What went into this") {
                soFar
                if let next = known.nextStep { Text("\(next.words.capitalizedFirst).") }
            }
            if !pick.wouldChange.isEmpty {
                group("What would change it") { ForEach(pick.wouldChange, id: \.self) { Text($0) } }
            }
            testDays
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var testDays: some View {
        ReadingOlder()
        if let days = model.daysLeft, days <= 30 {
            Text("This test version opens for \(counted(days, "more day")).")
                .font(.subheadline)
                .foregroundStyle(.quietText)
        }
    }

    /// At most one that is open, and the answer that the most to run follows from. A line about the week waits for it.
    @ViewBuilder private var questions: some View {
        if model.nextQuestion == nil, let line = model.weekLine {
            Text(line).font(.subheadline).foregroundStyle(.quietText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        NextQuestion()
        if LongestRunQuestion.isAnswered(model) { LongestRunQuestion() }
        if model.nextQuestion == nil, let missing = model.missingDays {
            MissingDaysQuestion(missing: missing)
        }
    }

    @ViewBuilder private var nightsQuestion: some View {
        if model.hasHealthQuestion || model.isReadingNights {
            AskForNights()
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quietFill, in: .rect(cornerRadius: 16))
        }
    }

    /// The facts, with or without a pick made from them.
    @ViewBuilder private var soFar: some View {
        if let recovery = pick.facts.recovery, !known.hasPlan || pick.pick.kind != .race {
            detail("Recovery", recovery.title)
            detail("Sleep", recovery.sleepWords)
        }
        fact("This week", done)
        if let running = pick.facts.running { facts(running) }
        ForEach(known.spots.filter { $0.status.state != .resolved }) { spot in
            NavigationLink {
                SpotScreen(id: spot.id)
            } label: {
                fact(spot.name.capitalizedFirst, spot.status.state.words, isLink: true)
            }
            .buttonStyle(.plain)
        }
        if let feel = known.wellbeing.feel {
            fact("How you feel", feel == .ill ? "Sick" : feel.rawValue.capitalizedFirst)
        }
    }

    /// A row that opens the page about last night.
    private func detail(_ title: String, _ text: String) -> some View {
        NavigationLink {
            RecoveryScreen()
        } label: {
            fact(title, text, isLink: true)
        }
        .buttonStyle(.plain)
    }

    private var done: String {
        var done = WorkoutKind.allCases.compactMap { kind in
            pick.facts.done[kind].map { counted($0, kind.name) }
        }
        let others = (known.history.others ?? []).count {
            $0.day.weekStart == known.today.weekStart && $0.isTraining(known.config.training)
        }
        if others > 0 { done.append(counted(others, HealthWorkout.Kind.other.name)) }
        return done.isEmpty ? "Nothing yet" : done.joined(separator: ", ") + " done"
    }

    @ViewBuilder private func facts(_ running: Facts.Running) -> some View {
        let usual = model.usualWeekKm.map { ", usually \(unit.text(km: $0))" } ?? ""
        fact("Running, last 7 days", running.weekKm.map { unit.text(km: $0) + usual } ?? "Not known")
        if known.hasPlan, !pick.isDone, !model.limits.allowsNoRun {
            fact("The most to run today", model.mostToRun)
        }
    }

    private var changes: String? {
        let words = pick.changes.map { WeekShift($0).words(on: known.today) }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    private func group(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func fact(_ title: String, _ text: String?, isLink: Bool = false) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let text { Text(text).foregroundStyle(.quietText) }
            }
            Spacer(minLength: 0)
            if isLink { Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true) }
        }
        .frame(minHeight: isLink && width == .compact ? 44 : nil)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    /// One line about a day that was missed, and one tap for the other way.
    private func missedDay(_ missed: MissedDay) -> some View {
        let day = missed.restDay.name(on: known.today)
        return VStack(alignment: .leading, spacing: 10) {
            Text(missed.words(on: known.today)).font(.subheadline.weight(.semibold))
            Group {
                if let extra = missed.extra {
                    Button(
                        missed.insteadOf == nil
                            ? "Add the \(extra.kind.name)" : "Have the \(extra.kind.name) today"
                    ) {
                        model.save { try $0.choose(extra, insteadOf: pick, known) }
                    }
                } else {
                    Button(missed.isOpen ? "Keep \(day) as a rest day" : "Open it again") {
                        model.save {
                            try $0.answer(Question.keepRest, .bool(missed.isOpen), on: missed.restDay)
                        }
                    }
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quietFill, in: .rect(cornerRadius: 16))
    }

    /// What waits for the user.
    @ViewBuilder private var rows: some View {
        VStack(spacing: 10) {
            ForEach(known.spots.filter { $0.status.state == .stop }) { spot in
                row(
                    spot.name.capitalizedFirst, spot.status.result(runs: model.runs), "hand.raised.fill",
                    .stop
                ) {
                    sheet = .checkIn(spot)
                }
                Button("I saw someone") { sheet = .visit(spot) }
                    .font(.headline)
                    .buttonStyle(TextButton(fullWidth: true, minHeight: 50))
            }
            ForEach(known.spots.filter { $0.status.needsCheckIn && $0.status.state != .stop }) { spot in
                row("How is your \(spot.name)?", "Check in", spot.status.state.symbol) {
                    sheet = .checkIn(spot)
                }
            }
            ForEach(known.liftsToAskAbout.prefix(1), id: \.id) { lift in
                VStack(spacing: 10) {
                    Text("Did you train legs \(lift.body.day.date == known.today ? "today" : "yesterday")?")
                        .font(.headline)
                    HStack {
                        Button("Yes") { answer(true, about: lift.id) }
                        Button("No") { answer(false, about: lift.id) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(.quietFill, in: .rect(cornerRadius: 16))
            }
            if known.hasNewSoreSpot {
                row("Something new is sore", "Describe it", "plus.circle") { sheet = .openSpot }
            }
            if let need = model.needsCopy {
                row(need.title, need.text, "square.and.arrow.down") {
                    copy = model.makeCopy()
                }
            }
        }
    }

    private func answer(_ trainedLegs: Bool, about lift: RecordID) {
        model.save { try $0.answer(Question.trainedLegs, .bool(trainedLegs), on: known.today, about: lift) }
    }

    private func row(
        _ title: String, _ text: String, _ symbol: String, _ color: SurfaceStyle = .mainText,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(text).font(.subheadline)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
            }
            .foregroundStyle(color)
            .padding(14)
            .fixedSize(horizontal: false, vertical: true)
            .background(.quietFill, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

extension LocalState.CopyNeed {
    fileprivate var title: String {
        self == .liftsHaveNone ? "Your lifts have no second copy" : "Save a copy"
    }

    fileprivate var text: String {
        switch self {
        case .liftsHaveNone:
            "Sets and weights aren't in Apple Health. Save a copy, or they are lost if you lose this iPhone."
        case .liftsMayBeMissing: "Your last copy may not have your lifts"
        case .newLifts: "Your last copy doesn't have your newest lifts"
        case .fileIsOld: "Your server has a copy. A file of your own is still good to have."
        case .other: "Sore spots and answers are only on this phone"
        }
    }
}

/// A sore spot that is getting worse: the numbers, and what brings training back.
private struct GettingWorse: View {
    let spot: Known.Spot
    @Environment(AppModel.self) private var model

    private var pain: PainConfig { model.known.config.pain }
    /// This morning may be the first of the calm ones.
    private var soonest: LocalDate {
        let morning = spot.checks.last { $0.body.thisMorning != nil && $0.body.day.date == model.known.today }
        let isCalm = morning?.body.thisMorning.map { $0.value <= pain.settledMax } ?? false
        let settled = model.known.today.adding(days: pain.settledMornings - (isCalm ? 1 : 0))
        guard spot.status.cause == .suddenStrain, let strain = spot.record.issue.strainedOn else {
            return settled
        }
        return max(settled, strain.adding(days: pain.muscleStrainDays))
    }

    var body: some View {
        let isRunning = model.runs && spot.status.area.affectsRunning
        VStack(alignment: .leading, spacing: 10) {
            Text("Your \(spot.name) is getting worse").font(.headline)
            Text(spot.status.cause.words)
            if let numbers = spot.numbers(on: model.known.today) { Text(numbers) }
            Text(isRunning ? "What brings running back" : "What brings normal training back").font(.headline)
                .padding(.top, 6)
            Text(
                """
                \(pain.settledMornings) mornings in a row at \(pain.settledMax) or less, so \
                \(soonest.name(on: model.known.today)) at the earliest. \
                \(isRunning ? "Then one short, easy run. Runs you skip aren't made up later." : "")
                """)
            Text("See someone").font(.headline).padding(.top, 6)
            Text(
                """
                If it stays like this for two weeks. Sooner if you limp when you walk, can't put weight on it, or \
                it gives way, goes numb or swells fast. The same day if a calf is swollen, warm or red.
                """)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quietFill, in: .rect(cornerRadius: 16))
    }
}

/// Fine, Tired or Sick. Sick stays on until the user says that it has passed.
struct FeelButtons: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size

    private var illness: [OpenReport] { model.known.reports.filter { $0.what == .ill } }

    var body: some View {
        if model.known.wellbeing.isIll {
            VStack(spacing: 8) {
                Text("You said you're sick. No training until it has passed.").font(.headline)
                    .multilineTextAlignment(.center)
                Button("It has passed") {
                    model.save { writer in
                        try writer.takeBack(
                            illness, because: .passed, undoMinutes: 0, today: Day(model.known.today))
                        try writer.saveFeel(.fine, on: Day(model.known.today))
                    }
                }
                .buttonStyle(.main)
            }
        } else {
            VStack(spacing: 8) {
                Text("How do you feel?").font(.headline).multilineTextAlignment(.center)
                let layout =
                    size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    button("Fine", .fine)
                    button("Tired", .tired)
                    button("Sick", .ill)
                }
                .frame(maxWidth: .widestButton)
            }
        }
    }

    private func button(_ name: String, _ feel: DayFeel.Feel) -> some View {
        let isChosen = model.known.wellbeing.feel?.rawValue == feel.rawValue
        return Button {
            model.save { try $0.saveFeel(feel, on: Day(model.known.today)) }
        } label: {
            Text(name)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(isChosen ? SurfaceStyle.paper : .mainText)
                .background(isChosen ? SurfaceStyle.mainText : .quietFill, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The same with very large text, on a page of its own.
private struct FeelSheet: View {
    let onWrong: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                FeelButtons()
                Button("Something feels wrong", action: onWrong).buttonStyle(.main)
            }
            .padding(22)
        }
    }
}

/// What to watch for in the body: one or two lines, the most serious first.
struct SafetyLines: View {
    let lines: [String]

    init(_ lines: [String]?) { self.lines = lines ?? [] }

    var body: some View {
        ForEach(lines, id: \.self) {
            Text($0).font(.callout.weight(.semibold)).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }
}
