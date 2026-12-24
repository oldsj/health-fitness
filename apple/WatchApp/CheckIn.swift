import AppLogic
import Core
import Design
import Store
import SwiftUI

/// A check-in to open.
struct SpotCheck: Identifiable {
    let spot: Known.Spot
    let ask: CheckInAsk
    var id: CheckInAsk { ask }
}

/// The check-in for one sore spot, one question on each screen. The same signs, words and results as on
/// the phone.
struct CheckIn: View {
    let spot: Known.Spot
    private let onSaved: () -> Void
    @State private var ask: CheckInAsk
    @State private var answers: CheckInAnswers
    @State private var path: [Step] = []
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Step: Hashable {
        case morning, signs, groups
        case choices(SignGroup)
        case more, result
    }

    init(spot: Known.Spot, ask: CheckInAsk, onSaved: @escaping () -> Void = {}) {
        self.spot = spot
        self.onSaved = onSaved
        _ask = State(initialValue: ask)
        _answers = State(initialValue: CheckInAnswers(ask.shown?.body))
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group { if ask.asksDuring { during } else { morning } }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .morning: morning
                    case .signs: signs
                    case .groups: groups
                    case .choices(let group): choices(group)
                    case .more: more
                    case .result: result
                    }
                }
        }
        .showsProblem(of: model)
    }

    // MARK: Numbers

    private var during: some View {
        NumberPage(
            question: "\(spot.name.capitalizedFirst), at its worst \(session)?", last: last(\.during),
            value: $answers.during
        ) {
            path.append(ask.asksThisMorning ? .morning : .signs)
        }
    }

    private var morning: some View {
        NumberPage(
            question: "\(spot.name.capitalizedFirst) \(ask.day == model.day ? "this" : "that") morning?",
            last: last(\.thisMorning), value: $answers.thisMorning
        ) { path.append(.signs) }
    }

    /// The number of the check-in before this one.
    private func last(_ answer: KeyPath<PainCheck, Stamped<Int>?>) -> Int? {
        spot.checks.last { $0.id != ask.shown?.id && $0.body[keyPath: answer] != nil }?.body[keyPath: answer]?
            .value
    }

    private var session: String {
        guard let workout = ask.session?.body else { return "while you trained" }
        let day = workout.day.date
        let kind = workout.type
        return day == model.day ? "on today's \(kind)" : "on the \(kind) \(day.name(on: model.day).onDay)"
    }

    // MARK: Signs

    private var signGroups: [SignGroup] { spot.record.issue.area.signGroups(isCheckIn: true) }

    /// The signs that were on when the check-in opened, or that were chosen in it.
    private var said: [PainSign] { (answers.signs ?? []).sorted() }

    @ViewBuilder private var signs: some View {
        if said.isEmpty {
            ScrollView {
                VStack(spacing: 8) {
                    Text("Any of these?").font(.headline)
                    Text(signGroups.sentence).font(.footnote).foregroundStyle(.secondary)
                    Button("None") { finish() }.buttonStyle(.main)
                    Button("Yes, something") { path.append(.groups) }.buttonStyle(.quiet)
                }
                .multilineTextAlignment(.center)
                .scenePadding(.horizontal)
            }
        } else {
            saidBefore
        }
    }

    /// Nothing that was said goes without the user taking it back, because it may be what stops the runs.
    private var saidBefore: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("You said").font(.headline)
                Text(said.map(\.choice).joined(separator: ". ")).font(.footnote)
                Button("Still true") { finish() }.buttonStyle(.main)
                Button("Something else too") { path.append(.groups) }.buttonStyle(.quiet)
                ForEach(said, id: \.self) { sign in
                    Button {
                        answers.takeBack(sign)
                    } label: {
                        Text("Not true: \(sign.choice)").font(.footnote)
                    }
                    .buttonStyle(.quiet)
                }
            }
            .multilineTextAlignment(.center)
            .scenePadding(.horizontal)
        }
    }

    private var groups: some View {
        List(signGroups, id: \.self) { group in
            Button(group.name == .bone ? "On the bone" : group.name.title) { path.append(.choices(group)) }
        }
    }

    /// The choices never show what they lead to.
    private func choices(_ group: SignGroup) -> some View {
        List(group.signs, id: \.self) { sign in
            Button(sign.choice) {
                answers.say(sign)
                if sign.leads(to: spot.record.issue.area) == .stop {
                    finish()
                } else {
                    path.append(.more)
                }
            }
        }
        .navigationTitle(group.name == .bone ? "On the bone" : group.name.title)
        .toolbarTitleDisplayMode(.inline)
    }

    private var more: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text(said.map(\.choice).joined(separator: ". "))
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Anything else?").font(.headline)
                Button("No, that's all") { finish() }.buttonStyle(.main)
                Button("Yes") { path = path.prefix { $0 != .groups } + [.groups] }.buttonStyle(.quiet)
            }
            .multilineTextAlignment(.center)
            .scenePadding(.horizontal)
        }
    }

    // MARK: The result

    /// Saves it at once, so that a check-in is never lost on its last screen.
    private func finish() {
        answers.sayNothingNew()
        var id: RecordID?
        let isSaved = model.save {
            id = try $0.saveCheckIn(answers, to: ask, issue: spot.id, config: model.config, today: model.day)
        }
        guard isSaved else { return }
        onSaved()
        // From here on, it is a correction of what was just saved.
        if let known = model.known, let now = known.spots.first(where: { $0.id == spot.id }),
            let saved = now.checks.first(where: { $0.id == id }), let change = now.change(saved, known)
        {
            ask = change
        }
        path.append(.result)
    }

    @ViewBuilder private var result: some View {
        if let status = model.known?.spots.first(where: { $0.id == spot.id })?.status {
            let isStop = status.state == .stop
            ScrollView {
                VStack(spacing: 8) {
                    Image(systemName: status.state.symbol).font(.title2).accessibilityHidden(true)
                    Text(status.result(runs: model.runs))
                        .font(.system(.title3, weight: .heavy).width(.expanded))
                        .accessibilityAddTraits(.isHeader)
                    if status.stopSigns.contains(.clotSigns) {
                        Text("Call a doctor now. Don't wait until tomorrow.").fontWeight(.semibold)
                    }
                    Text(status.cause.words).foregroundStyle(.mainText)
                    if isStop {
                        Text("After you've seen someone, record it on your phone.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Done") { dismiss() }
                        .buttonStyle(.main)
                        .handGestureShortcut(.primaryAction)
                    Button("Change my answers") { path = [] }.buttonStyle(.quiet)
                }
                .foregroundStyle(isStop ? SurfaceStyle.stop : .mainText)
                .multilineTextAlignment(.center)
                .scenePadding(.horizontal)
            }
            .navigationBarBackButtonHidden()
        }
    }
}

