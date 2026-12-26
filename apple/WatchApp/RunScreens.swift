import AppLogic
import Core
import Design
import RunFollowing
import RunRecorder
import SwiftUI

/// A run that our own recorder records, from the countdown to the last question.
struct RunScreens: View {
    let recorder: Recorder
    @Binding var isWrong: Bool
    @Environment(WatchModel.self) private var model

    var body: some View {
        switch recorder.phase {
        case .idle, .failed: Color.black
        case .starting: Message(title: "Getting ready", text: "Allow what your watch asks for.") {}
        case .countdown(let left): Countdown(left: left, skip: recorder.skipCountdown)
        case .running:
            if let now = recorder.now { RunPages(now: now, recorder: recorder, isWrong: $isWrong) }
        case .askingToKeep(let run):
            Message(title: "Keep it?", text: keep(run)) {
                Button("Keep it") { Task { await recorder.keep() } }.buttonStyle(.main)
                Button("Drop it") { model.dropRun() }.buttonStyle(.quiet)
            }
        case .saving: Message(title: "Saving…") {}
        case .saved(let run, let isComplete): RunDone(run: run, isComplete: isComplete, recorder: recorder)
        }
    }

    private func keep(_ run: RunRecord) -> String {
        let length = run.km.map { model.config.plan.unit.text(km: $0) } ?? runClock(run.activeSeconds)
        return run.end == .lost
            ? "Your run stopped at \(length)." : "It was only \(Int(run.activeSeconds)) seconds."
    }
}

private struct Countdown: View {
    let left: Int
    let skip: () -> Void

    var body: some View {
        Button(action: skip) {
            Text("\(left)").font(.system(size: 130, weight: .heavy)).monospacedDigit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Starts in \(left). Start now")
    }
}

/// The piece goes in, then the sore spots, then how hard it was.
private struct RunDone: View {
    let run: RunRecord
    let isComplete: Bool
    let recorder: Recorder
    @State private var isIn = false
    @State private var checking: SpotCheck?
    @State private var asksLater = false
    @State private var asksEffort = false
    @Environment(WatchModel.self) private var model

    var body: some View {
        Group {
            if asksEffort { effort } else { done }
        }
        .sheet(item: $checking) { CheckIn(spot: $0.spot, ask: $0.ask).environment(model) }
        .task {
            // One moment with the open place, so that the piece is seen going in.
            try? await Task.sleep(for: .seconds(0.4))
            withAnimation(.pieceDrop) { isIn = true }
            await model.refresh()
        }
    }

    private var day: DayPiece {
        DayPiece(Weekday(rawValue: model.day.weekday)!, run.kind.piece, state: .today)
    }

    private var done: some View {
        ScrollView {
            VStack(spacing: 6) {
                FlatPlace(day: day, isIn: isIn).frame(height: 76)
                Text(length).font(.system(.title3, weight: .heavy)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(result).font(.footnote).foregroundStyle(.secondary)
                if let check {
                    Button("Check your \(check.spot.name)") { checking = check }.buttonStyle(.main)
                    Button("Later") { asksLater = true }.buttonStyle(.quiet)
                } else {
                    Button(asksHowHard ? "How hard was it?" : "Done") {
                        if asksHowHard { asksEffort = true } else { finish() }
                    }
                    .buttonStyle(
                        MainButton(fill: AnyShapeStyle(run.kind.piece.color), ink: run.kind.piece.ink)
                    )
                    .handGestureShortcut(.primaryAction)
                }
                ForEach(notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .scenePadding(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var effort: some View {
        ScrollView {
            VStack(spacing: 5) {
                Text("How hard was it?").font(.headline)
                ForEach([3, 6, 8, 10], id: \.self) { effort in
                    Button(words(effort)) {
                        Task {
                            try? await recorder.rate(run, effort: effort)
                            finish()
                        }
                    }
                    .buttonStyle(QuietButton(minHeight: 40))
                }
            }
            .scenePadding(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func words(_ effort: Int) -> String {
        switch effort {
        case 3: "Easy"
        case 6: "Fairly hard"
        case 8: "Hard"
        default: "All I had"
        }
    }

    private func finish() {
        recorder.done()
        Task { await model.refresh() }
    }

    private var asksHowHard: Bool {
        isComplete && run.end != .feltWrong && [.quality, .race].contains(run.kind)
    }

    private var length: String {
        [run.km.map { model.config.plan.unit.text(km: $0) }, runClock(run.activeSeconds)].compactMap(\.self)
            .joined(separator: " in ")
    }

    /// "4 of 5 hard parts done."
    private var result: String {
        let hard = run.parts.filter(\.part.role.isFast)
        let whole = hard.count { $0.result == .done || $0.result == .added }
        if run.end == .feltWrong || hard.isEmpty {
            return run.end == .done && !run.parts.isEmpty ? "The whole run." : "It counts as what you ran."
        }
        return whole == hard.count && run.end == .done
            ? "All \(whole) hard parts done." : "\(whole) of \(planned(hard)) hard parts done."
    }

    private func planned(_ hard: [PartResult]) -> Int { max(hard.count, hard.map(\.part.of).max() ?? 0) }

    private var notes: [String] {
        [
            model.known?.wellbeing.isIll == true
                ? "Rest until it passes, and tell the app when you're better." : nil,
            model.known?.hasNewSoreSpot == true ? "Describe the sore spot on your phone when you can." : nil,
            isComplete ? nil : "Not all of it is saved yet. The app tries again.",
            recorder.isWithoutLocation ? "Without a route, because the app can't use your location." : nil,
            recorder.wasEndedBySystem ? "Another app started a workout, which ended this one." : nil,
        ].compactMap(\.self)
    }

    /// The first sore spot that nobody has asked about since the start of the run. The one that the user
    /// stopped for comes before the others.
    private var check: SpotCheck? {
        guard let known = model.known, !asksLater else { return nil }
        let sore = known.spots.filter { $0.id == model.soreOnRun }
        let others = known.spots.filter { $0.id != model.soreOnRun && $0.status.area.affectsRunning }
        for spot in sore + others where spot.status.state != .resolved {
            let isChecked = spot.checks.contains {
                $0.body.moment == .afterSession && ($0.body.during?.at.date ?? .distantPast) >= run.startedAt
            }
            // Health may not have the run yet. Then the check-in finds it later.
            let asks = spot.asks(known, runStarted: run.startedAt, now: .now)
            if !isChecked, let ask = asks.first(where: { $0.moment == .afterSession }) {
                return SpotCheck(spot: spot, ask: ask)
            }
        }
        return nil
    }
}

/// Before the first run, so that nobody is surprised by what the watch asks.
struct BeforeFirstRun: View {
    let goOn: () -> Void
    let notNow: () -> Void

    var body: some View {
        Message(
            title: "Your first run",
            text:
                "Your watch now asks for two things: to save the run in Health, and to use your location for its route. The route goes to Health and nowhere else."
        ) {
            Button("Go on", action: goOn).buttonStyle(.main)
            Button("Not now", action: notNow).buttonStyle(.quiet)
        }
    }
}
