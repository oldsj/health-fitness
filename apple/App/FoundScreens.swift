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
                    title: "Your workouts",
                    note: """
                        The app reads workouts, heart rate, distance and effort from Apple Health, to know what \
                        you've done. All of it stays on this phone.
                        """,
                    button: model.monthsRead == nil ? "Continue" : "Reading…",
                    isReady: model.monthsRead == nil
                ) {
                    Task {
                        await model.readHealth(asking: true)
                        step = .found
                    }
                } content: {
                    Section {
                        if let months = model.monthsRead {
                            ProgressView(value: Double(months), total: Double(HealthImport.months)) {
                                Text("Reading the last \(HealthImport.months) months, newest first")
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

    var body: some View {
        if known.workouts.isEmpty, known.leftOut.isEmpty {
            Section {
                Text("No data found. Check permissions.").font(.headline)
                Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                Button("Look again") { Task { await model.readHealth(asking: true) } }
                    .disabled(model.monthsRead != nil)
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
                    let count = known.workouts.count { $0.body.type == kind.rawValue }
                    if count > 0 { LabeledContent(kind.name.capitalizedFirst + "s", value: "\(count)") }
                }
                if known.copies > 0 {
                    LabeledContent("Saved by two apps, counted once", value: "\(known.copies)")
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
        }
        if model.runs {
            if known.log.needsLongestRun(on: known.today) { longestRun }
            running
            runs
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

    private var running: some View {
        Section("Running") {
            LabeledContent(
                "Usual week", value: known.log.usualWeekKm(on: known.today).map(unit.text) ?? "Not known yet")
            LabeledContent(
                "Longest in 30 days", value: known.log.longestKm(on: known.today).map(unit.text) ?? "None")
            if let most = model.pick.facts.running?.capKm {
                LabeledContent(
                    "The most to run today",
                    value: model.pick.isDone
                        ? "Done for today"
                        : model.pick.limits.allowsNoRun ? "No run" : unit.limit(km: most))
            }
        }
    }

    @ViewBuilder private var runs: some View {
        let runs = (known.workouts + known.leftOut).filter { $0.body.type == "run" }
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
