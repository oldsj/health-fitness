#if DEBUG
    import Core
    import Foundation

    /// Only the events in this invented log. Indoor times and each way of measuring a jump
    /// have their own card, even when they were added by hand.
    enum RecordEvent: String, CaseIterable {
        case bench = "Bench press"
        case mile = "Mile"
        case five = "5K"
        case squat = "Front squat"
        case jump = "Broad jump"
        case ten = "10K"

        var distance: RunDistance? {
            switch self {
            case .mile: .mile
            case .five: .k5
            case .ten: .k10
            default: nil
            }
        }

        var isLift: Bool { self == .bench || self == .squat }
        var methods: [ResultMethod] {
            if isLift { return [.lifted] }
            if self == .jump { return [.tape, .mat, .phoneApp] }
            return [.handTimed, .race, .treadmill]
        }
    }

    struct RecordKey: Hashable {
        let event: RecordEvent
        var method: ResultMethod? = nil

        var title: String {
            guard let method else { return event.rawValue }
            return "\(event.rawValue) · \(method.label)"
        }
    }

    /// One typed result, one set repeated in a lift, or a stretch found in a run.
    struct DemoResult: Identifiable {
        let id: String
        var event: RecordEvent
        var day: LocalDate
        var milli: Int
        var reps = 5
        var sets = 1
        var method: ResultMethod
        var race = false
        var note = ""
        var typed = true
        var answer: Bool?

        var key: RecordKey {
            RecordKey(event: event, method: event == .jump || method == .treadmill ? method : nil)
        }

        var value: String {
            if event.isLift { return "\(reps) × \(number(milli)) kg" }
            if event == .jump { return "\(number(milli)) cm" }
            return clock(milli / 1000)
        }

        var source: String {
            if event.isLift { return typed ? "Added by hand" : "From your watch" }
            return method.label + (race && method != .race ? " · Race" : "")
        }

        var lift: LiftedExercise {
            let set = LiftSetResult(planned: Weight(milli: milli, unit: .kg), reps: reps)
            return LiftedExercise(
                exerciseID: event.rawValue, workoutID: id, day: day,
                sets: Array(repeating: set, count: sets), origin: typed ? .typed : .logged)
        }

        var run: TypedRun? {
            guard let distance = event.distance, typed else { return nil }
            return TypedRun(id: id, day: day, distance: distance, milliseconds: milli, method: method)
        }

        var effort: RunEffort? {
            guard let distance = event.distance, !typed else { return nil }
            return RunEffort(
                workoutID: id, day: day, isIndoor: method == .treadmill, meters: distance.meters,
                stretches: BestStretches(isTrusted: true, times: [distance: milli]), answer: answer)
        }
    }

    /// The saved inputs will be run_effort, result, the lift log and the last answer for each
    /// workout. Until then this value belongs only to the invented History tab. Nothing is
    /// written to the phone, and a correction here can never change a workout or its plan.
    struct RecordHistory {
        static let today = LocalDate("2026-12-17")!
        var results: [DemoResult] = examples
        private let book = plannedWeights()

        var workouts: [DemoResult] {
            results.filter { !$0.typed }.sorted { $0.day > $1.day }
        }

        var cards: [ProgressCard] {
            let groups = Dictionary(grouping: results, by: \.key)
            return groups.map { key, rows in
                card(key, rows: rows.sorted { $0.day < $1.day })
            }.sorted {
                $0.frequency != $1.frequency ? $0.frequency > $1.frequency : $0.key.title < $1.key.title
            }
        }

        private func card(_ key: RecordKey, rows: [DemoResult]) -> ProgressCard {
            var card = ProgressCard(key: key, rows: rows)
            let today = Self.today
            if let distance = key.event.distance {
                let records = RunRecords(efforts: rows.compactMap(\.effort), typed: rows.compactMap(\.run))
                let indoor = key.method == .treadmill
                let run = records.card(distance, treadmill: indoor, today: today)
                card.bestID = (run.bestInYear ?? run.best)?.id
                card.change = run.lately
                card.start = run.isStartingPoint
                card.next = run.next.map(clock)
                for result in records.results(distance, treadmill: indoor) {
                    card.status[result.id] = result.status
                }
            } else if let method = key.method {
                let jumps = JumpRecords(
                    rows.map {
                        JumpResult(
                            id: $0.id, day: $0.day, kind: .broad, method: method, milli: $0.milli, unit: .cm)
                    })
                let jump = jumps.card(.broad, method, today: today)
                card.bestID = (jump.bestInYear ?? jump.best)?.id
                card.change = jump.lately
                card.start = jump.isStartingPoint
            } else {
                let records = lifts(rows)
                let id = key.event.rawValue
                let lift = records.card(id, book: book, today: today)
                card.repBests = lift.repBests
                let heaviest = lift.repBests.first
                card.bestID = (heaviest?.bestInYear ?? heaviest?.best)?.workoutID
                card.change = lift.lately
                card.start = lift.isStartingPoint
                card.next = lift.next?.text
                for estimate in records.estimates(id, in: .kg, today: today) {
                    card.estimates[estimate.from.workoutID] = estimate.value
                }
            }
            return card
        }

        private func lifts(_ rows: [DemoResult]) -> LiftBests {
            LiftBests(rows.filter { $0.answer != false }.map(\.lift), exercises: Array(book.exercises.values))
        }

        /// Replay these invented workouts in date order, passing Core the dates it has
        /// already announced. Looking at a summary again doesn't consume a notice.
        func line(for workout: DemoResult) -> RecordLine? {
            let rows = results.filter { $0.key == workout.key }.sorted { $0.day < $1.day }
            let runs = RunRecords(efforts: rows.compactMap(\.effort), typed: rows.compactMap(\.run))
            let sets = lifts(rows.filter { $0.event.isLift })
            var said: [RecordSubject: LocalDate] = [:]
            for row in rows where !row.typed {
                let line =
                    row.event.isLift
                    ? sets.line(for: row.id, lastSaid: said) : runs.line(for: row.id, lastSaid: said)
                if row.id == workout.id { return line }
                if let line, line.kind == .newBest || line.kind == .bestInAYear {
                    said[line.subject] = row.day
                }
            }
            return nil
        }

        mutating func save(_ result: DemoResult) {
            results.removeAll { $0.id == result.id }
            results.append(result)
        }

        mutating func answer(_ row: DemoResult, _ counts: Bool?) {
            if let index = results.firstIndex(where: { $0.id == row.id }) { results[index].answer = counts }
        }
    }

    extension RecordHistory {
        /// Each run has one stretch of interest. The broad jump was picked and measured with tape.
        private static let examples: [DemoResult] = {
            var rows: [DemoResult] = []
            func add(
                _ event: RecordEvent, _ ago: Int, _ value: Double, _ reps: Int = 5,
                method: ResultMethod? = nil
            ) {
                rows.append(
                    DemoResult(
                        id: "example-\(rows.count)", event: event, day: today.adding(days: -ago),
                        milli: Int((value * 1000).rounded()), reps: reps,
                        sets: event.isLift && method == nil ? 3 : 1,
                        method: method ?? (event.isLift ? .lifted : .watch), race: method == .race,
                        typed: method != nil))
            }

            add(.bench, 80, 65, 10)
            add(.bench, 72, 70, 8)
            add(.bench, 64, 75)
            add(.bench, 46, 77.5)
            add(.bench, 30, 80)
            add(.bench, 24, 75, 8)
            add(.bench, 17, 77.5)
            add(.bench, 10, 80)
            add(.bench, 6, 80)
            add(.bench, 1, 82.5)

            add(.mile, 110, 460)
            add(.mile, 83, 469, method: .handTimed)
            add(.mile, 52, 457)
            add(.mile, 26, 455)
            add(.mile, 19, 459)
            add(.mile, 12, 451)
            add(.mile, 4, 425)

            add(.five, 106, 1535)
            add(.five, 65, 1501, method: .handTimed)
            add(.five, 43, 1480, method: .race)
            add(.five, 21, 1490)
            add(.five, 15, 1485)
            add(.five, 2, 1448)

            add(.jump, 77, 218, method: .tape)
            add(.jump, 64, 224, method: .tape)
            add(.jump, 36, 215, method: .tape)
            add(.jump, 18, 206, method: .tape)
            add(.jump, 8, 209, method: .tape)

            add(.squat, 93, 75, 10)
            add(.squat, 68, 80, 8)
            add(.squat, 48, 85)
            add(.squat, 14, 87.5)
            add(.squat, 7, 87.5)
            add(.mile, 31, 481, method: .treadmill)
            add(.ten, 45, 3124, method: .race)
            return rows
        }()

        /// Only the invented log feeds the lifting plan, never a best or a typed result.
        private static func plannedWeights() -> LiftBook {
            let exercises = [
                LiftExercise(id: RecordEvent.bench.rawValue, equipment: .barbell, mainMuscles: [.chest]),
                LiftExercise(id: RecordEvent.squat.rawValue, equipment: .barbell, mainMuscles: [.quads]),
            ]
            let gym = Gym(
                unit: .kg, bar: 20_000,
                plates: [20_000, 10_000, 5000, 2500, 1250].map {
                    Gym.Plate($0, pairs: 2)
                })
            let slots = exercises.map {
                LiftSlot(
                    id: $0.id, exerciseID: $0.id, trackID: $0.id, target: RepTarget(5),
                    scheme: .straight(sets: 3))
            }
            var book = LiftBook(
                exercises: exercises, workouts: [LiftWorkout(id: "A", slots: slots)], gym: gym)
            for slot in slots {
                if let last = examples.last(where: { $0.event.rawValue == slot.exerciseID }) {
                    _ = book.record(
                        LiftExerciseResult(sets: last.lift.sets), slot: slot,
                        exerciseID: slot.exerciseID, trackID: slot.trackID, on: last.day)
                }
            }
            return book
        }
    }
#endif
