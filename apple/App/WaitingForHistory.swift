import AppLogic
import Core
import Design
import SwiftUI

/// Asked while there are fewer than 30 days of runs that anyone recorded, because the cap follows from it. The
/// answer stays in view for as long as it counts, so that a typing mistake can be seen and put right.
struct LongestRunQuestion: View {
    @Environment(AppModel.self) private var model

    private var known: Known { model.known }
    private var isAtItsShortest: Bool {
        let training = known.config.training
        return known.log.runCapKm(on: known.today, config: training) <= training.runCapFloorKm
    }

    static func isNeeded(_ model: AppModel) -> Bool {
        model.runs && model.known.log.needsLongestRun(on: model.known.today) || isAnswered(model)
    }

    static func isAnswered(_ model: AppModel) -> Bool {
        model.runs && model.known.log.longestRunAnswer(on: model.known.today) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if known.log.needsLongestRun(on: known.today) {
                Text("What was your longest run this month?").font(.headline)
                Text("Runs stay \(isAtItsShortest ? "short and easy" : "easy") until you say.")
                    .foregroundStyle(.quietText)
            }
            LongestRunRows().textFieldStyle(.roundedBorder)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quietFill, in: .rect(cornerRadius: 16))
    }
}

/// The two answers, or the one that was given, with a way to change it.
struct LongestRunRows: View {
    @State private var longest: Double?
    @State private var isChanging = false
    @State private var isSure = false
    @Environment(AppModel.self) private var model

    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }
    private var km: Double { longest.map(unit.km(from:)) ?? 0 }

    var body: some View {
        if let said = model.known.log.longestRunAnswer(on: model.known.today), !isChanging {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your longest run this month")
                    Text(said > 0 ? "\(unit.text(km: said)), as you said" : "None, as you said")
                        .foregroundStyle(.quietText)
                }
                .accessibilityElement(children: .combine)
                Spacer()
                Button("Change") { change(said) }.frame(minWidth: 44, minHeight: 44)
            }
        } else {
            HStack {
                TextField("Distance", value: $longest, format: .number)
                    .keyboardType(.decimalPad)
                Text(unit.symbol).foregroundStyle(.quietText)
                Button("Save") {
                    if km > model.known.config.training.longestRunAsksAgainKm {
                        isSure = true
                    } else {
                        save(km)
                    }
                }
                .disabled(km <= 0)
                .frame(minWidth: 44, minHeight: 44)
                .confirmationDialog(
                    "\(unit.text(km: km)), is that right?", isPresented: $isSure, titleVisibility: .visible
                ) {
                    Button("Yes, \(unit.text(km: km))") { save(km) }
                    Button("No, change it", role: .cancel) {}
                } message: {
                    Text("The most to run today follows from it.")
                }
            }
            Button("I haven't run") { save(0) }.frame(minHeight: 44)
        }
    }

    private func change(_ km: Double) {
        (longest, isChanging) = (km > 0 ? (unit.value(ofKm: km) * 100).rounded() / 100 : nil, true)
    }

    private func save(_ km: Double) {
        model.save { try $0.answer(Question.longestRunKm, .number(km), on: model.known.today) }
        (longest, isChanging) = (nil, false)
    }
}

/// On top of Today for as long as it has no pick. The ways to record are below it.
struct RecordYourOwn: View {
    /// For the server, and not for more history.
    var isWaiting = false

    var body: some View {
        VStack(spacing: 10) {
            ScreenTitle("Record a workout")
            Text(
                isWaiting
                    ? "You can record one now, without waiting."
                    : "There isn't enough history to pick a workout yet. You can still record one."
            )
            .foregroundStyle(.quietText)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

/// As long as there is too little of the past for the pick and the week: how far away they are, why, and the one
/// thing to do about it. Below what can be recorded meanwhile, or in place of the plan.
struct WaitingForHistory: View {
    @State private var isBringingInLifts = false
    @State private var isAskingOlder = false
    @Environment(AppModel.self) private var model

    private enum Action { case readHealth, bringInLifts, nothingOlder }

    private var known: Known { model.known }
    private var gap: PastGap { known.pastGap(model.local.health, in: .current) }

    /// The first one is the main button.
    private var actions: [Action] {
        var actions: [Action] = gap == .allRead ? [] : [.readHealth]
        if known.canSayNothingOlder { actions.append(.nothingOlder) }
        if model.lifts, model.lifting.past.isEmpty { actions.insert(.bringInLifts, at: 1) }
        return actions
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Waiting for your history").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            // The nearest first: the score is usually there before the pick.
            if let next = known.nextStep, next.step != .plan { progress(next) }
            if known.isWaitKnown, let wait = known.waitForPlan { progress(wait) }
            Text(why).foregroundStyle(.quietText)
            VStack(spacing: 4) {
                button(actions[0])
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(.quietFill, in: .rect(cornerRadius: 16))
                ForEach(actions.dropFirst(), id: \.self) { button($0).frame(minHeight: 44) }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { Color.clear.liftFileImporter(isPresented: $isBringingInLifts) }
        .confirmationDialog(
            "Nothing older to bring in?", isPresented: $isAskingOlder, titleVisibility: .visible
        ) {
            Button("There is nothing older") { model.sayNothingOlder(true) }
        } message: {
            Text(
                """
                Then the app picks workouts from today on, short and easy, as for someone new. You can take this \
                back in Settings.
                """)
        }
    }

    private func progress(_ wait: PastSteps.Wait) -> some View {
        let unit = wait.countsNights ? "nights" : "days"
        return ProgressView(value: Double(wait.needed - wait.left), total: Double(wait.needed)) {
            Text(wait.words.capitalizedFirst).font(.headline)
        } currentValueLabel: {
            Text("\(wait.needed - wait.left) of \(wait.needed) \(unit) so far")
        }
        .tint(SurfaceStyle.mainText)
        .accessibilityElement(children: .combine)
    }

    private var why: String {
        let how = "In the Health app, tap your picture, then Apps."
        return switch gap {
        case .notRead:
            model.reading == nil ? "Apple Health wasn't read to the end yet." : "Still reading Apple Health."
        case .nothingFound:
            "Apple Health gave no workouts of other apps. There may be none, or this app may not read them. \(how)"
        case .sharedFrom(let day):
            "You shared only what is newer than \(day.text()). To share all of it: \(how)"
        case .allRead:
            "Nothing older turned up in Apple Health. Every day from now on counts, with or without a workout."
        }
    }

    private func button(_ action: Action) -> some View {
        Button(name(action)) {
            switch action {
            case .readHealth: Task { await model.readHealth(asking: true) }
            case .bringInLifts: isBringingInLifts = true
            case .nothingOlder: isAskingOlder = true
            }
        }
        .disabled(action == .readHealth && model.reading != nil)
    }

    private func name(_ action: Action) -> String {
        switch action {
        case .readHealth: model.reading == nil ? "Read Apple Health again" : "Reading…"
        case .bringInLifts: "Bring in StrongLifts history"
        case .nothingOlder: "There is nothing older"
        }
    }
}
