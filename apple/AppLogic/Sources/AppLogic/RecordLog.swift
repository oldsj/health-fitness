import Core
import Foundation
import Store

/// What a card is about. Road and treadmill never mix, and neither do two ways of measuring a jump.
public enum RecordKey: Hashable, Sendable {
    case run(RunDistance, isTreadmill: Bool)
    /// By the ID of the exercise.
    case lift(String)
    case jump(JumpKind, ResultMethod)
}

/// One result on a card: a time inside a run, the heaviest set of a lift, or what the user typed.
public struct RecordRow: Identifiable, Hashable, Sendable {
    public enum Value: Hashable, Sendable {
        case time(milliseconds: Int)
        case lift(Weight, reps: Int, isSeconds: Bool)
        case jump(milli: Int, JumpResult.Unit)
    }

    public enum Origin: Hashable, Sendable {
        /// A run in Health, or a lift logged here.
        case recorded
        /// A lift from another app's file.
        case imported
        case typed

        public init(_ origin: LiftedExercise.Origin) {
            self =
                switch origin {
                case .logged: .recorded
                case .imported: .imported
                case .typed: .typed
                }
        }
    }

    /// Of the typed result, the run in Health, or the lift.
    public let id: String
    public let day: LocalDate
    public let value: Value
    public let method: ResultMethod
    public let isRace: Bool
    public let origin: Origin
    public let note: String?
    /// The user's last word on it: `true` is "It's right", `false` is "Not a record".
    public let answer: Bool?
    /// What an answer about it is saved under. `nil` for a typed one, which can be corrected instead.
    public let about: RecordID?
}

/// The answers of `Core` for one distance, exercise or jump, with every result behind them.
public struct RecordCard: Identifiable, Sendable {
    public enum Next: Hashable, Sendable {
        case seconds(Int)
        case weight(Weight)
    }

    public let key: RecordKey
    /// The name of an exercise and what it is done with.
    public let exercise: (name: String, equipment: LiftEquipment)?
    /// What the user lifts in.
    public let unit: WeightUnit
    /// Oldest first, also those that don't count.
    public let rows: [RecordRow]
    /// The best of the past year if the best ever is older.
    public fileprivate(set) var bestID: String?
    public fileprivate(set) var change: Change?
    public fileprivate(set) var next: Next?
    /// There is only one day with a result.
    public fileprivate(set) var isStart = false
    /// The sore spot that nothing is compared for.
    public fileprivate(set) var pausedBy: RecordID?
    public fileprivate(set) var repBests: [RepBest] = []
    /// By the ID of the lift. An estimate, and never a record.
    public fileprivate(set) var estimates: [String: EstimatedMax] = [:]
    /// Of the times. Everything else counts, unless the user said that it is no record.
    public fileprivate(set) var status: [String: RunResult.Status] = [:]
    /// The one to ask about: of those that wait for an answer, the fastest that would be the best. The others make no
    /// difference to the card.
    public fileprivate(set) var question: (row: RecordRow, comparedWith: Int?)?
    /// Results in the last 28 days.
    public fileprivate(set) var recent = 0

    public var id: RecordKey { key }
    public var best: RecordRow? { rows.first { $0.id == bestID } }

    /// What the line over time goes through.
    public var points: [RecordRow] {
        rows.filter { row in
            switch key {
            case .run: status[row.id] == .counts
            case .lift: estimates[row.id] != nil
            case .jump: true
            }
        }
    }
}

/// What to say under one run or lift, once it is done. One thing for each.
public struct RecordNote: Hashable, Sendable {
    public enum What: Hashable, Sendable {
        case line(RecordLine)
        /// "Was it measured right?" It is no record until the user says so.
        case asks(RecordRow, comparedWith: Int?)
        /// The user said so.
        case notARecord
    }

    public let what: What
    public let key: RecordKey
    /// What the answer is saved under.
    public let about: RecordID
}

/// The user's bests and everything behind them, worked out from what is saved: runs in Health, the lift log, what was
/// typed, and what the user said about them. Nothing here is kept, and nothing here is ever in a pick.
public struct RecordLog: Sendable {
    public let today: LocalDate
    /// What the user lifts in.
    public let unit: WeightUnit
    /// What was done most in the last 28 days first.
    public let cards: [RecordCard]
    /// By the workout in Health, or the lift. Only of the last days, so nothing old ever brings a message.
    private let notes: [RecordID: RecordNote]
    private let typed: [String: SavedResult]

