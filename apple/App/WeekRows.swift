import AppLogic
import Design
import SwiftUI

// The parts of the week, for the settings.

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

/// The days and the time on them. What the ones without time are is in `ClosedDayRows`.
struct DayRows: View {
    @Binding var week: WeekSettings

    var body: some View {
        Section {
            ForEach(Weekday.allCases, id: \.self) { day in
                Picker(day.name, selection: $week.minutes[day.rawValue - 1]) {
                    ForEach([0] + WeekSettings.timesOffered, id: \.self) {
                        Text($0 == 0 ? "Nothing planned" : "\($0) min").tag($0)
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
            VStack(alignment: .leading, spacing: 4) {
                if week.mostDays != week.daysAWeek {
                    Text("On \(week.level.name) it's at most \(week.mostDays).")
                }
                if week.workoutsTooMany > 0 {
                    Text(
                        """
                        That's \(counted(week.mix.training, "workout")) on \
                        \(counted(min(week.freeDays, week.mostDays), "day")), so \(week.workoutsTooMany) won't fit.
                        """)
                }
            }
        }
    }
}

/// What each day without time is. Only a usual rest day can be used after a missed one.
struct ClosedDayRows: View {
    @Binding var week: WeekSettings

    var body: some View {
        if !week.closedDays.isEmpty {
            Section("Days with nothing planned") {
                ForEach(week.closedDays.compactMap(Weekday.init), id: \.self) { day in
                    Picker(day.name, selection: isRestDay(day)) {
                        Text("Keep it free").tag(false)
                        Text("My usual rest day").tag(true)
                    }
                }
            }
        }
    }

    private func isRestDay(_ day: Weekday) -> Binding<Bool> {
        Binding {
            week.restDays.contains(day.rawValue)
        } set: {
            if $0 { week.restDays.insert(day.rawValue) } else { week.restDays.remove(day.rawValue) }
        }
    }
}

struct LongRunRows: View {
    @Binding var week: WeekSettings

    var body: some View {
        Section {
            Picker("Long run", selection: $week.longRunDays) {
                Text("Saturday or Sunday").tag([6, 7])
                ForEach(Weekday.allCases, id: \.self) { Text($0.name).tag([$0.rawValue]) }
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
        if mix.long > 0 { LongRunRows(week: $week) }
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
            Section {
                Toggle(
                    "Lift days always train legs",
                    isOn: Binding(get: { week.liftsTrainLegs == true }, set: { week.liftsTrainLegs = $0 }))
            } footer: {
                Text("If not, the app asks after a lift that it doesn't know the sets of.")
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
