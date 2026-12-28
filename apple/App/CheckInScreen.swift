import AppLogic
import Core
import Design
import Store
import SwiftUI

/// "Any of these?" with all signs in words, then None or Yes, and after Yes each sign on its own. The
/// choices never show what they lead to.
struct SignQuestions: View {
    let groups: [SignGroup]
    /// `nil` until it's answered. Empty is None.
    @Binding var signs: Set<PainSign>?
    @State private var hasSome: Bool?

    var body: some View {
        Ask("Any of these?") {
            Text(groups.sentence)
            Choice("Any of these?", yes: "Yes, something", no: "None", value: $hasSome)
        }
        .onAppear { if let signs { hasSome = !signs.isEmpty } }
        .onChange(of: hasSome) {
            // Yes isn't an answer until one of them is chosen.
            if hasSome == false { signs = [] } else if signs?.isEmpty == true { signs = nil }
        }
        if hasSome == true {
            ForEach(groups, id: \.self) { group in
                Section(group.name.title) {
                    ForEach(group.signs, id: \.self) { Toggle($0.choice, isOn: isOn($0)) }
                }
            }
        }
    }

    private func isOn(_ sign: PainSign) -> Binding<Bool> {
        Binding {
            signs?.contains(sign) == true
        } set: { isOn in
            var chosen = signs ?? []
            if isOn { chosen.insert(sign) } else { chosen.remove(sign) }
            signs = chosen.isEmpty ? nil : chosen
        }
    }
}

/// What the answers come down to, before they are saved.
struct ResultLabel: View {
    let status: PainStatus
    let runs: Bool

    var body: some View {
        Label(status.result(runs: runs), systemImage: status.state.symbol)
            .font(.title3.weight(.semibold))
            .foregroundStyle(status.state == .stop ? SurfaceStyle.stop : .mainText)
    }
}

/// The check-in for one sore spot: worst pain during the session, this morning, and the signs.
struct CheckInScreen: View {
    let spot: Known.Spot
    let asks: [CheckInAsk]
    @State private var ask: CheckInAsk
    @State private var answers: CheckInAnswers
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// The first one is chosen.
    init(spot: Known.Spot, asks: [CheckInAsk]) {
        self.spot = spot
        self.asks = asks
        _ask = State(initialValue: asks[0])
        _answers = State(initialValue: CheckInAnswers(asks[0].shown?.body))
    }

    var body: some View {
        NavigationStack {
            Form {
                if asks.count > 1 {
                    Picker("When", selection: $ask) {
                        ForEach(asks) {
                            Text($0.moment == .morning ? "This morning" : "After training").tag($0)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }
                if ask.asksDuring {
                    Ask("Worst pain \(session)") { PainScale(label: "Pain during", value: $answers.during) }
                }
                if ask.asksThisMorning {
                    Ask(ask.day == model.known.today ? "Pain this morning" : "Pain that morning") {
                        PainScale(label: "Pain in the morning", value: $answers.thisMorning)
                    }
                }
                SignQuestions(
                    groups: spot.record.issue.area.signGroups(isCheckIn: true), signs: $answers.signs
                )
                .id(ask)
                if answers.isComplete(for: ask), let status {
                    Section {
                        ResultLabel(status: status, runs: model.runs)
                    } footer: {
                        Text(status.cause.words)
                    }
                }
            }
            .onChange(of: ask) { answers = CheckInAnswers(ask.shown?.body) }
            .navigationTitle(spot.name.capitalizedFirst)
            .sheetButtons(isReady: answers.isComplete(for: ask), staysInSight: true) { model.save(save) }
        }
    }

    private func save(_ writer: Writer) throws {
        try writer.saveCheckIn(
            answers, to: ask, issue: spot.id, config: model.known.config, today: model.known.today)
    }

    private var status: PainStatus? { model.preview(save)?.spots.first { $0.id == spot.id }?.status }

    private var session: String {
        guard let workout = ask.session?.body else { return "while you trained" }
        let kind = HealthWorkout.Kind(rawValue: workout.type)?.name ?? "workout"
        let day = workout.day.date
        return day == model.known.today ? "during today's \(kind)" : "during the \(kind) on \(day.text())"
    }
}
