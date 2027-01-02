#if DEBUG
    import AppLogic
    import Core
    import Design
    import Foundation
    import Invented
    import SwiftUI

    /// Invented workouts, nights and sore spots, to show every screen without real data. The launch argument
    /// `-invented runner` (or lifter, newRunner, little, nothing) does the same as the menu in Settings.
    ///
    /// On a real device the test copy never reads Health.
    enum TestData {
        typealias Story = PainStory
        static let key = "invented"
        /// `-lastNight poor` (or short, missing, batteryRanOut, withoutHeart).
        static let lastNightKey = "lastNight"

        static var health: (workouts: any HealthSource, nights: any NightSource, days: any DaySource)? {
            let chosen = UserDefaults.standard.string(forKey: key).flatMap(InventedHealth.Person.init)
            let lastNight = UserDefaults.standard.string(forKey: lastNightKey)
                .flatMap(InventedNights.LastNight.init)
            #if targetEnvironment(simulator)
                guard let person = chosen else { return nil }
            #else
                let person = chosen ?? .runner
            #endif
            let years = UserDefaults.standard.integer(forKey: yearsKey)
            let health = workouts(person)
            let nights = InventedNights(
                person, lastNight: lastNight ?? .usual, days: years > 0 ? years * 365 : 200, now: .now,
                calendar: .current)
            let days = InventedDays(
                days: person == .nothing ? 0 : years > 0 ? years * 365 : 800, now: .now, calendar: .current)
            if UserDefaults.standard.bool(forKey: failingKey) { return (FailingHealth(), nights, days) }
            let seconds = UserDefaults.standard.double(forKey: slowKey)
            guard seconds > 0 else { return (health, nights, days) }
            return (
                SlowHealth(source: health, seconds: seconds), SlowNights(source: nights, seconds: seconds),
                days
            )
        }

        private static func workouts(_ person: InventedHealth.Person) -> InventedHealth {
            let years = UserDefaults.standard.integer(forKey: yearsKey)
            var health = InventedHealth(
                person, days: years > 0 ? years * 365 : 500, now: .now, calendar: .current)
            let raceAgo = UserDefaults.standard.integer(forKey: raceKey)
            if raceAgo > 0 { health.raceAgo = raceAgo }
            return health
        }

        /// How far the invented runs got, second by second.
        static var distances: InventedDistances? {
            guard isInvented else { return nil }
            let person = UserDefaults.standard.string(forKey: key).flatMap(InventedHealth.Person.init)
            return InventedDistances(hasRecords ? [] : workouts(person ?? .runner).all)
        }

        /// `-records YES` adds the invented history of `InventedRecords`, once. Its runs are the only ones with
        /// times then.
        static var hasRecords: Bool { isInvented && UserDefaults.standard.bool(forKey: "records") }
        /// With that, `-recordYears 6` has six years more of them, some of a place that nobody knows.
        static var recordYears: Int { UserDefaults.standard.integer(forKey: "recordYears") }

        /// `-lifts invented` adds two invented workouts with their weights, once, as on the watch. On a real phone they
        /// are always there, so that a lift can be tried at once.
        static var hasLifts: Bool {
            #if targetEnvironment(simulator)
                isInvented && UserDefaults.standard.string(forKey: "lifts") == "invented"
            #else
                true
            #endif
        }

        /// The app reads nothing real. As in `health`, without making it.
        static var isInvented: Bool {
            #if targetEnvironment(simulator)
                UserDefaults.standard.string(forKey: key).flatMap(InventedHealth.Person.init) != nil
            #else
                true
            #endif
        }

        /// `-years 10` has that much of the past.
        static let yearsKey = "years"

        /// `-moreHealth YES` is a phone that was asked about fewer kinds before.
        static var hasMoreToAsk: Bool { UserDefaults.standard.bool(forKey: "moreHealth") }

        /// `-slowHealth 1` makes each part of the past take a second, to see it come in, or to stop it halfway.
        static let slowKey = "slowHealth"

        /// `-failingHealth YES` makes every read of the workouts an error.
        static let failingKey = "failingHealth"

        /// `-pastRace 9` adds a race that nobody named, 9 days ago.
        static let raceKey = "pastRace"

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

    private struct FailingHealth: HealthSource {
        struct Failure: Error {}

        func workouts(from: Date, to: Date) async throws -> [HealthWorkout] { throw Failure() }
        func bookmark() async throws -> Data { throw Failure() }
        func changes(
            since bookmark: Data
        ) async throws -> (added: [HealthWorkout], deleted: [UUID], bookmark: Data) { throw Failure() }
        func effortChanges(since bookmark: Data?) async throws -> (hasChanged: Bool, bookmark: Data) {
            throw Failure()
        }
        func averageHeartRate(from: Date, to: Date) async throws -> Double? { throw Failure() }
        func sharedFrom() async throws -> Date? { throw Failure() }
        func oldest() async throws -> Date? { throw Failure() }
        func stillThere(of ids: Set<UUID>) async throws -> Set<UUID> { throw Failure() }
    }

    private struct SlowHealth: HealthSource {
        let source: InventedHealth
        let seconds: Double

        func workouts(from: Date, to: Date) async throws -> [HealthWorkout] {
            try await Task.sleep(for: .seconds(seconds))
            return source.workouts(from: from, to: to)
        }
        func bookmark() async throws -> Data { source.bookmark() }
        func changes(
            since bookmark: Data
        ) async throws -> (added: [HealthWorkout], deleted: [UUID], bookmark: Data) {
            source.changes(since: bookmark)
        }
        func effortChanges(since bookmark: Data?) async throws -> (hasChanged: Bool, bookmark: Data) {
            source.effortChanges(since: bookmark)
        }
        func averageHeartRate(from: Date, to: Date) async throws -> Double? {
            source.averageHeartRate(from: from, to: to)
        }
        func sharedFrom() async throws -> Date? { source.sharedFrom() }
        func oldest() async throws -> Date? { source.oldest() }
        func stillThere(of ids: Set<UUID>) async throws -> Set<UUID> { source.stillThere(of: ids) }
    }

    private struct SlowNights: NightSource {
        let source: InventedNights
        let seconds: Double

        func sleep(from: Date, to: Date) async throws -> [SleepSegment] {
            try await Task.sleep(for: .seconds(seconds))
            return source.sleep(from: from, to: to)
        }
        func beats(during night: DateInterval) async throws -> [BeatSeries] {
            source.beats(during: night)
        }
        func sdnn(during night: DateInterval) async throws -> [Reading] {
            source.sdnn(during: night)
        }
        func heartRate(during night: DateInterval) async throws -> [Reading] {
            source.heartRate(during: night)
        }
        func readings(from: Date, to: Date) async throws -> [NightReading] {
            source.readings(from: from, to: to)
        }
        func bookmark(from: Date) async throws -> Data { source.bookmark(from: from) }
        func changes(since bookmark: Data, from: Date) async throws -> NightChanges {
            source.changes(since: bookmark, from: from)
        }
        func sharedFrom() async throws -> Date? { source.sharedFrom() }
        func oldest() async throws -> Date? { source.oldest() }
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
                    Button("Begin the next lift") { model.doNextLift(missing: false, sets: 5) }
                }
                Button("Delete everything and start over", role: .destructive) { model.startOver() }
            }
        }
    }
#endif
