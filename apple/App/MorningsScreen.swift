import AppLogic
import Core
import Store
import SwiftUI

/// What the app would have picked on each of the last 30 mornings, beside what was done.
struct MorningsScreen: View {
    @State private var mornings: [Morning]?
    @Environment(AppModel.self) private var model

    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }

    var body: some View {
        List {
            if let mornings {
                Section {
                    if mornings.isEmpty { Text("There are no workouts to look back on yet.") }
                    ForEach(mornings, content: row)
                } header: {
                    Text(
                        """
                        Each pick is made from the workouts before that morning, with the settings you have now. \
                        Your sleep, how you felt and sore spots are left out, so real mornings are often easier \
                        than these.
                        """
                    )
                    .font(.body)
                    .foregroundStyle(.quietText)
                    .textCase(nil)
                    .padding(.bottom, 8)
                }
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Working them out…").foregroundStyle(.quietText)
                }
            }
        }
        .navigationTitle("The last 30 mornings")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let known = model.known!
            mornings = await Task.detached { known.mornings() }.value
        }
    }

    private func row(_ morning: Morning) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(morning.day.text()).font(.headline)
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Pick").foregroundStyle(.quietText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(words(morning.pick.pick))
                        if let second = morning.pick.second {
                            Text("Then \(words(second.workout).lowercased())")
                        }
                        Text(morning.pick.reason.text).font(.subheadline).foregroundStyle(.quietText)
                    }
                }
                GridRow {
                    Text("Done").foregroundStyle(.quietText)
                    VStack(alignment: .leading, spacing: 2) {
                        if morning.done.isEmpty { Text("Nothing recorded") }
                        ForEach(morning.done, id: \.id) { Text(words($0)) }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func words(_ workout: Core::Workout) -> String {
        [workout.name, workout.length(unit)].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func words(_ done: Saved<Store::Workout>) -> String {
        let name =
            model.known.races.contains(done.id)
            ? "Race" : (HealthWorkout.Kind(rawValue: done.body.type)?.name ?? done.body.type).capitalizedFirst
        if done.body.type == "lift" {
            let sets = model.known.liftSets[done.id].map { $0 == 1 ? "1 set" : "\($0) sets" }
            return [name, sets].compactMap(\.self).joined(separator: ", ")
        }
        return [name, done.body.km.map(unit.text), done.body.activeMin.map { "\(Int($0.rounded())) min" }]
            .compactMap(\.self).joined(separator: ", ")
    }
}

/// In plain words, for whoever wants to know. `docs/recommendation.md` has all of it.
struct HowItPicks: View {
    var body: some View {
        List {
            Section {
                Text(
                    "Every morning the app lays out your week again, from what you did and what is left of it."
                )
                Text("Then it checks today. Each of these can make the day easier or a day of rest:")
            }
            Section {
                Text("A warning sign, being sick, or a sore spot")
                Text("A hard workout of any kind, a lift or a race in the days before")
                Text("Several training days in a row")
                Text("Feeling tired")
                Text("Low recovery, from your heart while you sleep and from how long you slept")
                Text("How far you've run in the last weeks, which sets the longest run for today")
                Text("Much more running or training than your usual week, but only with another sign")
                Text("Little time")
            }
            Section {
                Text("The strictest one counts, and the reason on Today names it.")
                Text("What the app doesn't know never counts as fine. Then it stays on the easy side.")
                Text(
                    """
                    Recovery compares last night only with your own last 60 days. It takes 14 nights before there \
                    is a score, and a good night never makes a workout harder.
                    """)
                Text(
                    """
                    How much you chose under Your week counts too. On Relaxed low recovery alone makes a day easy. \
                    On Aggressive good recovery opens a usual rest day, and very low recovery makes a day of rest.
                    """)
            }
        }
        .navigationTitle("How it picks")
        .navigationBarTitleDisplayMode(.inline)
    }
}