/// One question about pain, from 0 to 10. No number is chosen in advance, because a 0 that nobody gave
/// would read as "no pain".
private struct NumberPage: View {
    let question: String
    let last: Int?
    @Binding var value: Int?
    let next: () -> Void
    /// -1 is no number yet.
    @State private var turned = -1.0
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text(question)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
            HStack {
                step("minus", "Less", to: max(0, (value ?? 0) - 1))
                Text(value.map(String.init) ?? "–")
                    .font(.system(size: 48, weight: .heavy).width(.expanded).monospacedDigit())
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                step("plus", "More", to: min(10, value.map { $0 + 1 } ?? 0))
            }
            .frame(maxHeight: .infinity)
            Text(last.map { "of 10. Last time \($0)" } ?? "of 10").font(.footnote).foregroundStyle(.secondary)
            Button("Next", action: next)
                .buttonStyle(.main)
                .disabled(value == nil)
                .handGestureShortcut(.primaryAction, isEnabled: value != nil)
        }
        .scenePadding(.horizontal)
        .focusable()
        .focused($isFocused)
        .digitalCrownRotation(
            $turned, from: -1, through: 10, by: 1, sensitivity: .low, isContinuous: false,
            isHapticFeedbackEnabled: true
        )
        .onChange(of: turned) {
            let new = Int(turned.rounded())
            if new >= 0 { value = new } else if value != nil { turned = 0 }
        }
        .onAppear {
            turned = Double(value ?? -1)
            isFocused = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(question)
        .accessibilityValue(value.map { "\($0) of 10" } ?? "No answer yet")
        .accessibilityAdjustableAction { direction in
            turned = Double(min(10, max(0, (value ?? -1) + (direction == .increment ? 1 : -1))))
        }
    }

    private func step(_ symbol: String, _ name: String, to new: Int) -> some View {
        Button {
            turned = Double(new)
        } label: {
            Image(systemName: symbol).font(.title3.bold())
        }
        .buttonStyle(.quiet)
        .frame(width: 44)
        .accessibilityLabel(name)
    }
}

/// The sore spots that are open. A new one is reported under "Something feels wrong".
struct SpotsPage: View {
    let known: Known

    var body: some View {
        List {
            let spots = known.spots.filter { $0.status.state != .resolved }.sorted {
                $0.status.state > $1.status.state
            }
            if spots.isEmpty { Text("Nothing sore").foregroundStyle(.secondary) }
            if known.hasNewSoreSpot {
                Label("Something new is sore. Describe it on your phone.", systemImage: "plus.circle").font(
                    .footnote)
            }
            ForEach(spots) { spot in
                NavigationLink {
                    SpotPage(id: spot.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spot.name.capitalizedFirst)
                        Label(spot.status.state.words, systemImage: spot.status.state.symbol)
                            .font(.footnote)
                            .foregroundStyle(spot.status.state == .stop ? SurfaceStyle.stop : .quietText)
                    }
                }
            }
        }
        .navigationTitle("Sore spots")
        .toolbarTitleDisplayMode(.inline)
    }
}

/// One sore spot: where it stands, and a check-in, new or corrected.
private struct SpotPage: View {
    let id: RecordID
    @State private var asking: CheckInAsk?
    @Environment(WatchModel.self) private var model

    var body: some View {
        if let known = model.known, let spot = known.spots.first(where: { $0.id == id }) {
            let status = spot.status
            let asks = spot.asks(known, now: .now)
            List {
                VStack(alignment: .leading, spacing: 2) {
                    Text(status.state == .stop ? status.result(runs: model.runs) : status.state.words)
                        .font(.headline)
                        .foregroundStyle(status.state == .stop ? SurfaceStyle.stop : .mainText)
                    Text(status.cause.words).font(.footnote)
                }
                ForEach(asks) { ask in
                    Button(
                        asks.count == 1
                            ? "Check in" : ask.moment == .morning ? "This morning" : "After training"
                    ) { asking = ask }
                }
                if let last = spot.checks.last, let change = spot.change(last, known) {
                    Button("Change the last check-in") { asking = change }
                }
            }
            .navigationTitle(spot.name.capitalizedFirst)
            .sheet(item: $asking) { CheckIn(spot: spot, ask: $0).environment(model) }
        }
    }
}
