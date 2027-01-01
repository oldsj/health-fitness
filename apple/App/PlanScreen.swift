import AppLogic
import Core
import Design
import SwiftUI

/// The Plan tab: the race on top, then this week, day by day, with a way to move a workout.
struct PlanScreen: View {
    @State private var moving: Moving?
    @State private var opened: DayPiece?
    @State private var isSetting = false
    @Environment(AppModel.self) private var model

    private var known: Known { model.known }
    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }

    var body: some View {
        NavigationStack {
            ScrollView {
                TrainingColumns {
                    VStack(alignment: .leading, spacing: 16) {
                        ScreenTitle("Plan")
                        #if DEBUG
                            if TestData.isInvented, known.hasPlan, known.wellbeing.emergencies.isEmpty {
                                SuggestionRow(suggestion: model.suggestions.suggestion)
                                if let used = model.suggestions.used, used.canUndo {
                                    WeekUpdated(source: model.suggestions, id: used.id)
                                }
                            }
                        #endif
                        if known.hasPlan { goal }
                        if known.hasPlan, known.wellbeing.emergencies.isEmpty {
                            WeekPicture(week: model.picture(), hasList: true)
                            ChangeWeek()
                        }
                    }
                } second: {
                    VStack(alignment: .leading, spacing: 14) {
                        if known.hasPlan || !known.wellbeing.emergencies.isEmpty {
                            week
                        } else if known.needsWeek {
                            WeekWanted()
                        } else {
                            WaitingForHistory()
                        }
                        #if DEBUG
                            PlanWithClaudeLink()
                        #endif
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
            .background(.paper)
            .navigationBarTitleDisplayMode(.inline)
            #if DEBUG
                .navigationDestination(for: SuggestionRow.Destination.self) { _ in
                    SuggestionPage(source: model.suggestions, unit: unit)
                }
            #endif
        }
        .sheet(isPresented: $isSetting) { GoalSheet(race: nil) }
        .sheet(item: $opened) { DaySheet(day: $0) }
        .sheet(item: $moving) { MoveSheet(cell: $0.cell) }
    }

    // MARK: The race

    @ViewBuilder private var goal: some View {
        if let goal = model.pick.goal {
            NavigationLink {
                GoalScreen()
            } label: {
                GoalLine(goal: goal)
            }
            .buttonStyle(.plain)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let race = known.race {
                    Text("Your \(race.title(unit)) was on \(race.day.text()).").font(.headline)
                    Text("Easy days first. Then your own week comes back by itself.")
                } else {
                    Text("Race goal").font(.headline)
                }
                Button(known.race == nil ? "Add a race" : "Add another race") { isSetting = true }
                    .buttonStyle(.main)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quietFill, in: .rect(cornerRadius: 16))
        }
    }

    // MARK: The week

    @ViewBuilder private var week: some View {
        if !known.wellbeing.emergencies.isEmpty {
            Text("No training until a doctor says it's fine.").font(.headline)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("This week").sectionHeading()
                ForEach(model.pick.changes.map { WeekShift($0) }, id: \.self) {
                    Text($0.words(on: known.today))
                }
                if let noRace = model.pick.noRaceAhead { Text(noRace) }
                ForEach(known.cells(model.pick), id: \.day) { cell in
                    row(cell)
                    Divider()
                }
                if known.hasMoves {
                    Button("Put everything back") { model.save { try $0.putBackMoves(known) } }
                        .buttonStyle(TextButton())
                }
            }
        }
    }

    @ViewBuilder private func row(_ cell: WeekCell) -> some View {
        let runs = known.weekRuns.filter { $0.run.day == cell.day }
        if cell.state == .done, cell.kind.isRun, !runs.isEmpty {
            NavigationLink {
                RunsOnDay(weekday: DayPiece(cell).weekday)
            } label: {
                dayRow(cell)
                Image(systemName: "chevron.right").foregroundStyle(.quietText).accessibilityHidden(true)
            }
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 12) {
                Button {
                    opened = model.picture().days[cell.day.weekday - 1]
                } label: {
                    dayRow(cell)
                }
                .buttonStyle(.plain)
                if cell.canMove {
                    Button {
                        moving = Moving(cell: cell)
                    } label: {
                        Text("Move").frame(minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Move \(cell.day.text())'s \(cell.kind.name)")
                }
            }
            RunLinks(runs: runs)
        }
    }

    private func dayRow(_ cell: WeekCell) -> some View {
        let day = DayPiece(cell)
        return HStack(spacing: 12) {
            DayBadge(kind: day.kind, weekday: day.weekday)
            VStack(alignment: .leading, spacing: 2) {
                Text(cell.day.text()).font(.headline)
                Text(words(cell)).foregroundStyle(.quietText)
                if let then = then(cell) { Text(then).foregroundStyle(.quietText) }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .frame(minHeight: 52)
        .contentShape(.rect)
    }

    /// "Long run, 9.5 km, about 61 min"
    private func words(_ cell: WeekCell) -> String {
        if cell.kind == .race { return cell.state == .done ? "Race, done" : "Your race" }
        let piece = model.picture().days[cell.day.weekday - 1]
        if cell.kind == .lift { return piece.words }
        guard let workout = cell.workout else { return piece.words }
        return [
            workout.name, workout.length(unit),
            cell.insteadOf.map { "instead of the \($0.name)" }, cell.state == .today ? "today" : nil,
        ].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// "Then easy run, 5 km, about 32 min", on a day with two that are still ahead.
    private func then(_ cell: WeekCell) -> String? {
        guard cell.workout != nil, let second = model.pick.week[cell.day]?.second else { return nil }
        return [
            "Then \(second.workout.name.lowercased())", second.workout.length(unit),
            second.hoursAfter.map { "at least \($0) hours later" },
        ].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// The workout that the list of days is open for.
private struct Moving: Identifiable {
    let cell: WeekCell
    var id: LocalDate { cell.day }
}

extension WeekCell {
    var canMove: Bool { [.today, .planned].contains(state) && kind != .rest && kind != .race }
}

/// Every day that is left, with what a move there does or why it doesn't fit.
struct MoveSheet: View {
    let cell: WeekCell
    @State private var days: [(move: WeekMove, result: MoveResult)] = []
    @State private var problem: AppModel.Problem?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(days, id: \.move) { move, result in row(move, result) }
                } footer: {
                    Text("The two days trade places. There's as much in the week as before.")
                }
            }
            .navigationTitle("Move the \(cell.kind.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .problemAlert($problem)
        .presentationDetents([.medium, .large])
        .onAppear {
            let known = model.known!
            days = model.pick.week.days.map(\.day).filter { $0 >= known.today && $0 != cell.day }.map {
                let move = WeekMove(cell.kind, from: cell.day, to: $0)
                return (move, known.check(move))
            }
        }
    }

    @ViewBuilder private func row(_ move: WeekMove, _ result: MoveResult) -> some View {
        switch result {
        case .fits(let week, let others, let note):
            Button {
                if model.save({ try $0.move(move, to: week, model.known) }) {
                    dismiss()
                } else {
                    (problem, model.problem) = (model.problem, nil)
                }
            } label: {
                line(move.to, "checkmark", fits(others, note)).foregroundStyle(.mainText)
            }
        case .stopped(_, let text):
            line(move.to, "lock", text).foregroundStyle(.quietText)
        }
    }

    private func line(_ day: LocalDate, _ symbol: String, _ text: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(day.name(on: model.known.today).capitalizedFirst).font(.headline)
                Text(text).font(.subheadline)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(.mainText)
        }
    }

    /// "That fits. Rest moves to Thursday."
    private func fits(_ others: [WorkoutChange], _ note: String?) -> String {
        let moved = others.map { change in
            "\(change.kind == .rest ? "Rest" : "The \(change.kind.name)") moves to \(change.to?.name(on: model.known.today) ?? "another day")."
        }
        return (["That fits."] + moved + [note].compactMap(\.self)).joined(separator: " ")
    }
}
