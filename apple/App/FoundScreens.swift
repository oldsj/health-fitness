import AppLogic
import Core
import Design
import Store
import SwiftUI

/// The last part of setup: asks for Health, reads it, shows what it found, and then the first week.
struct HealthSetup: View {
    private enum Step { case health, found, week }

    @State private var step = Step.health
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            switch step {
            case .found:
                Page(title: "What I found") {
                    step = .week
                } content: {
                    FoundRows()
                }
            case .week:
                Page(
                    title: "Your first week",
                    note:
                        "It starts today. The app lays out the days ahead again every day, from what you did.",
                    button: "Start", action: model.finishSetup
                ) {
                    Section { WeekPicture(week: model.picture()).padding(.vertical, 8) }
                }
            case .health:
                Page(
                    title: "Your workouts and sleep",
                    note: """
                        The app reads workouts, sleep, heart rate and its variability, distance and effort from \
                        Apple Health, to know what you've done and how you've recovered. All of it stays on this \
                        phone.
                        """,
                    button: model.reading == nil ? "Continue" : "Reading…",
                    isReady: model.reading == nil
                ) {
                    Task {
                        await model.readHealth(asking: true)
                        step = .found
                    }
                } content: {
                    Section {
                        if let reading = model.reading {
                            ProgressView(value: reading) {
                                Text(
                                    "Reading the last \(HealthImport.months) months. Everything older follows while you go on."
                                )
                            }
                        } else {
                            Text("Choose all data, not only the last 30 days.")
                        }
                    }
                }
            }
        }
    }
}

/// Counts by kind and, with runs in the week, what the app makes of them.
struct FoundRows: View {
    @State private var longest: Double?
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
        }
        if model.runs {
            if known.log.needsLongestRun(on: known.today) { longestRun }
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
                    Text(
                        "Reading everything older, back to \(to.longText()) so far. You can go on meanwhile.")
                } else if let from = older.from {
                    Text("Back to \(from.date.longText()). These don't change today's pick.")
                }
            }
        }
    }

    private var longestRun: some View {
        Ask("What was your longest run this month?") {
            HStack {
                TextField("Distance", value: $longest, format: .number).keyboardType(.decimalPad)
                Text(unit.symbol).foregroundStyle(.quietText)
                Button("Save") { save(longest.map(unit.km(from:)) ?? 0) }.disabled(longest ?? 0 <= 0)
            }
            Button("I haven't run") { save(0) }
        }
    }

    private func save(_ km: Double) {
        model.save { try $0.answer(Question.longestRunKm, .number(km), on: known.today) }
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
                    "Tap a run that was a race, or that isn't yours. A race doesn't count toward the most to run."
                )
            }
        }
    }

    private func row(_ run: Saved<Store::Workout>) -> some View {
        let isRace = known.races.contains(run.id)
        let isLeftOut = known.leftOut.contains { $0.id == run.id }
        return Menu {
            if !isLeftOut {
                Button(isRace ? "It wasn't a race" : "It was a race") {
                    set(Question.wasRace, !isRace, run.id)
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
                if isLeftOut { Text("Left out") }
            }
        }
    }

    private func set(_ question: String, _ isTrue: Bool, _ run: RecordID) {
        model.save { try $0.answer(question, .bool(isTrue), on: known.today, about: run) }
    }
}
