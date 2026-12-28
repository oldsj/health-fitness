import AppLogic
import Core
import Design
import SwiftUI

/// Setting or changing a race: which one, when and how, then whether there is enough time.
struct GoalSheet: View {
    /// The race to change. `nil` sets a new one.
    let race: RaceGoal?
    /// Straight to the verdict, for a race that turned out to be too tight.
    var showsVerdict = false
    @State private var path: [RacePlan] = []
    @State private var draft: Draft?
    @State private var problem: AppModel.Problem?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let binding = Binding($draft) {
                    GoalForm(draft: binding) { path = [model.known.plan(for: $0)] }
                } else {
                    Color.clear
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .navigationDestination(for: RacePlan.self) { plan in
                VerdictPage(plan: plan, save: save)
            }
        }
        .problemAlert($problem)
        .onAppear {
            guard draft == nil else { return }
            draft = Draft(race, today: model.known.today, unit: model.week?.distanceUnit ?? .km)
            if showsVerdict, let race { path = [model.known.plan(for: race)] }
        }
    }

    private func save(_ race: RaceGoal, _ shownRisk: String?) {
        if model.save({ try $0.setRace(race, shownRisk: shownRisk) }) {
            dismiss()
        } else {
            (problem, model.problem) = (model.problem, nil)
        }
    }
}

/// What is on the form.
private struct Draft {
    /// 0 is another distance.
    var km: Double
    /// In the user's unit.
    var other: Double?
    var date: Date
    var hasTarget: Bool
    var hours = 0
    var minutes = 50
    var seconds = 0
    /// Only once the user changed it.
    var mix: Mix?
    let setOn: LocalDate

    static let distances: [(name: String, km: Double)] = [
        ("5K", 5), ("10K", 10), ("Half marathon", 21.0975), ("Marathon", 42.195),
    ]

    init(_ race: RaceGoal?, today: LocalDate, unit: WeekSettings.DistanceUnit) {
        let known = Self.distances.first { $0.km == race?.km }?.km
        km = race == nil ? 10 : known ?? 0
        other = known == nil ? race.map { (unit.value(ofKm: $0.km) * 100).rounded() / 100 } : nil
        date = (race?.day ?? today.adding(days: 70)).date
        hasTarget = race?.targetSeconds != nil
        mix = race?.mix
        setOn = race?.setOn ?? today
        if let time = race?.targetSeconds {
            (hours, minutes, seconds) = (time / 3_600, time / 60 % 60, time % 60)
        }
    }

    /// `nil` while something is missing. Never with an accepted risk: any change asks again.
    func race(_ unit: WeekSettings.DistanceUnit) -> RaceGoal? {
        let km = km > 0 ? km : other.map(unit.km(from:)) ?? 0
        let time = hours * 3_600 + minutes * 60 + seconds
        guard km >= 1, !hasTarget || time > 0 else { return nil }
        var race = RaceGoal(
            km: km, day: LocalDate(date), targetSeconds: hasTarget ? time : nil, setOn: setOn)
        // 26.22 miles is a marathon too, and not a little more than one.
        if race.refusal == nil { race.km = min(42.195, km) }
        race.mix = mix
        return race
    }
}