    public func note(on workout: RecordID) -> RecordNote? { notes[workout] }
    public func card(_ key: RecordKey) -> RecordCard? { cards.first { $0.key == key } }
    /// A typed result as it is saved, to correct it.
    public func result(_ id: String) -> SavedResult? { typed[id] }

    /// Reads and works out a lot, so only do it away from the screen, and never for a pick.
    ///
    /// - Parameter areRunsRead: Every run in Health was looked at. Until then a faster one may still turn up, so
    ///   nothing is said about a run.
    public init(_ reader: Reader, _ known: Known, _ lifting: Lifting, areRunsRead: Bool) throws {
        let config = RecordConfig()
        let limits = try OverLimits(reader, known)
        let runs = try RunsOnRecord(reader)
        let lifts = try LiftsOnRecord(reader, lifting)
        let today = known.today
        self.today = today
        let unit = lifting.gym?.body.gear.unit ?? .kg
        self.unit = unit
        let results = try reader.all(SavedResult.self)
        let typed = Dictionary(uniqueKeysWithValues: results.map { ($0.id.text, $0.body) })
        self.typed = typed

        // What the rest of the app knows today.
        let timeOff = TimeOff.last(in: runs.trainingDays + lifts.days, today: today, config: config)
        let sore = known.spots.filter { $0.status.state.isBad }
        func cardState(isRun: Bool, _ loads: (BodyArea) -> Bool) -> CardState {
            CardState(
                isSore: sore.contains { loads($0.status.area) },
                isIll: known.wellbeing.isIll || !known.wellbeing.emergencies.isEmpty,
                hasRace: isRun && known.race.map { $0.day >= today } == true, timeOff: timeOff)
        }
        let runState = cardState(isRun: true, \.affectsRunning)

        // MARK: Runs
        let efforts = runs.efforts { run in
            limits.run(
                on: run.day, km: run.km, most: run.most, effort: run.effort, isRace: run.isRace)
        }
        let typedRuns = results.compactMap { result -> TypedRun? in
            guard let distance = RunDistance(rawValue: result.body.what), result.body.unit == .s else {
                return nil
            }
            let day = result.body.day.date
            return TypedRun(
                id: result.id.text, day: day, distance: distance, milliseconds: result.body.valueMilli,
                method: ResultMethod(rawValue: result.body.method) ?? .other,
                workoutID: result.body.workoutUUID?.text,
                isOverLimit: limits.run(on: day, km: nil, most: nil, effort: nil, isRace: true))
        }
        let runRecords = RunRecords(efforts: efforts, typed: typedRuns, config: config)
        var cards: [RecordCard] = []
        /// By the run. The longest distance stands for all of it.
        var questions: [String: (key: RecordKey, row: RecordRow, comparedWith: Int?)] = [:]
        for distance in RunDistance.allCases {
            for isTreadmill in [false, true] {
                let results = runRecords.results(distance, treadmill: isTreadmill)
                guard results.contains(where: { $0.status != .impossible }) else { continue }
                let key = RecordKey.run(distance, isTreadmill: isTreadmill)
                let rows = results.map { result in
                    let run = result.isTyped ? nil : runs.byID[result.id]
                    let saved = typed[result.id]
                    return RecordRow(
                        id: result.id, day: result.day, value: .time(milliseconds: result.milliseconds),
                        method: result.method, isRace: run?.isRace ?? saved?.race ?? (result.method == .race),
                        origin: result.isTyped ? .typed : .recorded, note: saved?.note, answer: run?.answer,
                        about: run?.id)
                }
                var card = RecordCard(key: key, exercise: nil, unit: unit, rows: rows)
                let run = runRecords.card(distance, treadmill: isTreadmill, today: today, state: runState)
                card.bestID = (run.bestInYear ?? run.best)?.id
                (card.change, card.isStart) = (run.lately, run.isStartingPoint)
                card.next = run.next.map(RecordCard.Next.seconds)
                card.pausedBy = sore.first { $0.status.area.affectsRunning }?.id
                card.status = Dictionary(results.map { ($0.id, $0.status) }) { first, _ in first }
                func fastest(_ results: [RunResult]) -> Int { results.map(\.milliseconds).min() ?? .max }
                func isInYear(_ result: RunResult) -> Bool {
                    today.days(since: result.day) <= config.yearDays
                }
                let counted = results.filter { $0.status == .counts }
                let (ever, inYear) = (fastest(counted), fastest(counted.filter(isInYear)))
                var most = Int.max
                for (row, result) in zip(rows, results) {
                    guard case .asks(let old) = result.status else { continue }
                    if !result.isOverLimit { questions[row.id] = (key, row, old) }
                    let time = result.milliseconds
                    guard time < ever || (isInYear(result) && time < inYear), time < most else { continue }
                    (most, card.question) = (time, (row, old))
                }
                cards.append(card)
            }
        }

        // MARK: Lifts
        var typedLifts: [LiftedExercise] = []
        for result in results {
            guard let exercise = lifts.exercise(of: result.body),
                let typedUnit = WeightUnit(rawValue: result.body.unit.rawValue)
            else { continue }
            typedLifts.append(
                LiftedExercise(
                    exerciseID: exercise, workoutID: result.id.text, day: result.body.day.date,
                    sets: [
                        LiftSetResult(
                            planned: Weight(milli: result.body.valueMilli, unit: typedUnit),
                            reps: result.body.reps ?? 1)
                    ], origin: .typed))
        }
        let rules = lifts.exercises.mapValues(\.rules)
        func bests(_ entries: [LiftedExercise]) -> LiftBests {
            LiftBests(entries, exercises: Array(rules.values), config: config)
        }
        let allLifts = (lifts.entries + typedLifts).map { entry in
            var entry = entry
            let areas = Set((rules[entry.exerciseID]?.areas ?? [:]).keys)
            entry.isOverLimit = limits.lift(on: entry.day, areas: areas)
            return entry
        }
        func isRefused(_ entry: LiftedExercise) -> Bool { lifts.answer(entry) == false }
        let countingLifts = allLifts.filter { !isRefused($0) }
        let liftBests = bests(countingLifts)
        // The rows also have those that are no record.
        let everyLift = bests(allLifts)
        for (id, exercise) in lifts.exercises.sorted(by: { ($0.value.name, $0.key) < ($1.value.name, $1.key) }
        ) {
            let marks = everyLift.heaviestSets(id)
            guard !marks.isEmpty else { continue }
            let rows = marks.map { mark in
                RecordRow(
                    id: mark.workoutID, day: mark.day,
                    value: .lift(mark.weight, reps: mark.reps, isSeconds: mark.isSeconds), method: .lifted,
                    isRace: false,
                    origin: RecordRow.Origin(mark.origin),
                    note: typed[mark.workoutID]?.note, answer: lifts.answer(mark.workoutID, id),
                    about: lifts.place(mark.workoutID, id))
            }
            var card = RecordCard(
                key: .lift(id), exercise: (exercise.name, exercise.rules.equipment), unit: unit, rows: rows)
            let areas = exercise.rules.areas
            let lift = liftBests.card(
                id, book: lifting.book, today: today, state: cardState(isRun: false) { areas[$0] != nil })
            card.repBests = lift.repBests
            let heaviest = lift.repBests.first
            // A hold has no rep bests: it is the longest one with the most weight.
            card.bestID =
                (heaviest?.bestInYear ?? heaviest?.best)?.workoutID
                ?? liftBests.heaviestSets(id).max { a, b in
                    a.weight.isLighter(than: b.weight)
                        || (!b.weight.isLighter(than: a.weight) && (a.reps, b.day) < (b.reps, a.day))
                }?.workoutID
            (card.change, card.isStart) = (lift.lately, lift.isStartingPoint)
            card.next = lift.next.map(RecordCard.Next.weight)
            card.pausedBy = sore.first { areas[$0.status.area] != nil }?.id
            for estimate in liftBests.estimates(id, in: unit, today: today) {
                card.estimates[estimate.from.workoutID] = estimate
            }
            cards.append(card)
        }

        // MARK: Jumps
        let jumps = results.compactMap { result -> JumpResult? in
            guard let kind = JumpKind(rawValue: result.body.what),
                let unit = JumpResult.Unit(rawValue: result.body.unit.rawValue)
            else { return nil }
            let day = result.body.day.date
            return JumpResult(
                id: result.id.text, day: day, kind: kind,
                method: ResultMethod(rawValue: result.body.method) ?? .other, milli: result.body.valueMilli,
                unit: unit, isOverLimit: limits.run(on: day, km: nil, most: nil, effort: nil, isRace: true))
        }
        let jumpRecords = JumpRecords(jumps, config: config)
        var seen: Set<RecordKey> = []
        for (kind, method) in jumps.map({ ($0.kind, $0.method) })
        where seen.insert(.jump(kind, method)).inserted {
            let rows = jumpRecords.results(kind, method).map { jump in
                RecordRow(
                    id: jump.id, day: jump.day, value: .jump(milli: jump.milli, jump.unit), method: method,
                    isRace: false, origin: .typed, note: typed[jump.id]?.note, answer: nil, about: nil)
            }
            guard !rows.isEmpty else { continue }
            var card = RecordCard(key: .jump(kind, method), exercise: nil, unit: unit, rows: rows)
            let jump = jumpRecords.card(kind, method, today: today, state: runState)
            card.bestID = (jump.bestInYear ?? jump.best)?.id
            (card.change, card.isStart) = (jump.lately, jump.isStartingPoint)
            card.pausedBy = sore.first { $0.status.area.affectsRunning }?.id
            cards.append(card)
        }
        for index in cards.indices {
            cards[index].recent = cards[index].rows.count {
                (0..<config.recentDays).contains(today.days(since: $0.day))
            }
        }
        // The same order each time, also for those done equally often.
        self.cards = cards.enumerated().sorted {
            ($1.element.recent, $0.element.order, $0.offset) < (
                $0.element.recent, $1.element.order, $1.offset
            )
        }.map(\.element)

        // MARK: What to say
        // What was said in the 14 days before a workout follows from the ones before it. So this goes through the last
        // 90 days again each time, and the answer is the same on every look and after a restart.
        let from = today.adding(days: -HealthImport.months * 30)
        func isNew(_ day: LocalDate) -> Bool { (0..<config.lineDays).contains(today.days(since: day)) }
        var notes: [RecordID: RecordNote] = [:]
        var said: [RecordSubject: LocalDate] = [:]
        func say(_ line: RecordLine?, on day: LocalDate) {
            if let line, line.kind == .newBest || line.kind == .bestInAYear { said[line.subject] = day }
        }
        if areRunsRead {
            for run in runs.all where run.day >= from && run.day <= today {
                // It was said before the user took it back.
                if run.answer == false {
                    let open = efforts.map { effort in
                        var effort = effort
                        if effort.workoutID == run.id.text { effort.answer = nil }
                        return effort
                    }
                    let before = RunRecords(efforts: open, typed: typedRuns, config: config)
                    say(before.line(for: run.id.text, lastSaid: said), on: run.day)
                    if isNew(run.day) {
                        notes[run.id] = RecordNote(
                            what: .notARecord, key: .run(.k1, isTreadmill: false), about: run.id)
                    }
                    continue
                }
                let line = runRecords.line(for: run.id.text, lastSaid: said)
                say(line, on: run.day)
                guard isNew(run.day), !runState.isSore, !runState.isIll else { continue }
                if let question = questions[run.id.text] {
                    notes[run.id] = RecordNote(
                        what: .asks(question.row, comparedWith: question.comparedWith), key: question.key,
                        about: run.id)
                } else if let line, case .run(let result) = line.result {
                    notes[run.id] = RecordNote(
                        what: .line(line),
                        key: .run(result.distance, isTreadmill: result.method == .treadmill), about: run.id)
                }
            }
        }
        for lift in lifts.lifts where (from...today).contains(lift.day.date) {
            let (id, day) = (lift.id.text, lift.day.date)
            let hasRefused = allLifts.contains { $0.workoutID == id && isRefused($0) }
            let shown =
                hasRefused ? bests(allLifts.filter { $0.workoutID == id || !isRefused($0) }) : liftBests
            guard let line = shown.line(for: id, lastSaid: said), case .lift(let mark) = line.result,
                let about = lifts.place(id, mark.exerciseID)
            else { continue }
            say(line, on: day)
            let areas = rules[mark.exerciseID]?.areas ?? [:]
            let state = cardState(isRun: false) { areas[$0] != nil }
            guard isNew(day), !state.isSore, !state.isIll else { continue }
            let isTakenBack = lifts.answer(id, mark.exerciseID) == false
            notes[lift.id] = RecordNote(
                what: isTakenBack ? .notARecord : .line(line), key: .lift(mark.exerciseID), about: about)
        }
        self.notes = notes
    }
}

