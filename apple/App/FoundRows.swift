import AppLogic
import Core
import Design
import Store
import SwiftUI

/// Counts by kind and, with runs in the week, what the app makes of them.
struct FoundRows: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    private var known: Known { model.known }
    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }
    /// In the days that the pick looks at.
    private func recent(_ workouts: [Saved<Store::Workout>]) -> [Saved<Store::Workout>] {
        workouts.filter { $0.body.day.date >= known.log.from ?? $0.body.day.date }
    }

    var body: some View {
        let workouts = recent(known.workouts)
        if known.workouts.isEmpty, known.leftOut.isEmpty {
            Section {
                Text("No data found. Check permissions.").font(.headline)
                Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                Button("Look again") { Task { await model.readHealth(asking: true) } }
                    .disabled(model.reading != nil)
            } footer: {
                Text(
                    """
                    In the Health app, tap your picture, then Apps. Health never tells an app whether it may read, \
                    so this can also mean that there are no workouts yet.
                    """)
            }
        } else {
            Section {
                ForEach(HealthWorkout.Kind.allCases, id: \.self) { kind in
                    let count = workouts.count { $0.body.type == kind.rawValue }
                    if count > 0 { LabeledContent(kind.name.capitalizedFirst + "s", value: "\(count)") }
                }
                if known.copies > 0 {
                    LabeledContent("Saved by two apps, counted once", value: "\(known.copies)")
                }
                if !model.hasHealthQuestion {
                    LabeledContent(
                        "Nights of sleep", value: known.nights.map { "\($0.count)" } ?? "None found")
                }
            } footer: {
                if let from = known.log.from {
                    Text(
                        "Since \(from.text())."
                            + (model.local.health.isShort(in: .current)
                                ? " Older workouts weren't shared. You can change that in the Health app."
                                : ""))
                }
            }
            older
            Section { NavigationLink("Everything else from Apple Health") { HealthKindsScreen() } }
        }
        if model.runs {
            if LongestRunQuestion.isNeeded(model) { longestRun }
            if let running = model.pick.facts.running {
                Section("Running") { RunningRows(running: running) }
            }
            runs
        }
    }

    /// What charts and records are made from. It grows while it is on screen.
    @ViewBuilder private var older: some View {
        let to = model.readingBackTo
        if let older = model.olderData, older.workouts + older.nights > 0 || to != nil {
            Section {
                LabeledContent("Older workouts", value: "\(older.workouts)")
                if older.nights > 0 { LabeledContent("Older nights", value: "\(older.nights)") }
            } footer: {
                if let to {
                    Text("Reading older history: back to \(to.monthText()). You can go on meanwhile.")
                } else if let from = older.from {
                    Text("Back to \(from.date.longText()). These don't change today's pick.")
                }
            }
        }
    }

    private var longestRun: some View {
        Ask("What was your longest run this month?") { LongestRunRows() }
    }

    @ViewBuilder private var runs: some View {
        let runs = recent(known.workouts + known.leftOut).filter { $0.body.type == "run" }
            .sorted { $0.body.startedAt > $1.body.startedAt }
        if !runs.isEmpty {
            Section {
                ForEach(runs, id: \.id, content: row)
            } header: {
                Text("Runs")
            } footer: {
                Text(
                    """
                    Tap a run that was a race, that has a wrong distance, or that isn't yours. A race or a wrong \
                    distance doesn't count toward the most to run.
                    """
                )
            }
        }
    }

    private func row(_ run: Saved<Store::Workout>) -> some View {
        let isRace = known.races.contains(run.id)
        let isLeftOut = known.leftOut.contains { $0.id == run.id }
        let isWrong = known.wrongDistance.contains(run.id)
        return Menu {
            if !isLeftOut {
                Button(isRace ? "It wasn't a race" : "It was a race") {
                    set(Question.wasRace, !isRace, run.id)
                }
                Button(isWrong ? "The distance is right" : "The distance isn't right") {
                    set(Question.wrongDistance, !isWrong, run.id)
                }
            }
            Button(isLeftOut ? "Count it again" : "Leave it out") {
                set(Question.leftOut, !isLeftOut, run.id)
            }
        } label: {
            LabeledContent {
                Text(
                    [run.body.km.map(unit.text), run.body.activeMin.map { "\(Int($0)) min" }]
                        .compactMap(\.self).joined(separator: ", "))
            } label: {
                Text(run.body.day.date.text()).foregroundStyle(.mainText).strikethrough(isLeftOut)
                if isRace { Text("Race") }
                if isWrong, !isLeftOut { Text("Distance isn't right") }
                if isLeftOut { Text("Left out") }
            }
        }
    }

    private func set(_ question: String, _ isTrue: Bool, _ run: RecordID) {
        model.save { try $0.answer(question, .bool(isTrue), on: known.today, about: run) }
    }
}