private struct GoalForm: View {
    @Binding var draft: Draft
    let check: (RaceGoal) -> Void
    @Environment(AppModel.self) private var model

    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }
    private var race: RaceGoal? { draft.race(unit) }

    var body: some View {
        Page(title: "Your race", button: "Check the date", isReady: race != nil && race?.refusal == nil) {
            if let race { check(race) }
        } content: {
            Section {
                Picker("Distance", selection: $draft.km) {
                    ForEach(Draft.distances, id: \.km) { Text($0.name).tag($0.km) }
                    Text("Another one").tag(0.0)
                }
                if draft.km == 0 {
                    LabeledContent(unit == .km ? "Kilometers" : "Miles") {
                        TextField("Up to a marathon", value: $draft.other, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                }
                if let refusal = race?.refusal { Text(refusal) }
                DatePicker(
                    "Race day", selection: $draft.date, in: model.known.today.date...,
                    displayedComponents: .date)
            }
            Section {
                Picker("Aim", selection: $draft.hasTarget) {
                    Text("Just finish").tag(false)
                    Text("In a time").tag(true)
                }
                if draft.hasTarget {
                    time("Hours", $draft.hours, 0..<10)
                    time("Minutes", $draft.minutes, 0..<60)
                    time("Seconds", $draft.seconds, 0..<60)
                }
            }
            if let race, race.refusal == nil { week(race) }
        }
        // Another race or aim asks for other runs.
        .onChange(of: draft.km) { draft.mix = nil }
        .onChange(of: draft.hasTarget) { draft.mix = nil }
    }

    private func time(_ name: String, _ value: Binding<Int>, _ range: Range<Int>) -> some View {
        Picker(name, selection: value) { ForEach(range, id: \.self) { Text("\($0)").tag($0) } }
    }

    private func week(_ race: RaceGoal) -> some View {
        let mix = race.raceMix(model.known.ownMix)
        return Section {
            ForEach(Mix.named, id: \.kind) { kind, name, most in
                Stepper(
                    value: Binding(
                        get: { mix[kind] },
                        set: { count in
                            var changed = mix
                            changed[kind] = count
                            draft.mix = changed
                        }), in: 0...most
                ) {
                    LabeledContent(name, value: "\(mix[kind])").monospacedDigit()
                }
            }
            if draft.mix != nil { Button("Back to what the race asks for") { draft.mix = nil } }
        } header: {
            Text("Your week until then")
        } footer: {
            Text(mix.changed(from: model.known.ownMix) ?? "Your week already has what this race asks for.")
        }
    }
}

/// Whether there is enough time, the number behind it and the ways on.
private struct VerdictPage: View {
    let plan: RacePlan
    let save: (RaceGoal, String?) -> Void
    @State private var chosen: RaceOffer?
    /// Of the best-effort plan, with its own numbers.
    @State private var risk: String?
    @State private var closing: PastSteps.Wait?
    @Environment(AppModel.self) private var model

    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }

    var body: some View {
        ScrollViewReader { scroll in
            Page(title: title, button: button, isReady: plan.offers.isEmpty || chosen != nil) {
                if let chosen {
                    save(chosen.goal, chosen.kind == .goAhead ? risk : nil)
                } else {
                    save(plan.goal, nil)
                }
            } content: {
                Section { VerdictRows(plan: plan) }
                if let closing { Section { Text(closing.closing) } }
                if !plan.offers.isEmpty {
                    Section("The ways on") { ForEach(plan.offers, id: \.self, content: row) }
                }
            }
            // The risk has to be on screen before the button below it is tapped.
            .onChange(of: chosen) { _, offer in
                guard let offer, offer.kind == .goAhead else { return }
                withAnimation { scroll.scrollTo(offer, anchor: .top) }
            }
        }
        .onAppear {
            guard chosen == nil else { return }
            // Going ahead is never chosen for the user.
            chosen = plan.offers.first { $0.kind != .goAhead }
            closing = model.closesPick { try $0.setRace(chosen?.goal ?? plan.goal) }
            risk = plan.offers.first { $0.kind == .goAhead }
                .flatMap { model.known.plan(for: $0.goal).risk(in: unit == .km ? .km : .miles) }
        }
    }

    private var title: String {
        let name = plan.goal.title(unit).capitalizedFirst
        return switch plan.verdict {
        case .tooTight where !plan.goal.riskAccepted:
            "\(plan.goal.day.shortText()) is too soon for this one"
        default: "\(name) on \(plan.goal.day.shortText())"
        }
    }

    private var button: String {
        if let chosen { return chosen.button(unit) }
        return plan.offers.isEmpty ? "Train for it" : "Choose a way on"
    }

    private func row(_ offer: RaceOffer) -> some View {
        let isChosen = chosen == offer
        let verdict = VerdictWords(offer.verdict, isBestEffort: offer.goal.riskAccepted)
        return Button {
            chosen = offer
        } label: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(offer.title(unit)).font(.headline)
                    Label(verdict.text, systemImage: verdict.symbol).font(.subheadline)
                    if offer.kind != .goAhead {
                        Text("Longest run before it: about \(unit.text(km: offer.longestKm))")
                            .font(.subheadline).foregroundStyle(.quietText)
                    } else if isChosen, let risk {
                        Text(risk).font(.subheadline)
                        Text(
                            model.known.config.race.isFar(km: offer.goal.km, longestKm: offer.longestKm)
                                ? RacePlan.farTooShort
                                : "The plan is to finish comfortably, with walking breaks from the start."
                        )
                        .font(.subheadline).foregroundStyle(.quietText)
                    }
                }
                Spacer(minLength: 0)
                if isChosen { Image(systemName: "checkmark").bold() }
            }
            .foregroundStyle(.mainText)
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The verdict and all that is behind it.
struct VerdictRows: View {
    let plan: RacePlan
    @Environment(AppModel.self) private var model

    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }
    private var isFar: Bool {
        model.known.config.race.isFar(km: plan.goal.km, longestKm: plan.reached.longKm)
    }

    var body: some View {
        let verdict = VerdictWords(plan.verdict, isBestEffort: plan.isBestEffort)
        VStack(alignment: .leading, spacing: 6) {
            Label(verdict.text, systemImage: verdict.symbol).font(.headline)
            Text(
                plan.isBestEffort
                    ? (isFar ? RacePlan.farTooShort : "A plan to finish comfortably, with walking breaks.")
                        + " Your longest run before the race would be about \(unit.text(km: plan.reached.longKm))."
                    : plan.sentence(unit))
        }
        if let weeks = plan.weeksNeeded { Text(weeks) }
        if let better = plan.withAnotherRun, plan.verdict != .onHold {
            Text("With one more run a week it would be \(better.words.lowercased()).")
        }
        // The sentence of a race that is too tight says this itself.
        if [.thin, .onTrack].contains(plan.verdict), plan.runsLeftOut > 0 {
            Text(
                "Your free days have room for \(plan.runsAWeek) of the \(plan.runsAWeek + plan.runsLeftOut) runs a week."
            )
        }
        if let bone = plan.healingBone {
            Text("It's the bone in your \(bone.name). Until it has healed, there's no way to go ahead.")
        } else if plan.verdict != .onHold, let heldBack = plan.heldBack {
            Text("\(heldBack) slows the build-up down for now.")
        }
        if let time = plan.predicted(for: plan.goal) { Text(time) }
        if !plan.advice.isEmpty, plan.verdict != .onHold {
            VStack(alignment: .leading, spacing: 4) {
                Text("As it stands, the app advises not to start").font(.headline)
                ForEach(plan.advice, id: \.self) { Text($0.words) }
            }
        }
    }
}
