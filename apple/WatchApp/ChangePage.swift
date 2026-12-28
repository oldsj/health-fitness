import AppLogic
import Core
import Store
import SwiftUI

/// Another workout for today. A tap chooses it and shows what it does to the rest of the week.
struct ChangePage: View {
    let known: Known
    let pick: Recommendation
    /// Starts what was just chosen, if today still is what the sheet said.
    let onStart: (PickOnScreen) -> Void
    @State private var chosen: Chosen?
    @State private var starting: PickOnScreen?
    @Environment(WatchModel.self) private var model

    private struct Chosen: Identifiable {
        var id: Int { 0 }
        /// What was chosen before, for Undo.
        let before: Core::Choice?
        let result: Recommendation
        let shifts: [WeekShift]
        let note: String?
    }

    var body: some View {
        List {
            ForEach(known.spots.filter { $0.status.state == .stop }) { spot in
                Label {
                    Text("\(ruledOut(spot)) until someone has looked at your \(spot.name).")
                } icon: {
                    Image(systemName: "hand.raised.fill").foregroundStyle(.stop)
                }
                .font(.footnote)
            }
            if pick.isExtra == true {
                Button("That's it for today") { choose(nil, known.decide(choosing: nil), nil) }
            } else if pick.isByHand {
                let own = known.decide(choosing: nil)
                row("Back to the app's pick", own.pick.line(model.unit)) { choose(nil, own, nil) }
            }
            ForEach(pick.alternatives, id: \.self) { option in
                if option.choice.isLight {
                    row("Easier", "\(option.name), \(line(option))") { choose(option) }
                } else {
                    row(option)
                }
            }
            if let own = pick.yourOwn {
                Section("Your own") { ForEach(own, id: \.self) { row($0) } }
            }
            if !pick.somethingElse.isEmpty {
                Section("Something else") { ForEach(pick.somethingElse, id: \.self) { row($0) } }
            }
            ForEach(pick.whyMissing, id: \.self) { Text($0).font(.footnote) }
            if !pick.whyMissing.isEmpty, known.hasNewSoreSpot {
                Text("Describe the sore spot on your phone.").font(.footnote)
            }
            if pick.pick.kind != .rest, pick.isExtra != true {
                Button("Not today") { choose(.notToday, known.decide(choosing: .notToday), nil) }
            }
        }
        .navigationTitle(pick.isDone ? "Another workout" : "Change today")
        .toolbarTitleDisplayMode(.inline)
        .sheet(item: $chosen) {
            if let starting { onStart(starting) }
            starting = nil
        } content: {
            result($0).showsProblem(of: model)
        }
    }

    private func row(_ option: Option) -> some View {
        row(option.name, line(option)) { choose(option) }
    }

    private func line(_ option: Option) -> String { option.line(model.unit, on: known.today) }

    private func row(_ title: String, _ line: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(line).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func ruledOut(_ spot: Known.Spot) -> String {
        if spot.status.isPossibleClot { return "No training" }
        guard spot.status.area.affectsRunning else { return "No lifts that load it" }
        return model.runs ? "No runs" : "Nothing that loads it"
    }

    private func choose(_ option: Option) {
        choose(option.choice, known.decide(choosing: option.choice), option.note?.text)
    }

    /// The rules go through it again when it is saved, so a choice never brings back what they rule out.
    private func choose(_ choice: Core::Choice?, _ result: Recommendation, _ note: String?) {
        let new = Chosen(before: known.choice, result: result, shifts: result.shifts(from: pick), note: note)
        if model.save({ try $0.choose(choice, insteadOf: pick, known) }) { chosen = new }
    }

    private func result(_ chosen: Chosen) -> some View {
        let workout = chosen.result.pick
        return List {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workout.name).font(.headline)
                    if workout.kind != .rest { Text(workout.line(model.unit)).font(.footnote) }
                }
                if let note = chosen.note { Text(note).font(.footnote) }
            }
            if canStart {
                if model.pick?.onScreen == chosen.result.onScreen {
                    Button("Start") { (starting, self.chosen) = (chosen.result.onScreen, nil) }
                } else {
                    Text("Today has changed. Look again before you start.").font(.footnote)
                }
            }
            Section("The rest of the week") {
                if chosen.shifts.isEmpty { Text("It stays as it is.") }
                ForEach(chosen.shifts, id: \.self) { Text($0.words(on: known.today)) }
            }
            .font(.footnote)
            Button("Undo") {
                guard let known = model.known, let pick = model.pick else { return }
                if model.save({ try $0.choose(chosen.before, insteadOf: pick, known) }) { self.chosen = nil }
            }
        }
    }

    /// Not a ride or a walk, which don't start in this app.
    private var canStart: Bool {
        // While the Workout app has a run, a start would wait and then come as a surprise.
        guard let pick = model.pick, !pick.isDone, !model.isOutOnRun else { return false }
        return pick.pick.kind.isRun || model.lifting.next?.canStart == true
    }
}
