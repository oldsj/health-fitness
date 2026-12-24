import AppLogic
import Design
import SwiftUI
import UniformTypeIdentifiers

/// From the first launch to a week of the user's own. Nothing assumes that they run.
struct SetupFlow: View {
    @State private var path: [SetupStep.Name] = []
    @State private var week = WeekSettings(locale: .current)
    @State private var isBringingIn = false

    var body: some View {
        NavigationStack(path: $path) {
            hello.navigationDestination(for: SetupStep.Name.self) {
                SetupStep(name: $0, path: $path, week: $week)
            }
        }
    }

    private var hello: some View {
        Page(
            title: "Hello",
            note: """
                This app picks your workout for the day. First it asks what you want in your week, and then it \
                reads your past workouts from Apple Health.
                """,
            button: "Set up"
        ) {
            path.append(.mix)
        } content: {
            Section {
                Button("Bring in a saved copy") { isBringingIn = true }
            } footer: {
                Text("If you've used the app on another phone, do this first.")
            }
        }
        .copyImporter(isPresented: $isBringingIn)
    }
}

/// One page of setup. A view of its own, or it wouldn't be drawn again when an answer changes.
private struct SetupStep: View {
    enum Name: Hashable { case mix, week, days, details }

    let name: Name
    @Binding var path: [Name]
    @Binding var week: WeekSettings
    @State private var start: StartingMix?
    /// For a bit of both.
    @State private var withRides: Bool?
    @Environment(AppModel.self) private var model

    var body: some View {
        switch name {
        case .mix: mix
        case .week:
            Page(title: "Your week", note: "Zero is fine.", isReady: !week.mix.isEmpty) {
                path.append(.days)
            } content: {
                MixRows(week: $week)
            }
        case .days:
            Page(title: "When", note: "How much time do you have on each day?", isReady: week.isPossible) {
                path.append(.details)
            } content: {
                DayRows(week: $week)
            }
        case .details:
            Page(title: "A few details", button: "Save") {
                model.save(week.save)
            } content: {
                DetailRows(week: $week)
            }
        }
    }

    private var mix: some View {
        Page(
            title: "What do you want in your week?", note: "You can change every number later.",
            isReady: start != nil && (start != .bitOfBoth || withRides != nil)
        ) {
            week.mix = start!.mix(rides: withRides == true)
            path.append(.week)
        } content: {
            Section {
                ForEach(StartingMix.allCases, id: \.self) { mix in
                    Button {
                        start = mix
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: mix.symbol)
                                .font(.title3)
                                .frame(width: 32)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mix.name).font(.headline)
                                Text(mix.words).font(.subheadline).foregroundStyle(.quietText)
                            }
                            Spacer(minLength: 0)
                            if start == mix { Image(systemName: "checkmark").bold() }
                        }
                        .foregroundStyle(.mainText)
                    }
                    .accessibilityAddTraits(start == mix ? .isSelected : [])
                }
            }
            if start == .bitOfBoth {
                Ask("Runs or rides?") {
                    Choice("Runs or rides", yes: "Rides", no: "Runs", value: $withRides)
                }
            }
        }
    }
}

// MARK: Parts that the settings use too

/// One line for each kind of workout.
struct MixRows: View {
    @Binding var week: WeekSettings
    @State private var hasMoreRuns = false

    var body: some View {
        Section {
            if hasMoreRuns || week.mix.long + week.mix.quality > 0 {
                row("Long runs", $week.mix.long, 0...1)
                row("Quality runs", $week.mix.quality, 0...2)
            }
            row("Easy runs", $week.mix.easy, 0...6)
            row("Rides", $week.mix.ride, 0...6)
            row("Lifts", $week.mix.lift, 0...3)
            row("Walks", $week.mix.walk, 0...7)
        }
        .onAppear { if week.mix.long + week.mix.quality > 0 { hasMoreRuns = true } }
        if !hasMoreRuns, week.mix.easy > 0, week.mix.long + week.mix.quality == 0 {
            Section { Button("Other kinds of run") { hasMoreRuns = true } }
        }
    }

