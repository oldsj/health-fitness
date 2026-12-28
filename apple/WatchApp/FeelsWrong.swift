import AppLogic
import Core
import Design
import Store
import SwiftUI

/// The only place to report an emergency sign. Those come first, then the everyday ones, all on one screen.
/// Double Tap does nothing here.
struct FeelsWrong: View {
    /// Whether something was said to be sore. A lift under way asks which exercise it was.
    var isSore: Binding<Bool> = .constant(false)

    private enum Step { case choices, stop, spots, moments, newSpot }

    @State private var step = Step.choices
    @State private var spot: Known.Spot?
    @State private var checking: SpotCheck?
    /// Nobody had said yet today that something new is sore, so this tap can be a mistake.
    @State private var isFirstReport = false
    /// So that all four fit on the smallest watch.
    @ScaledMetric(relativeTo: .footnote) private var small = 10.5
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            switch step {
            case .choices: choices
            case .stop: StopNow()
            case .spots: spots
            case .moments: moments
            case .newSpot: newSpot
            }
        }
        .sheet(item: $checking, onDismiss: { dismiss() }) {
            CheckIn(spot: $0.spot, ask: $0.ask) { isSore.wrappedValue = true }.environment(model)
        }
        // Nothing may cover "Stop now", so there it is a line of text.
        .showsProblem(of: model, if: step != .stop)
    }

    private var choices: some View {
        ScrollView {
            VStack(spacing: 3) {
                emergency(.chestFaintOrBreath) {
                    VStack(spacing: 0) {
                        Text(EmergencySign.chestFaintOrBreath.choice)
                        Text(
                            "Or almost fainted, a racing heart and dizzy, or pain in arm, jaw or neck with effort"
                        )
                        .font(.system(size: small)).fontWeight(.regular)
                    }
                }
                emergency(.backNerves) {
                    VStack(spacing: 0) {
                        Text("Back pain with numb or weak legs")
                        Text("Or numb between the legs, or new bladder or bowel trouble")
                            .font(.system(size: small)).fontWeight(.regular)
                    }
                }
                HStack(spacing: 3) {
                    Button("A sore spot") {
                        // The steps are over from this tap on. Where it is comes second.
                        model.recorder.somethingFeelsWrong()
                        if open.isEmpty { reportNewSpot() } else { step = .spots }
                    }
                    Button("Just sick") {
                        let isSaved = model.save { try $0.saveFeel(.ill, on: Day(model.day)) }
                        model.stopRun()
                        if isSaved { dismiss() }
                    }
                }
                .buttonStyle(QuietButton(minHeight: 40))
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 4)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func emergency(_ sign: EmergencySign, @ViewBuilder label: () -> some View) -> some View {
        Button {
            // Whatever happens with saving, the words show.
            step = .stop
            model.save { try $0.reportEmergency(sign.rawValue, on: Day(model.day)) }
            model.stopRun()
        } label: {
            label()
        }
        .buttonStyle(QuietButton(minHeight: 44, sides: 4))
    }

    // MARK: A sore spot

    private var open: [Known.Spot] { model.known?.spots.filter { $0.status.state != .resolved } ?? [] }

    private var spots: some View {
        List {
            ForEach(open) { spot in Button(spot.name.capitalizedFirst) { ask(about: spot) } }
            Button("Something else", action: reportNewSpot)
        }
        .navigationTitle("Where is it?")
        .toolbarTitleDisplayMode(.inline)
    }

    private func ask(about spot: Known.Spot) {
        // "Stop running" comes first, and the numbers after the run.
        if model.isRunning {
            model.soreOnRun = spot.id
            return dismiss()
        }
        let asks = model.asksNow(spot)
        self.spot = spot
        if asks.count == 1 { checking = SpotCheck(spot: spot, ask: asks[0]) } else { step = .moments }
    }

    /// The pain of a workout and that of the morning are different questions.
    private var moments: some View {
        List {
            if let spot {
                ForEach(model.asksNow(spot)) { ask in
                    Button(ask.moment == .morning ? "This morning" : "After training") {
                        checking = SpotCheck(spot: spot, ask: ask)
                    }
                }
            }
        }
        .navigationTitle("When?")
        .toolbarTitleDisplayMode(.inline)
    }

    private func reportNewSpot() {
        isFirstReport = model.known?.hasNewSoreSpot == false
        guard model.save({ try $0.answer(Answer.newSoreSpot, .bool(true), on: model.day) }) else { return }
        if model.isRunning { return dismiss() }
        (step, isSore.wrappedValue) = (.newSpot, true)
    }

    /// It can't be described here, so there is no run today.
    private var newSpot: some View {
        Message(
            title: model.runs ? "No run today" : "Go easy on it today",
            text: "Describe it on your phone when you can."
        ) {
            Button("Done") { dismiss() }.buttonStyle(.main)
            if isFirstReport {
                Button("I tapped this by mistake") {
                    if model.save({ try $0.answer(Answer.newSoreSpot, .bool(false), on: model.day) }) {
                        isSore.wrappedValue = false
                        dismiss()
                    }
                }
                .buttonStyle(.quiet)
            }
        }
    }
}

/// "Stop now." The screen itself does nothing but show the words, so nothing comes before it.
private struct StopNow: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// Where 911 is the number to call. Elsewhere the words are enough, so the app never calls a wrong one.
    private var is911: Bool { ["US", "CA"].contains(Locale.current.region?.identifier) }

    /// Only what was reported in the last few minutes can be a mistake.
    private var mistakes: [OpenReport] {
        model.reports.filter { report in
            report.what != .ill
                && report.flag.reports.allSatisfy {
                    $0.cleared != nil
                        || Date.now.timeIntervalSince($0.at.date) < model.config.pain.emergencyUndoMinutes
                            * 60 - 5
                }
        }
    }

    var body: some View {
        ScrollView {
            // The button is on the screen without scrolling, also on the smallest watch.
            VStack(spacing: 5) {
                Text("Stop now.").font(.system(.title3, weight: .heavy).width(.expanded))
                Text("Call 911 or your local emergency number. Tell someone near you.")
                    .font(.footnote.weight(.semibold))
                if is911 {
                    Button("Call 911") { WKApplication.shared().openSystemURL(URL(string: "tel:911")!) }
                        .buttonStyle(MainButton(fill: AnyShapeStyle(.stop)))
                }
                if model.hasProblem {
                    Text("This wasn't saved. Don't train until a doctor says you can.").font(.footnote)
                }
                Button("It has passed") { dismiss() }.buttonStyle(.quiet)
                if !mistakes.isEmpty {
                    Button("I tapped this by mistake") {
                        let isSaved = model.save {
                            try $0.takeBack(
                                mistakes, because: .mistake,
                                undoMinutes: model.config.pain.emergencyUndoMinutes,
                                today: Day(model.day))
                        }
                        if isSaved { dismiss() }
                    }
                    .buttonStyle(.quiet)
                }
            }
            .foregroundStyle(.stop)
            .multilineTextAlignment(.center)
            .scenePadding(.horizontal)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// In place of a lift that is going on, when a calf can be a blood clot. Its sets stay as they are.
struct PossibleClot: View {
    let onWrong: () -> Void

    var body: some View {
        Message(title: "Stop now.", text: PainStatus.possibleClot, style: .stop) {
            Text("Your sets are saved. No training until someone has looked at it.").font(.footnote)
            Button("Something feels wrong", action: onWrong).buttonStyle(.quiet)
        }
    }
}

/// In place of everything after an emergency sign, that day or later, until a doctor says it's OK.
struct NoTraining: View {
    @State private var isSure = false
    @Environment(WatchModel.self) private var model

    private var isCleared: Bool { model.known?.wellbeing.isCleared == true }
    /// What a doctor's OK would clear. Empty while the report is still on its way from the phone, and only
    /// the day says so.
    private var emergencies: [OpenReport] { model.reports.filter { $0.what != .ill } }

    var body: some View {
        Message(
            title: "No more today",
            text: (model.lifting.isOn ? "Your sets are saved. " : "")
                + (isCleared
                    ? "Tomorrow starts with an easy day."
                    : "Get this checked today, even if it has passed. Talk to a doctor before you train again.")
        ) {
            if !isCleared, emergencies.isEmpty {
                Text("You said this on your phone. Once a doctor says you can train, say it there.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if !isCleared {
                Button("A doctor says I can train") { isSure = true }.buttonStyle(.main).padding(.top, 6)
            }
        }
        .confirmationDialog(
            "Did a doctor say that you can train again?", isPresented: $isSure, titleVisibility: .visible
        ) {
            Button("Yes, a doctor said so") {
                model.save {
                    try $0.takeBack(
                        emergencies, because: .doctor, undoMinutes: 0, today: Day(model.day))
                }
            }
            Button("Yes, but only easy for now") {
                model.save { try $0.allowOnlyEasy(after: emergencies, today: Day(model.day)) }
            }
        }
    }
}
