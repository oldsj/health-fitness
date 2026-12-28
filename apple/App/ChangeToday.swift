import AppLogic
import Core
import Design
import Store
import SwiftUI

/// Another workout for today, or one more. One tap each, and it never asks why.
///
/// A tap shows what happens to the rest of the week. Closing the sheet keeps the choice, and Undo goes
/// back to the list.
struct ChangeToday: View {
    let onVisit: (Known.Spot) -> Void
    /// A new sore spot, which holds back every run until then.
    let onDescribe: () -> Void

    private struct Chosen {
        /// `nil` goes back to the app's own pick.
        var choice: Core::Choice?
        var result: Recommendation
        var note: String?
    }

    @State private var chosen: Chosen?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var pick: Recommendation { model.pick }
    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }

    var body: some View {
        NavigationStack {
            List {
                if let chosen {
                    result(chosen)
                } else {
                    choices
                }
            }
            .navigationTitle(chosen != nil ? "Today" : pick.isDone ? "Another workout" : "Change today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if chosen != nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Undo") { chosen = nil } }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        .onDisappear {
            guard let chosen else { return }
            model.save { try $0.choose(chosen.choice, insteadOf: pick, model.known) }
        }
    }

    // MARK: The list

    @ViewBuilder private var choices: some View {
        let stops = model.known.spots.filter { $0.status.state == .stop }
        if !stops.isEmpty {
            Section {
                ForEach(stops) { spot in
                    Label {
                        Text(
                            """
                            \(ruledOut(spot)) until someone has looked at your \(spot.name) and you've recorded \
                            it here.
                            """)
                    } icon: {
                        Image(systemName: "hand.raised.fill").foregroundStyle(.stop)
                    }
                }
            }
        }
        Section {
            if pick.isExtra == true {
                row("That's it for today", "Nothing more", .rest) { choose(nil) }
            } else if pick.isByHand {
                let own = model.known.decide(choosing: nil)
                row("Back to the app's pick", own.pick.line(unit), own.pick.kind) { choose(nil) }
            }
            ForEach(pick.alternatives, id: \.self) { option in
                if option.choice.isLight {
                    row("Easier", "\(option.name), \(line(option))", option.choice.kind) { choose(option) }
                } else {
                    row(option)
                }
            }
            if pick.pick.kind != .rest, pick.isExtra != true {
                row("Not today", "Rest", .rest) {
                    chosen = Chosen(
                        choice: .notToday, result: model.known.decide(choosing: .notToday), note: nil)
                }
            }
        }
        if let own = pick.yourOwn {
            Section("Your own") { ForEach(own, id: \.self) { row($0) } }
        }
        if !pick.somethingElse.isEmpty {
            Section("Something else") { ForEach(pick.somethingElse, id: \.self) { row($0) } }
        }
        if !pick.whyMissing.isEmpty {
            Section {
                ForEach(pick.whyMissing, id: \.self) {
                    Text($0).font(.subheadline).foregroundStyle(.quietText)
                }
                if model.known.hasNewSoreSpot {
                    Button("Describe the sore spot") {
                        dismiss()
                        onDescribe()
                    }
                }
            }
        }
        if !stops.isEmpty {
            Section {
                ForEach(stops) { spot in
                    Button(stops.count == 1 ? "I saw someone" : "I saw someone about my \(spot.name)") {
                        dismiss()
                        onVisit(spot)
                    }
                }
            }
        }
    }

    private func row(_ option: Option) -> some View {
        row(option.name, line(option), option.choice.kind) { choose(option) }
    }

    private func row(
        _ title: String, _ line: String, _ kind: WorkoutKind, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                IconShape(kind.piece).fill(.mainText).frame(width: 26, height: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(line).font(.subheadline).foregroundStyle(.quietText)
                }
            }
            .foregroundStyle(.mainText)
        }
    }

    private func line(_ option: Option) -> String { option.line(unit, on: model.known.today) }

    private func ruledOut(_ spot: Known.Spot) -> String {
        if spot.status.isPossibleClot { return "No training" }
        guard spot.status.area.affectsRunning else { return "No lifts that load it" }
        if model.runs { return "No runs" }
        return model.week.map { $0.mix.ride > 0 } == true ? "No rides" : "No lifts that load it"
    }

    // MARK: What it does

    private func choose(_ option: Option?) {
        chosen = Chosen(
            choice: option?.choice, result: model.known.decide(choosing: option?.choice),
            note: option?.note?.text)
    }

    @ViewBuilder private func result(_ chosen: Chosen) -> some View {
        let today = chosen.result.pick
        Section {
            HStack(spacing: 14) {
                IconShape(today.kind.piece).fill(.mainText).frame(width: 34, height: 34)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(today.name).font(.title2.weight(.bold))
                    if today.kind != .rest { Text(today.line(unit)).foregroundStyle(.quietText) }
                }
            }
            if let note = chosen.note { Text(note) }
        }
        Section("The rest of the week") {
            let shifts = chosen.result.shifts(from: pick)
            if shifts.isEmpty { Text("It stays as it is.") }
            ForEach(shifts, id: \.self) { Text($0.words(on: model.known.today)) }
        }
    }
}
