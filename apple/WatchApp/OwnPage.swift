import AppLogic
import Core
import Design
import Store
import SwiftUI

/// Today as long as there is no pick: what it waits for, what can be recorded all the same, how far, and what
/// stops it.
struct OwnPage: View {
    let known: Known
    let own: OwnWorkouts
    @State private var isStarting = false
    /// Before the first lift: what the screen said when it was tapped.
    @State private var asking: WatchModel.LiftOnScreen?
    @State private var checking: SpotCheck?
    @Environment(WatchModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text(title)
                    .font(.system(.headline, weight: .heavy).width(.expanded))
                    .accessibilityAddTraits(.isHeader)
                if known.needsWeek { small("On your phone, say what you want in it.") }
                if known.waitsForServer {
                    // Short, so that the first button is in sight on the smallest watch.
                    small("Your phone is still getting sore spots.")
                } else if let wait = known.waitForPlan {
                    small(wait.words.capitalizedFirst)
                }
                if model.hasChanged { small("Today has changed. Look again before you start.") }
                ForEach(own.safety ?? [], id: \.self) { small($0) }
                if model.runs { run }
                if model.lifting.next != nil || known.config.plan.mix.lift > 0 || !known.hasWeek { lift }
                if let (spot, ask) = known.spotToAskAbout(now: .now) {
                    Button(
                        ask.moment == .afterSession ? "Check your \(spot.name)" : "How is your \(spot.name)?"
                    ) {
                        checking = SpotCheck(spot: spot, ask: ask)
                    }
                    .buttonStyle(.quiet)
                }
                if let hint = known.lastUpdate
                    ?? (known.needsWeek || known.waitsForServer
                        ? nil : "Your phone can bring in what is older.")
                {
                    small(hint).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .scenePadding(.horizontal)
        }
        .disabled(isStarting)
        .navigationTitle(Weekday(rawValue: known.today.weekday)!.short)
        .toolbarTitleDisplayMode(.inline)
        .sheet(item: $checking) { CheckIn(spot: $0.spot, ask: $0.ask).environment(model) }
        .sheet(isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            LiftAccess(lifting: model.lifting) {
                guard let shown = asking else { return }
                asking = nil
                model.startLift(shown)
            }
        }
    }

    private var title: String {
        if known.waitsForServer { return "No suggestion yet" }
        return known.needsWeek ? "Your week is open" : "Waiting for your history"
    }

    @ViewBuilder private var run: some View {
        if own.race != nil || own.run != nil {
            if let advice = own.runAdvice { small(advice.text) }
            if model.couldNotStart {
                small(model.starter.byHand)
            } else {
                let start = own.race == nil ? "Start a run" : "Start your race"
                if own.runAdvice == nil {
                    Button(start) { self.start(isIndoor: false) }
                        .buttonStyle(.main)
                        .handGestureShortcut(.primaryAction)
                } else {
                    Button("\(start) anyway") { self.start(isIndoor: false) }.buttonStyle(.quiet)
                }
            }
            if let run = own.run {
                small(["Up to \(model.unit.limit(km: run.mostKm)) today"] + run.words)
                if let most = run.maxHeartRate { small("Heart rate under \(most)") }
            } else if let race = own.race?.run {
                small([model.unit.text(km: race.km)] + (race.noHills ? ["no hills"] : []))
            }
            if !model.couldNotStart, own.race == nil {
                Button {
                    start(isIndoor: true)
                } label: {
                    Text("On a treadmill").font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        if let note = own.runNote { small(note.text) }
    }

    @ViewBuilder private var lift: some View {
        if let next = model.lifting.next {
            if next.canStart {
                let advice = own.liftAdvice
                // The same words once.
                if let advice, !model.runs || advice.text != own.runAdvice?.text { small(advice.text) }
                Button("Start \(next.name)\(advice == nil ? "" : " anyway")", action: startLift)
                    .buttonStyle(.quiet)
            }
            ForEach([next.summary] + next.notes + [next.safetyBars].compactMap(\.self), id: \.self) {
                small($0)
            }
        } else if let note = own.liftNote {
            // The same words once.
            if !model.runs || note.text != own.runNote?.text { small(note.text) }
        } else {
            small("Add your workouts on your phone")
        }
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
    }
    private func small(_ parts: [String]) -> some View { small(parts.joined(separator: ", ")) }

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
}