    private func row(_ name: String, _ count: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        Stepper(value: count, in: range) {
            LabeledContent(name, value: "\(count.wrappedValue)").monospacedDigit()
        }
    }
}

/// The days and the time on them.
struct DayRows: View {
    @Binding var week: WeekSettings

    var body: some View {
        Section {
            ForEach(Weekday.allCases, id: \.self) { day in
                Picker(day.name, selection: $week.minutes[day.rawValue - 1]) {
                    ForEach([0, 20, 30, 45, 60, 75, 90, 120, 150, 180], id: \.self) {
                        Text($0 == 0 ? "Not free" : "\($0) min").tag($0)
                    }
                }
            }
        }
        Section {
            Stepper(value: $week.daysAWeek, in: 1...6) {
                LabeledContent("Training days", value: "\(week.daysAWeek) at most").monospacedDigit()
            }
            Picker("On days off", selection: $week.dayOff) {
                Text("Nothing").tag(WeekSettings.DayOff.nothing)
                Text("A walk").tag(WeekSettings.DayOff.walk)
                Text("An easy ride").tag(WeekSettings.DayOff.ride)
            }
        } footer: {
            if week.workoutsTooMany > 0 {
                Text(
                    """
                    That's \(counted(week.mix.training, "workout")) on \
                    \(counted(min(week.freeDays, week.daysAWeek), "day")), so \(week.workoutsTooMany) won't fit.
                    """)
            }
        }
    }
}

/// Only what this week needs.
struct DetailRows: View {
    @Binding var week: WeekSettings

    private var mix: WeekMix { week.mix }
    private var hasRides: Bool { mix.ride > 0 || week.dayOff == .ride }
    private var hasWalks: Bool { mix.walk > 0 || week.dayOff == .walk }

    var body: some View {
        if mix.long > 0 {
            Section {
                Picker("Long run", selection: $week.longRunDays) {
                    Text("Saturday or Sunday").tag([6, 7])
                    ForEach(Weekday.allCases, id: \.self) { Text($0.name).tag([$0.rawValue]) }
                }
            }
        }
        if mix.runs > 0 || hasRides {
            Section {
                LabeledContent(mix.runs > 0 ? "Heart rate limit" : "Heart rate limit on rides") {
                    TextField("None", value: $week.heartRateLimit, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                Text("For easy ones, in beats per minute. Leave it empty if you don't know it.")
            }
        }
        if hasRides || hasWalks || mix.lift > 0 {
            Section {
                if hasRides { minutes("A ride", $week.rideMinutes, 15...180) }
                if hasWalks { minutes("A walk", $week.walkMinutes, 10...180) }
                if mix.lift > 0 { minutes("A lift", $week.liftMinutes, 15...120) }
            }
        }
        if mix.lift > 0 {
            Ask("Do your lift days always train legs?", note: "If not, the app asks after each lift.") {
                Choice("Lift days always train legs", value: $week.liftsTrainLegs)
            }
        } else {
            Section {
                Text("Two short lifts a week are worth it for anyone. You can add them any time.")
                    .foregroundStyle(.quietText)
            }
        }
        Section("Units") {
            if mix.runs > 0 || hasRides || hasWalks {
                Picker("Distance", selection: $week.distanceUnit) {
                    Text("Miles").tag(WeekSettings.DistanceUnit.mi)
                    Text("Kilometers").tag(WeekSettings.DistanceUnit.km)
                }
            }
            if mix.lift > 0 {
                Picker("Weight", selection: $week.weightUnit) {
                    Text("Pounds").tag(WeekSettings.WeightUnit.lb)
                    Text("Kilograms").tag(WeekSettings.WeightUnit.kg)
                }
            }
        }
    }

    private func minutes(_ name: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        Stepper(value: value, in: range, step: 5) {
            LabeledContent(name, value: "\(value.wrappedValue) min").monospacedDigit()
        }
    }
}
