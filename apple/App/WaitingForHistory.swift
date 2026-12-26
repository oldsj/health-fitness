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
        let (log, today) = (model.known.log, model.known.today)
        return model.runs && (log.needsLongestRun(on: today) || log.longestRunAnswer(on: today) != nil)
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

/// In place of the pick and the week, as long as there is too little of the past for them: how far away they
/// are, why, and the one thing to do about it.
struct WaitingForHistory: View {
    @State private var isBringingInLifts = false
    @State private var isAskingOlder = false
    @Environment(AppModel.self) private var model

    private enum Action { case readHealth, bringInLifts, nothingOlder }

    private var known: Known { model.known }
    private var gap: PastGap { known.pastGap(model.local.health, in: .current) }

    /// The first one is the main button.
    private var actions: [Action] {
        var actions: [Action] = gap == .allRead ? [.nothingOlder] : [.readHealth, .nothingOlder]
        if model.week?.mix.lift ?? 0 > 0, model.lifting.past.isEmpty { actions.insert(.bringInLifts, at: 1) }
        return actions
    }

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                ScreenTitle("Waiting for your history")
                if let wait = known.waitForPlan {
                    Text("\(wait.words.capitalizedFirst).").font(.headline)
                    Text("\(wait.needed - wait.left) of \(wait.needed) days so far. Imported days count.")
                        .foregroundStyle(.quietText)
                }
                if let next = known.nextStep, next.step != .plan {
                    Text("Before that: \(next.words).").foregroundStyle(.quietText)
                }
            }
            Text(why).frame(maxWidth: 340)
            VStack(spacing: 4) {
                button(actions[0]).buttonStyle(.main)
                ForEach(actions.dropFirst(), id: \.self) { button($0).frame(minHeight: 44) }
            }
            .disabled(model.reading != nil)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .background { Color.clear.liftFileImporter(isPresented: $isBringingInLifts) }
        .confirmationDialog(
            "Nothing older to bring in?", isPresented: $isAskingOlder, titleVisibility: .visible
        ) {
            Button("There is nothing older") { model.sayNothingOlder(true) }
        } message: {
            Text(
                """
                Then your daily pick starts today, short and easy, as for someone new. You can take this back in \
                Settings.
                """)
        }
    }

    private var why: String {
        let how = "In the Health app, tap your picture, then Apps."
        return switch gap {
        case .notRead: "Apple Health wasn't read to the end yet."
        case .nothingFound:
            "Apple Health gave no workouts of other apps. There may be none, or this app may not read them. \(how)"
        case .sharedFrom(let day):
            "You shared only what is newer than \(day.text()). To share all of it: \(how)"
        case .allRead: "Everything in Apple Health is here. Every day from now on counts."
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
    }

    private func name(_ action: Action) -> String {
        switch action {
        case .readHealth: model.reading == nil ? "Read Apple Health again" : "Reading…"
        case .bringInLifts: "Bring in StrongLifts history"
        case .nothingOlder: "There is nothing older"
        }
    }
}
