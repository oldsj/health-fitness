import AppLogic
import Core
import Design
import Store
import SwiftUI

/// Another workout for today. One tap each, and it never asks why.
///
/// A tap shows what happens to the rest of the week. Closing the sheet keeps the choice, and Undo goes
/// back to the list.
struct ChangeToday: View {
    let onVisit: (Known.Spot) -> Void

    private struct Chosen {
        /// `nil` goes back to the app's own pick.
        var choice: Core::Choice?
        var result: Recommendation
        var note: String?
    }

    @State private var chosen: Chosen?
    /// A harder one, before it is confirmed.
    @State private var harder: Option?
    @State private var showsMore = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var pick: Recommendation { model.pick }
    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }

    var body: some View {
        NavigationStack {
            List {
                if let chosen {
                    result(chosen)
                } else if let harder {
                    confirm(harder)
                } else {
                    choices
                }
            }
            .navigationTitle(chosen == nil ? "Change today" : "Today")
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
            if pick.isByHand {
                let own = model.known.decide(choosing: nil)
                row("Back to the app's pick", line(own.pick), own.pick.kind) { choose(nil) }
            }
            ForEach(pick.alternatives, id: \.self) { option in
                row(option.choice.isLight ? "Easier" : option.workout.name, line(option), option.choice.kind)
                {
                    choose(option)
                }
            }
            if !pick.somethingElse.isEmpty {
                DisclosureGroup("Something else", isExpanded: $showsMore) {
                    ForEach(pick.somethingElse, id: \.self) { option in
                        let isHarder = isHarder(option)
                        row(
                            isHarder ? "Harder than today's pick" : option.workout.name,
                            isHarder ? "\(option.workout.name), \(line(option))" : line(option),
                            option.choice.kind
                        ) {
                            if isHarder, model.warnedOn != model.known.today {
                                harder = option
                            } else {
                                choose(option)
                            }
                        }
                    }
                }
            }
            if pick.pick.kind != .rest {
                row("Not today", "Rest", .rest) {
                    chosen = Chosen(
                        choice: .notToday, result: model.known.decide(choosing: .notToday), note: nil)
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

    /// "Light lift, 40 min. Skip anything that works your knee"
    private func line(_ option: Option) -> String {
        (option.choice.isLight ? "\(option.workout.name), " : "") + line(option.workout)
    }

    private func line(_ workout: Core::Workout) -> String {
        guard workout.kind != .rest else { return "Rest" }
        let avoid = workout.lift?.avoid.map { ". Skip anything that works your \($0.name)" } ?? []
        return workout.length(unit) + avoid.joined()
    }

    private func ruledOut(_ spot: Known.Spot) -> String {
        guard spot.status.area.affectsRunning else { return "No lifts that load it" }
        if model.runs { return "No runs" }
        return model.week.map { $0.mix.ride > 0 } == true ? "No rides" : "No lifts that load it"
    }

    private func isHarder(_ option: Option) -> Bool {
        option.choice.kind.isHardRun && !pick.pick.kind.isHardRun
    }

    // MARK: A harder one

    private func confirm(_ option: Option) -> some View {
        Section {
            Text(pick.reason.text).font(.headline)
            if let note = option.note, note.text != pick.reason.text { Text(note.text) }
            Button(pick.pick.kind == .rest ? "Rest today" : "Keep the \(pick.pick.name.lowercased())") {
                dismiss()
            }
            Button("Do the \(option.workout.name.lowercased())") {
                model.warnedOn = model.known.today
                harder = nil
                choose(option)
                chosen?.note = nil
            }
        }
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
                    if today.kind != .rest { Text(line(today)).foregroundStyle(.quietText) }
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