extension RecordCard {
    /// Lifts, runs, then jumps.
    fileprivate var order: Int {
        switch key {
        case .lift: 0
        case .run: 1
        case .jump: 2
        }
    }
}

// MARK: Runs

/// Every run that counts, once each, with what is known and was said about it.
private struct RunsOnRecord {
    struct Run {
        let id: RecordID
        let day: LocalDate
        let km: Double?
        /// The furthest our own recorder let it go.
        let most: Double?
        let effort: Double?
        let isRace: Bool
        let answer: Bool?
        let isIndoor: Bool?
        /// `nil` until it was read, and for a run whose distance is wrong.
        let efforts: Saved<SavedRunEffort>?
        let end: Date
    }

    /// Oldest first.
    let all: [Run]
    let byID: [String: Run]
    /// Of runs, rides and everything else but walks.
    let trainingDays: [LocalDate]

    init(_ reader: Reader) throws {
        let workouts = try reader.all(Store::Workout.self)
        trainingDays = workouts.filter { $0.body.counts && $0.body.type != "walk" }.map(\.body.day.date)
        let runs = workouts.filter { $0.body.counts && $0.body.type == "run" }
        let ofDay = Dictionary(grouping: runs, by: \.body.day.date)

        // An answer can be about a copy, or about our own record of the run.
        var same = Dictionary(
            uniqueKeysWithValues: workouts.filter { !$0.body.counts }.map {
                ($0.id, $0.body.groupID ?? $0.id)
            })
        var ours: [RecordID: RunSession] = [:]
        for session in try reader.all(RunSession.self) {
            let day = session.body.day.date
            let near = [day, day.adding(days: -1), day.adding(days: 1)].flatMap { ofDay[$0] ?? [] }
            guard let run = near.first(where: { session.body.isRun($0.body) }) else { continue }
            same[session.id] = run.id
            ours[run.id] = session.body
        }
        var replies: [String: [RecordID: JSON]] = [:]
        for answer in try reader.all(Answer.self).sorted(by: {
            ($0.editedAt, $0.deviceID) < ($1.editedAt, $1.deviceID)
        }) {
            guard let id = answer.body.workoutUUID else { continue }
            replies[answer.body.question, default: [:]][same[id] ?? id] = answer.body.value
        }
        func reply(_ question: String, _ id: RecordID) -> Bool? {
            replies[question]?[id].flatMap(Bool.init(json:))
        }
        let efforts = Dictionary(
            uniqueKeysWithValues: try reader.all(SavedRunEffort.self).map { ($0.body.workoutUUID, $0) })

        all = runs.filter { reply(Question.leftOut, $0.id) != true }.map { run in
            let isWrong = reply(Question.wrongDistance, run.id) == true
            let ours = ours[run.id]
            return Run(
                id: run.id, day: run.body.day.date, km: isWrong ? nil : run.body.km ?? ours?.km,
                most: ours?.mostKm, effort: run.body.effort,
                isRace: reply(Question.wasRace, run.id) == true,
                answer: reply(Question.notARecord, run.id).map { !$0 },
                isIndoor: run.body.indoor ?? ours?.indoor, efforts: isWrong ? nil : efforts[run.id],
                end: run.body.endedAt.date)
        }.sorted { ($0.end, $0.id) < ($1.end, $1.id) }
        byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id.text, $0) })
    }

    func efforts(isOverLimit: (Run) -> Bool) -> [RunEffort] {
        let late = Double(RecordConfig().lineDays) * 86_400
        return all.compactMap { run in
            guard let saved = run.efforts else { return nil }
            let times = saved.body.efforts.compactMap { stretch in
                RunDistance(rawValue: stretch.what).map { ($0, Int((stretch.seconds * 1000).rounded())) }
            }
            return RunEffort(
                workoutID: run.id.text, day: run.day, isIndoor: run.isIndoor, meters: (run.km ?? 0) * 1000,
                stretches: BestStretches(
                    isTrusted: saved.body.trusted, times: Dictionary(uniqueKeysWithValues: times)),
                isOverLimit: isOverLimit(run), answer: run.answer,
                isFromBefore: saved.editedAt.date.timeIntervalSince(run.end) > late)
        }
    }
}

