#if DEBUG
    import AppLogic
    import Core
    import Design
    import Foundation
    import Invented
    import SwiftUI

    /// Invented workouts, nights and sore spots, to show every screen without real data. The launch argument
    /// `-invented runner` (or lifter, newRunner, nothing) does the same as the menu in Settings.
    ///
    /// On a real device the test copy never reads Health.
    enum TestData {
        typealias Story = PainStory
        static let key = "invented"
        /// `-lastNight poor` (or short, missing, batteryRanOut, withoutHeart).
        static let lastNightKey = "lastNight"

        static var health: (workouts: any HealthSource, nights: any NightSource)? {
            let chosen = UserDefaults.standard.string(forKey: key).flatMap(InventedHealth.Person.init)
            let lastNight = UserDefaults.standard.string(forKey: lastNightKey)
                .flatMap(InventedNights.LastNight.init)
            #if targetEnvironment(simulator)
                guard let person = chosen else { return nil }
            #else
                let person = chosen ?? .runner
            #endif
            return (
                InventedHealth(person, days: 500, now: .now, calendar: .current),
                InventedNights(
                    person, lastNight: lastNight ?? .usual, days: 200, now: .now, calendar: .current)
            )
        }

        static let ageKey = "dayAge"

        /// The day as it was some days ago, to see the watch without its phone. `nil` sends the real one.
        static func oldDay(_ known: Known) -> DaySnapshot? {
            let age = UserDefaults.standard.integer(forKey: ageKey)
            guard age > 0 else { return nil }
            var history = known.history
            history.through = known.today.adding(days: -age)
            return DaySnapshot(derive(history, config: known.config), config: known.config)
        }

        static let stories: [Story] = {
            guard let url = Bundle.main.url(forResource: "pain", withExtension: "json"),
                let data = try? Data(contentsOf: url)
            else { return [] }
            return (try? PainStory.read(data)) ?? []
        }()
    }

    /// At the end of Settings, in the test copy only.
    struct TestRows: View {
        @AppStorage(TestData.key) private var person = ""
        @AppStorage(TestData.lastNightKey) private var lastNight = "usual"
        @AppStorage(TestData.ageKey) private var dayAge = 0
        @Environment(AppModel.self) private var model

        var body: some View {
            Section("Test copy") {
                Picker("Health data", selection: $person) {
                    Text("The simulator's").tag("")
                    ForEach(InventedHealth.Person.allCases, id: \.rawValue) {
                        Text("Invented: \($0.rawValue)").tag($0.rawValue)
                    }
                }
                Picker("Invented last night", selection: $lastNight) {
                    ForEach(InventedNights.LastNight.allCases, id: \.rawValue) {
                        Text($0.rawValue).tag($0.rawValue)
                    }
                }
                Menu("Load an invented sore spot") {
                    ForEach(TestData.stories, id: \.id) { story in
                        Button("\(story.id) \(story.title)") { model.load(story) }
                    }
                }
                InventedRaces()
                Picker("The watch's day", selection: $dayAge) {
                    Text("Today's").tag(0)
                    Text("4 days old").tag(4)
                    Text("8 days old").tag(8)
                }
                .onChange(of: dayAge) { model.sendDay() }
                Button("Do today's workout in 4 seconds") {
                    Task {
                        try? await Task.sleep(for: .seconds(4))
                        model.doTodaysWorkout()
                    }
                }
                if model.nextLift != nil {
                    Button("Do the next lift, every rep") { model.doNextLift(missing: false) }
                    Button("Do the next lift, and miss a rep") { model.doNextLift(missing: true) }
                }
                Button("Delete everything and start over", role: .destructive) { model.startOver() }
            }
        }
    }
#endif
