import AppLogic
import Core
import Design
import Store
import SwiftUI

/// The only place to report an emergency sign. Those come first, then the everyday ones.
struct FeelsWrongScreen: View {
    @State private var isStop = false
    @State private var isOpeningSpot = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if isStop { StopNow() } else { choices }
    }

    private var choices: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(EmergencySign.phoneChoices, id: \.self) { sign in
                        Button {
                            // Whatever happens with saving, the words show.
                            isStop = true
                            model.save { try $0.reportEmergency(sign.rawValue, on: Day(model.known.today)) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sign.choice).font(.headline)
                                if sign == .backNerves {
                                    Text("Or numb between the legs, or new bladder or bowel trouble")
                                        .font(.subheadline)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                    }
                }
                Section {
                    Button("A sore spot") { isOpeningSpot = true }.frame(minHeight: 44)
                    Button("Just sick") {
                        if model.save({ try $0.saveFeel(.ill, on: Day(model.known.today)) }) { dismiss() }
                    }
                    .frame(minHeight: 44)
                }
            }
            .foregroundStyle(.mainText)
            .navigationTitle("What's wrong?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .sheet(isPresented: $isOpeningSpot, onDismiss: { dismiss() }) { SoreSpotChoice() }
        }
    }
}

/// Which sore spot it is about: one that is open, or a new one.
private struct SoreSpotChoice: View {
    @Environment(AppModel.self) private var model
    @State private var isNew = false
    @State private var spot: Known.Spot?

    private var open: [Known.Spot] { model.known.spots.filter { $0.status.state != .resolved } }

    var body: some View {
        if open.isEmpty || isNew {
            OpenSpotScreen()
        } else if let spot {
            CheckInScreen(spot: spot, asks: spot.asks(model.known, now: .now))
        } else {
            NavigationStack {
                List {
                    ForEach(open) { spot in Button(spot.name.capitalizedFirst) { self.spot = spot } }
                    Button("Something else") { isNew = true }
                }
                .foregroundStyle(.mainText)
                .navigationTitle("Where is it?")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

/// "Stop now." The screen itself does nothing but show the words, so nothing comes before it.
private struct StopNow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    /// Where 911 is the number to call. Elsewhere the words are enough, so the app never calls a wrong one.
    private var is911: Bool { ["US", "CA"].contains(Locale.current.region?.identifier) }

    /// Only what was reported in the last few minutes can be a mistake.
    private var mistakes: [OpenReport] {
        let minutes = model.known.config.pain.emergencyUndoMinutes
        return model.known.reports.filter { report in
            report.what != .ill
                && report.flag.reports.allSatisfy {
                    $0.cleared != nil || Date.now.timeIntervalSince($0.at.date) < minutes * 60 - 5
                }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "hand.raised.fill").font(.system(size: 56)).accessibilityHidden(true)
                Text("Stop now.").font(.system(.largeTitle, weight: .heavy).width(.expanded))
                Text("Call 911 or your local emergency number.").font(.title2.weight(.semibold))
                Text("Tell someone near you.").font(.title2.weight(.semibold))
            }
            .foregroundStyle(.stop)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 22)
            .padding(.top, 60)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if is911 {
                    Button("Call 911") { openURL(URL(string: "tel:911")!) }.buttonStyle(.mainStop)
                }
                Button("It has passed") { dismiss() }.frame(maxWidth: .infinity, minHeight: 48)
                if !mistakes.isEmpty {
                    Button("I tapped this by mistake") {
                        let isSaved = model.save {
                            try $0.takeBack(
                                mistakes, because: .mistake,
                                undoMinutes: model.known.config.pain.emergencyUndoMinutes,
                                today: Day(model.known.today))
                        }
                        if isSaved { dismiss() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .background(.paper)
        .interactiveDismissDisabled()
    }
}

/// In place of Today after an emergency sign, that day or later, until a doctor says it's OK.
struct NoTraining: View {
    @State private var isSure = false
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ScreenTitle("No more today")
                if model.known.wellbeing.isCleared {
                    Text("Tomorrow starts with an easy day.").font(.headline)
                } else {
                    Text("Get this checked today, even if it has passed.").font(.headline)
                    Text("Talk to a doctor before you train again.")
                    Button("A doctor says I can train") { isSure = true }.buttonStyle(.main).padding(.top, 20)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 22)
            .padding(.vertical, 40)
        }
        .background(.paper)
        .confirmationDialog(
            "Did a doctor say that you can train again?", isPresented: $isSure, titleVisibility: .visible
        ) {
            Button("Yes, a doctor said so") {
                model.save {
                    try $0.takeBack(
                        model.known.reports.filter { $0.what != .ill }, because: .doctor, undoMinutes: 0,
                        today: Day(model.known.today))
                }
            }
            Button("Yes, but only easy for now") {
                model.save {
                    try $0.allowOnlyEasy(after: model.known.reports, today: Day(model.known.today))
                }
            }
        }
    }
}

/// After an emergency sign a doctor allowed only easy training. It stays that way until they allow everything, which
/// is said here.
struct OnlyEasy: View {
    @State private var isSure = false
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Only easy for now").font(.headline)
            Text("Easy runs, light lifts and no race, until a doctor allows everything.")
            Button("A doctor allows everything") { isSure = true }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quietFill, in: .rect(cornerRadius: 16))
        .confirmationDialog(
            "Did a doctor say that you can train as before?", isPresented: $isSure, titleVisibility: .visible
        ) {
            Button("Yes, a doctor said so") {
                model.save {
                    try $0.takeBack(
                        model.known.reports.filter { $0.what != .ill }, because: .doctor, undoMinutes: 0,
                        today: Day(model.known.today))
                }
            }
        }
    }
}