// MARK: Lifts

/// Every exercise of every finished lift, with what was said about it. A lift that is in a file and in our own log is
/// here once.
private struct LiftsOnRecord {
    struct Exercise {
        let name: String
        let rules: LiftExercise
    }

    private struct Place: Hashable {
        let lift: String
        let exercise: String
    }

    /// Oldest first.
    let lifts: [LiftSummary]
    let entries: [LiftedExercise]
    let exercises: [String: Exercise]
    /// What an answer about an exercise in a lift is saved under.
    private let places: [Place: RecordID]
    private let answers: [Place: Bool]

    var days: [LocalDate] { lifts.map(\.day.date) }

    init(_ reader: Reader, _ lifting: Lifting) throws {
        let finished = Array(lifting.past.reversed())
        let twoADay = Dictionary(grouping: finished, by: \.day).values.filter { $0.count > 1 }
        let twins = try twoADay.reduce(into: Set<RecordID>()) { twins, lifts in
            twins.formUnion(try lifts.compactMap { try reader.lift($0.id) }.ownTwins().keys)
        }
        lifts = finished.filter { !twins.contains($0.id) }
        let done = try reader.exercisesDone().filter { !twins.contains($0.lift) }
        places = Dictionary(
            done.map { (Place(lift: $0.lift.text, exercise: $0.exercise.text), $0.id) },
            uniquingKeysWith: { first, _ in first })

        var said: [RecordID: Bool] = [:]
        for answer in try reader.all(Answer.self).sorted(by: {
            ($0.editedAt, $0.deviceID) < ($1.editedAt, $1.deviceID)
        }) where answer.body.question == Question.notARecord {
            guard let id = answer.body.workoutUUID else { continue }
            said[id] = Bool(json: answer.body.value).map { !$0 }
        }
        answers = places.compactMapValues { said[$0] }

        var exercises = Dictionary(
            uniqueKeysWithValues: lifting.exercises.map { id, saved in
                (id.text, Exercise(name: saved.name, rules: saved.exercise(id)))
            })
        for known in KnownExercise.all where exercises[known.id.text] == nil {
            exercises[known.id.text] = Exercise(name: known.name, rules: known.saved.exercise(known.id))
        }
        // One that isn't saved any more is as it was in its last lift.
        let latest = Dictionary(done.map { ($0.exercise, $0.lift) }) { $1 }
        for (id, lift) in latest where exercises[id.text] == nil {
            let plan = try reader.lift(lift)?.exercises.last { $0.plan.exercise.id == id.text }?.plan
            if let plan { exercises[id.text] = Exercise(name: plan.name, rules: plan.exercise) }
        }
        self.exercises = exercises
        entries = try Set(done.map(\.exercise)).sorted().flatMap { try reader.history(of: $0) }
            .filter { entry in RecordID(entry.workoutID).map { !twins.contains($0) } ?? true }
    }

    func place(_ lift: String, _ exercise: String) -> RecordID? {
        places[Place(lift: lift, exercise: exercise)]
    }
    func answer(_ lift: String, _ exercise: String) -> Bool? {
        answers[Place(lift: lift, exercise: exercise)]
    }
    func answer(_ entry: LiftedExercise) -> Bool? { answer(entry.workoutID, entry.exerciseID) }

    /// The exercise that a typed result is about.
    func exercise(of result: SavedResult) -> String? {
        guard result.what.hasPrefix("lift_") else { return nil }
        let id = result.exerciseID ?? KnownExercise.all.first { $0.resultName == result.what }?.id
        return id.flatMap { exercises[$0.text] == nil ? nil : $0.text }
    }
}

extension KnownExercise {
    /// Its `what` in a typed result, such as `lift_bench_press`. Part of saved data.
    var resultName: String { "lift_" + name.resultWords }
}

extension String {
    fileprivate var resultWords: String {
        lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "_")
    }
}
