#if DEBUG
    import AppLogic
    import Core
    import Design
    import Invented
    import RustRules
    import Store
    import SwiftUI

    /// Run with -demo strength -suggestion week (or change, changed, older, today, off, on,
    /// notKnown, noServer, notLinked, olderList, needsUpdate, offline, failedOff, stillOn,
    /// needsKey, elsewhere, alsoOn, both, server, or needsNewList).
    /// "real" is the same week with the real check of each day, in place of invented words.
    /// No opening, Health, server, or database of the app in this mode.
    struct SuggestionDemo: View {
        let example: String
        let demo: Demo
        @State private var source: InventedSuggestion?
        @State private var failed = false

        var body: some View {
            Group {
                if let display {
                    InventedAccess(initial: display, example: example)
                } else if let source {
                    @Bindable var source = source
                    NavigationStack(path: $source.path) {
                        ScrollView {
                            TodayScreen(
                                week: demo.week, today: demo.today, how: [], rest: "Rest", reason: nil,
                                next: demo.next, isIn: false
                            ) {
                                SuggestionRow(suggestion: source.suggestion)
                            }
                            .padding(.horizontal, 22)
                        }
                        .background(.paper)
                        .navigationDestination(for: SuggestionRow.Destination.self) { _ in
                            SuggestionPage(source: source, unit: .km)
                        }
                    }
                } else if failed {
                    Text("Couldn’t open the invented week.")
                } else {
                    ProgressView().task {
                        do { source = try await InventedSuggestion(example) } catch { failed = true }
                    }
                }
            }
            .tint(.primary)
        }

        private var display: ClaudeDisplay? {
            switch example {
            case "off", "olderList", "needsNewList":
                .init(
                    status: .off(olderList: example == "olderList"), needsNewList: example == "needsNewList")
            case "notLinked": .init(status: .notLinked)
            case "notKnown": .init(status: .notKnown)
            case "noServer": .init(status: .noServer)
            case "stillOn", "both", "server":
                .init(
                    status: .noServer, alsoOn: example == "stillOn" ? nil : .elsewhere,
                    stillOn: .canTryAgain, problem: "There was no connection to the server.")
            case "needsKey": .init(status: .noServer, stillOn: .needsKey)
            case "elsewhere": .init(status: .noServer, stillOn: .elsewhere)
            case "needsUpdate": .init(status: .needsUpdate)
            case "on", "offline", "alsoOn", "failedOff":
                .init(
                    status: .on(
                        since: LocalDate("2026-03-02")!.date, groups: [.sleepAndHeart],
                        lastAsked: LocalDate("2026-03-04")!.date,
                        fresh: example == "on" || example == "alsoOn",
                        needsUpdate: false),
                    alsoOn: example == "alsoOn" ? .elsewhere : nil,
                    problem: example == "failedOff" ? "There was no connection to the server." : nil)
            default: nil
            }
        }
    }

    private struct InventedAccess: View {
        @State private var display: ClaudeDisplay
        @State private var path: [String]
        @State private var switchOff: ClaudeSwitchOff

        init(initial: ClaudeDisplay, example: String) {
            _display = State(initialValue: initial)
            _path = State(initialValue: example == "server" ? [] : ["Claude"])
            _switchOff = State(initialValue: example == "failedOff" ? .failed : .idle)
        }

        private func turnOff() {
            if display.stillOn != nil {
                display.stillOn = nil
                display.problem = nil
            } else {
                switchOff = .succeeded
                display.problem = nil
                display.status = .off(olderList: false)
            }
        }

        private func removed(_ warning: ClaudeAccessState.StillOn) {
            if display.alsoOn == warning { display.alsoOn = nil }
            if display.stillOn == warning { display.stillOn = nil }
        }

        private var server: some View {
            ServerRows.example(display, turnOff: turnOff, removed: removed) {
                display.needsNewList = false
            }
        }

        private var answer: ((Set<ClaudeGroup>) -> Void)? {
            guard !display.needsNewList else { return nil }
            return { groups in
                switchOff = .idle
                display.status = .on(
                    since: LocalDate("2026-03-02")!.date, groups: groups, lastAsked: nil,
                    fresh: true, needsUpdate: false)
            }
        }

        private var page: some View {
            ClaudeAccessContent(
                display: display, switchOff: switchOff, canTurnOn: true, turnOn: answer, turnOff: turnOff,
                removed: removed, retry: { display.status = .off(olderList: false) }, server: { server })
        }

        var body: some View {
            NavigationStack(path: $path) {
                List {
                    if display.stillOn != nil || display.alsoOn != nil || display.needsNewList {
                        server
                    }
                    let warning = display.alsoOn ?? display.stillOn
                    NavigationLink(value: "Claude") { Text(warning?.title ?? "Claude") }
                }
                .navigationTitle("Settings")
                .navigationDestination(for: String.self) { _ in page }
            }
        }
    }

    /// Use the real choices, saving and Undo on a disposable plan. Only the words
    /// and the two proposals stand in for what will come from elsewhere.
    @Observable @MainActor
    private final class InventedSuggestion: SuggestionSource {
        var path: [SuggestionRow.Destination]
        var suggestion: Suggestion?
        var used: UsedSuggestion?
        private let store: Store
        private let file: LocalStateFile
        private var flow: SuggestionFlow
        private let today = LocalDate("2026-03-02")!
        private var now: Date { today.date }

        init(_ example: String) async throws {
            path = example == "today" ? [] : [.init()]
            let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite")
            let date = today.date
            store = try Store(url: url, as: .phone, now: date)
            file = LocalStateFile(beside: url, of: store, now: date)
            let check: any SuggestionCheck = example == "real" ? RustWeekCheck() : ExampleWords()
            flow = SuggestionFlow(store, file, in: .current, check: check)
            let health = InventedHealth(.runner, now: date, calendar: .current)
            try await HealthImport(into: store, from: health, file: file).run(now: date, in: .current)
            var week = WeekSettings(locale: .current)
            week.mix = StartingMix.running.mix()
            week.distanceUnit = .km
            try store.write(now: date.addingTimeInterval(-60)) { try week.save($0) }
            try propose(
                [
                    0: .init(.runEasy, length: .init(meters: 4000)),
                    1: .init(.ride, length: .init(seconds: 1800)),
                    3: .init(.walk, length: .init(seconds: 1200)), 4: .init(.lift), 5: .init(.rest),
                    6: .init(.runEasy, length: .init(meters: 5000)),
                ], at: date.addingTimeInterval(-40))
            if let suggestion { _ = try flow.use(suggestion, now: date.addingTimeInterval(-30)) }
            var next: [Int: Proposal.Workout] = [4: .init(.rest), 5: .init(.lift)]
            if example != "change" {
                next[0] = .init(.walk, length: .init(seconds: 1200))
                next[1] = .init(.ride, length: .init(seconds: 2700))
                // Let the app reject this one itself, before it asks ExampleWords.
                next[2] = .init(
                    .runEasy, length: .init(meters: 3000),
                    steps: [
                        .init(
                            repeats: 3,
                            steps: [.init(.hard, .init(meters: 400)), .init(.easy, .init(meters: 600))])
                    ])
                next[3] = .init(.rest)
                next[6] = .init(.runLong, length: .init(meters: 8000))
            }
            try propose(next, at: date.addingTimeInterval(-10), example: example)
            if example == "changed" {
                // A second proposal reached the store after the page was read.
                // The real check at "Use it" will find it before saving anything.
                next[0] = .init(.walk, length: .init(seconds: 1800))
                try propose(next, at: date.addingTimeInterval(-5), example: example, refresh: false)
            }
        }

        private func propose(
            _ workouts: [Int: Proposal.Workout], at date: Date, example: String? = nil, refresh: Bool = true
        )
            throws
        {
            let monday = today.adding(days: 7)
            let days: [JSON] = workouts.keys.sorted().map { index in
                var workout = workouts[index]!.json
                if example != nil, index == 5 {
                    workout = .object(["kind": "lift".json, "from_day": Day(monday.adding(days: 4)).json])
                }
                return .object(["day": Day(monday.adding(days: index)).json, "workouts": .array([workout])])
            }
            let older: JSON = .object([
                "day": Day(today).json, "workouts": .array([.object(["kind": "race".json])]),
            ])
            let body: JSON = .object([
                "proposal_id": RecordID.new().json, "made_at": Moment(date).json, "made_on": Day(today).json,
                "from": "claude".json,
                "says":
                    (example == "change"
                    ? "I suggested Saturday for the lift." : "I left Thursday free for your trip.").json,
                "made_from": .object([
                    "week_start": Day(today).json, "version": "invented".json,
                    "days": .array(example == "older" ? [older] : []),
                ]),
                "weeks": .array([.object(["start": Day(monday).json, "days": .array(days)])]),
            ])
            let record = try Record(
                json: .object([
                    "kind": "proposal".json, "id": Proposal.id.json, "schema": 1.json,
                    "edited_at": Moment(date).json, "device_id": RecordID.new().json, "body": body,
                ]))
            try store.write(now: date) { _ = try $0.merge([record]) }
            if refresh { try look() }
        }

        private func look() throws {
            let known = try store.refresh(health: file.state.health, now: now, in: .current)
            suggestion = try flow.look(known)
            used = try flow.lastUsed(known)
        }

        func leaveOut(_ day: LocalDate) {
            if let suggestion { flow.leaveOut(day, of: suggestion) }
            try? look()
        }

        func take(_ day: LocalDate) {
            if let suggestion { flow.take(day, of: suggestion) }
            try? look()
        }

        func use(_ shown: Suggestion) throws -> SuggestionFlow.Outcome {
            let outcome = try flow.use(shown, now: now)
            try look()
            return outcome
        }

        func notNow(_ shown: Suggestion) throws {
            _ = try flow.notNow(shown, now: now)
            try look()
        }

        func undo(_ used: UsedSuggestion) throws -> Bool {
            let restored = try flow.undo(used, now: now.addingTimeInterval(1))
            try look()
            return restored
        }
    }

    private struct ExampleWords: SuggestionCheck {
        func words(for days: [AskedDay], _ known: Known) -> [LocalDate: DayWord] {
            days.reduce(into: [:]) { words, day in
                let workout = day.workouts?.first
                switch day.day.weekday {
                case 2 where workout?.length.seconds == 2700:
                    words[day.day] = .fitsBut([
                        DayReason("15 minutes longer than your usual ride."),
                        DayReason("You set aside 30 minutes for Tuesday."),
                    ])
                case 7 where workout?.length.meters == 8000:
                    words[day.day] = .madeSmaller(
                        to: [.init(.runLong, length: .init(meters: 6000))], [DayReason("Your limit is 6 km.")]
                    )
                default: words[day.day] = .fits
                }
            }
        }
    }
#endif
