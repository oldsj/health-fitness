import AppLogic
import Core
import Store
import SwiftUI

/// Another workout for today. A tap chooses it and shows what it does to the rest of the week.
struct ChangePage: View {
    let known: Known
    let pick: Recommendation
    @State private var sheet: Sheet?
    @Environment(WatchModel.self) private var model

    /// One sheet whose content changes, so that a confirmed harder one goes on to what it does.
    private enum Sheet: Identifiable {
        case harder(Option)
        case chosen(Chosen)
        var id: Int { 0 }
    }

    private struct Chosen {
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
            if pick.isByHand {
                let own = known.decide(choosing: nil)
                row("Back to the app's pick", own.pick) { choose(nil, own, nil) }
            }
            ForEach(pick.alternatives, id: \.self) { option in
                row(option.choice.isLight ? "Easier" : option.workout.name, option.workout) { choose(option) }
            }
            ForEach(pick.somethingElse, id: \.self) { option in
                let isHarder = option.choice.kind.isHardRun && !pick.pick.kind.isHardRun
                row(
                    isHarder ? "Harder: \(option.workout.name.lowercased())" : option.workout.name,
                    option.workout
                ) {
                    if isHarder, model.warnedOn != known.today {
                        sheet = .harder(option)
                    } else {
                        choose(option)
                    }
                }
            }
            if pick.pick.kind != .rest {
                Button("Not today") { choose(.notToday, known.decide(choosing: .notToday), nil) }
            }
        }
        .navigationTitle("Change today")
        .toolbarTitleDisplayMode(.inline)
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .harder(let option): confirm(option)
                case .chosen(let chosen): result(chosen)
                }
            }
            .showsProblem(of: model)
        }
    }

    private func row(_ title: String, _ workout: Core::Workout, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(line(workout)).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func line(_ workout: Core::Workout) -> String {
        guard workout.kind != .rest else { return "Rest" }
        let name = workout.isLight ? "\(workout.name), " : ""
        let avoid = workout.lift?.avoid.map { ". Skip anything that works your \($0.name)" } ?? []
        return name + workout.length(model.unit) + avoid.joined()
    }

    private func ruledOut(_ spot: Known.Spot) -> String {
        guard spot.status.area.affectsRunning else { return "No lifts that load it" }
        return model.runs ? "No runs" : "Nothing that loads it"
    }

    private func choose(_ option: Option) {
        choose(option.choice, known.decide(choosing: option.choice), option.note?.text)
    }

    /// The rules go through it again when it is saved, so a choice never brings back what they rule out.
    private func choose(_ choice: Core::Choice?, _ result: Recommendation, _ note: String?) {
        let new = Chosen(before: known.choice, result: result, shifts: result.shifts(from: pick), note: note)
        if model.save({ try $0.choose(choice, insteadOf: pick, known) }) { sheet = .chosen(new) }
    }

    private func result(_ chosen: Chosen) -> some View {
        let workout = chosen.result.pick
        return List {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workout.name).font(.headline)
                    if workout.kind != .rest { Text(line(workout)).font(.footnote) }
                }
                if let note = chosen.note { Text(note).font(.footnote) }
            }
            Section("The rest of the week") {
                if chosen.shifts.isEmpty { Text("It stays as it is.") }
                ForEach(chosen.shifts, id: \.self) { Text($0.words(on: known.today)) }
            }
            .font(.footnote)
            Button("Undo") {
                guard let known = model.known, let pick = model.pick else { return }
                if model.save({ try $0.choose(chosen.before, insteadOf: pick, known) }) { sheet = nil }
            }
        }
    }

    private func confirm(_ option: Option) -> some View {
        Message(title: "Harder than today's pick", text: pick.reason.text) {
            if let note = option.note, note.text != pick.reason.text { Text(note.text).font(.footnote) }
            Button(pick.pick.kind == .rest ? "Rest today" : "Keep the \(pick.pick.name.lowercased())") {
                sheet = nil
            }
            .buttonStyle(.main)
            Button("Do the \(option.workout.name.lowercased())") {
                model.warnedOn = known.today
                choose(option)
            }
            .buttonStyle(.quiet)
        }
    }
}
