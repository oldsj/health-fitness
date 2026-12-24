import AppLogic
import Core
import Design
import Store
import SwiftUI

/// The only place to report an emergency sign. Those come first, then the everyday ones, all on one screen.
/// Double Tap does nothing here.
struct FeelsWrong: View {
    private enum Step { case choices, stop, spots, newSpot }

    @State private var step = Step.choices
    @State private var checking: Known.Spot?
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
            case .newSpot: newSpot
            }
        }
        .sheet(item: $checking, onDismiss: { dismiss() }, content: checkIn)
        // Nothing may cover "Stop now", so there it is a line of text.
        .showsProblem(of: model, if: step != .stop)
    }

    @ViewBuilder private func checkIn(_ spot: Known.Spot) -> some View {
        if let known = model.known {
            CheckIn(spot: spot, ask: spot.asks(known, now: .now)[0]).environment(model)
        }
    }

    private var choices: some View {
        ScrollView {
            VStack(spacing: 3) {
                emergency(.chestFaintOrBreath) { Text(EmergencySign.chestFaintOrBreath.choice) }
                emergency(.backNerves) {
                    VStack(spacing: 0) {
                        Text("Back pain with numb or weak legs")
                        Text("Or numb between the legs, or new bladder or bowel trouble")
                            .font(.system(size: small)).fontWeight(.regular)
                    }
                }
                HStack(spacing: 3) {
                    Button("A sore spot") { if open.isEmpty { reportNewSpot() } else { step = .spots } }
                    Button("Just ill") {
                        if model.save({ try $0.saveFeel(.ill, on: Day(model.day)) }) { dismiss() }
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
        } label: {
            label()
        }
        .buttonStyle(QuietButton(minHeight: 44, sides: 4))
    }

    // MARK: A sore spot

    private var open: [Known.Spot] { model.known?.spots.filter { $0.status.state != .resolved } ?? [] }

    private var spots: some View {
        List {
            ForEach(open) { spot in Button(spot.name.capitalizedFirst) { checking = spot } }
            Button("Something else", action: reportNewSpot)
        }
        .navigationTitle("Where is it?")
        .toolbarTitleDisplayMode(.inline)
    }

    private func reportNewSpot() {
        if model.save({ try $0.answer(Answer.newSoreSpot, .bool(true), on: model.day) }) { step = .newSpot }
    }

    /// It can't be described here, so there is no run today.
    private var newSpot: some View {
        Message(
            title: model.runs ? "No run today" : "Go easy on it today",
            text: "Describe it on your phone when you can."
        ) {
            Button("Done") { dismiss() }.buttonStyle(.main)
            Button("I tapped this by mistake") {
                if model.save({ try $0.answer(Answer.newSoreSpot, .bool(false), on: model.day) }) {
                    dismiss()
                }
            }
            .buttonStyle(.quiet)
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
                if model.problem != nil {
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

/// In place of everything after an emergency sign, that day or later, until a doctor says it's OK.
struct NoTraining: View {
    @State private var isSure = false
    @Environment(WatchModel.self) private var model

    private var isCleared: Bool { model.known?.wellbeing.isCleared == true }

    var body: some View {
        Message(
            title: "No more today",
            text: isCleared
                ? "Tomorrow starts with an easy day."
                : "Talk to a doctor before you train again, even if you feel fine now."
        ) {
            if !isCleared {
                Button("A doctor says I can train") { isSure = true }.buttonStyle(.main).padding(.top, 6)
            }
        }
        .confirmationDialog(
            "Did a doctor say that you can train again?", isPresented: $isSure, titleVisibility: .visible
        ) {
            Button("Yes, a doctor said so") {
                model.save {
                    try $0.takeBack(
                        model.reports.filter { $0.what != .ill }, because: .doctor, undoMinutes: 0,
                        today: Day(model.day))
                }
            }
        }
    }
}
