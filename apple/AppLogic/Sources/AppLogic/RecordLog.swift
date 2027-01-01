import Core
import Foundation
import Store

/// What a card is about. Road and treadmill never mix, and neither do two ways of measuring a jump.
public enum RecordKey: Hashable, Sendable {
    case run(RunDistance, isTreadmill: Bool)
    /// By the ID of the exercise.
    case lift(String)
    case jump(JumpKind, ResultMethod)
    /// The pace of easy runs at about the same heart rate.
    case easyRuns(isTreadmill: Bool)
    /// How long both take in a week, together.
    case walksAndRides
    case longestRun
}

/// One result on a card: a time inside a run, the heaviest set of a lift, or what the user typed.
public struct RecordRow: Identifiable, Hashable, Sendable {
    public enum Value: Hashable, Sendable {
        case time(milliseconds: Int)
        case lift(Weight, reps: Int, isSeconds: Bool)
        case jump(milli: Int, JumpResult.Unit)
        /// An easy run: seconds a kilometer, and beats a minute.
        case pace(Double, heartRate: Double)
        case active(Active, minutes: Double)
        case distance(km: Double)
    }

    public enum Active: Hashable, Sendable { case walk, ride }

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
    /// What it was before that. "Undo" goes back to it.
    public let answerBefore: Bool?
    /// Where the user said that the run was. `nil` if Health says it, or nobody.
    public let place: RunPlace?
    /// What an answer about it is saved under. `nil` for a typed one, which can be corrected instead.
    public let about: RecordID?
}

/// The answers of `Core` for one distance, exercise or jump, with every result behind them.
public struct RecordCard: Identifiable, Sendable {
    public enum Next: Hashable, Sendable {
        case seconds(Int)
        case weight(Weight)
        /// Minutes, of the ones that the user does.
        case active(walk: Int?, ride: Int?)
        /// Next week's pattern, in minutes.
        case runWalk(run: Int, walk: Int)
    }

    /// How it is now, for a card that isn't about one best result.
    public enum Now: Hashable, Sendable {
        /// Seconds a kilometer.
        case pace(Double)
        case weekly(WeeklyMinutes)
    }

    public let key: RecordKey
    /// The day that it was worked out for.
    public let today: LocalDate
    /// The name of an exercise and what it is done with.
    public let exercise: (name: String, equipment: LiftEquipment)?
    /// What the user lifts in.
    public let unit: WeightUnit
    /// What the user runs in.
    public let distances: Core::DistanceUnit
    /// Oldest first, also those that don't count.
    public let rows: [RecordRow]
    /// The best of the past year if the best ever is older.
    public fileprivate(set) var bestID: String?
    public fileprivate(set) var change: Change?
    public fileprivate(set) var next: Next?
    public fileprivate(set) var now: Now?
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
    /// A sore spot, being ill, or the first weeks after a break. Then nothing says how to get better at it.
    public fileprivate(set) var isHeldBack = false
    /// How often it was done in the last 28 days. `nil` until the results are counted.
    fileprivate var recent: Int?

    public var id: RecordKey { key }
    public var best: RecordRow? { rows.first { $0.id == bestID } }

    /// What the line over time goes through.
    public var points: [RecordRow] {
        rows.filter { row in
            switch key {
            case .run: status[row.id] == .counts
            case .lift: estimates[row.id] != nil
            case .jump, .easyRuns: true
            case .walksAndRides, .longestRun: false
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
    /// The user's last word on it, as in `RecordRow`. The switch goes back to it.
    public let answer: Bool?
}

/// The user's bests and everything behind them, worked out from what is saved: runs in Health, the lift log, what was
/// typed, and what the user said about them. Nothing here is kept, and nothing here is ever in a pick.
public struct RecordLog: Sendable {
    public let today: LocalDate
    /// What the user lifts in.
    public let unit: WeightUnit
    /// What was done most in the last 28 days first.
    public let cards: [RecordCard]
    /// Old runs with times that nobody has said the place of. They don't count, and are asked about all at once.
    /// Empty until every run was looked at, so that the number doesn't grow while someone reads it.
    public let unplaced: [RecordID]
    /// Nothing was saved while this was read. Otherwise some of that may be missing here, and it has to be read again.
    public let isWhole: Bool
    /// By the workout in Health, or the lift. Only of the last days, so nothing old ever brings a message.
    private let notes: [RecordID: RecordNote]
    private let typed: [String: SavedResult]

    public func note(on workout: RecordID) -> RecordNote? { notes[workout] }
    public func card(_ key: RecordKey) -> RecordCard? { cards.first { $0.key == key } }
    /// A typed result as it is saved, to correct it.
    public func result(_ id: String) -> SavedResult? { typed[id] }

    /// Reads and works out a lot, so only do it away from the screen, and never for a pick. It reads in short parts, so
    /// nothing that is saved meanwhile waits for it. See `RecordReading`.
    ///
    /// - Parameter areRunsRead: Every run in Health was looked at. Until then a faster one may still turn up, so
    ///   nothing is said about a run.
    public init(_ store: Store, _ known: Known, _ lifting: Lifting, areRunsRead: Bool) throws {
        let config = RecordConfig()
        let reading = try RecordReading(
            store, known, lifting.past.reversed(),
            exercises: Set(lifting.exercises.keys).union(KnownExercise.ids))
        isWhole = reading.isWhole
        let limits = OverLimits(reading.picks, known)
        let runs = RunsOnRecord(reading)
        let lifts = LiftsOnRecord(reading, lifting)
        let today = known.today
        self.today = today
        let unit = lifting.gym?.body.gear.unit ?? .kg
        self.unit = unit
        let distances = known.config.plan.unit
        let results = reading.results
        let typed = Dictionary(results.map { ($0.id.text, $0.body) }) { $1 }
        self.typed = typed

        // What the rest of the app knows today.
        let timeOff = TimeOff.last(in: runs.trainingDays + lifts.days, today: today, config: config)
        let sore = known.spots.filter { $0.status.state.isBad }
        func cardState(isRun: Bool, off: TimeOff?, _ loads: (BodyArea) -> Bool) -> CardState {
            CardState(
                isSore: sore.contains { loads($0.status.area) },
                isIll: known.wellbeing.isIll || !known.wellbeing.emergencies.isEmpty,
                hasRace: isRun && known.race.map { $0.day >= today } == true, timeOff: off)
        }
        func isHeldBack(_ state: CardState) -> Bool {
            var state = state
            state.hasRace = false
            return !state.showsNextMark(today: today, config: config)
        }
        let runState = cardState(isRun: true, off: timeOff, \.affectsRunning)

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

        // MARK: Easy runs
        let soreForRunning = sore.first { $0.status.area.affectsRunning }?.id
        let easyRuns = runs.easy(known)
        let nextRunWalk =
            runState.showsNextMark(today: today, config: config)
            ? known.log.nextRunWalk(
                on: today, pain: known.spots.map(\.record), statuses: known.spots.map(\.status),
                config: known.config) : nil
        let isOnTreadmill = easyRuns.last?.isIndoor == true
        for isTreadmill in [false, true] {
            let these = easyRuns.filter { $0.isIndoor == isTreadmill }
            let efforts = these.map(\.effort)
            let rows = these.filter {
                config.isComparable($0.effort)
                    && (0..<config.earlierDays.upperBound).contains(today.days(since: $0.effort.day))
            }.map { run in
                RecordRow(
                    id: run.id.text, day: run.effort.day,
                    value: .pace(run.effort.pace, heartRate: run.effort.heartRate ?? 0),
                    method: isTreadmill ? .treadmill : .watch, isRace: false, origin: .recorded, note: nil,
                    answer: nil, answerBefore: nil, place: nil, about: nil)
            }
            var card = RecordCard(
                key: .easyRuns(isTreadmill: isTreadmill), today: today, exercise: nil, unit: unit,
                distances: distances, rows: rows)
            card.now = config.easyPaceNow(efforts, today: today, state: runState).map(RecordCard.Now.pace)
            card.change = config.easyPace(efforts, today: today, state: runState)
            let recent = these.count { (0..<config.recentDays).contains(today.days(since: $0.effort.day)) }
            // Somebody who doesn't run has no card about it.
            if isTreadmill == isOnTreadmill, recent > 0 {
                card.next = nextRunWalk.map { .runWalk(run: $0.run, walk: $0.walk) }
            }
            card.pausedBy = soreForRunning
            card.recent = recent
            // With too few to go by there is nothing to say.
            if card.now != nil || card.change != nil || card.next != nil { cards.append(card) }
        }

        // MARK: Walks and rides
        let active = known.workouts.compactMap { saved -> (row: RecordRow, session: ActiveSession)? in
            let workout = saved.body
            guard
                let kind: RecordRow.Active = workout.type == "walk"
                    ? .walk : workout.type == "ride" ? .ride : nil,
                (0..<config.earlierDays.upperBound).contains(today.days(since: workout.day.date))
            else { return nil }
            let day = workout.day.date
            let row = RecordRow(
                id: saved.id.text, day: day, value: .active(kind, minutes: workout.minutes), method: .other,
                isRace: false, origin: .recorded, note: nil, answer: nil, answerBefore: nil, place: nil,
                about: nil)
            return (
                row,
                ActiveSession(
                    day: day, minutes: workout.minutes,
                    isOverLimit: limits.run(on: day, km: nil, most: nil, effort: nil, isRace: true))
            )
        }
        if !active.isEmpty, let from = known.history.from {
            // Somebody who only walks has no other training days, so a break is one from walking too.
            let days = runs.trainingDays + lifts.days + runs.walkDays
            let state = cardState(
                isRun: false, off: TimeOff.last(in: days, today: today, config: config), \.affectsRunning)
            func next(_ kind: RecordRow.Active) -> Int? {
                let these = active.filter {
                    if case .active(kind, _) = $0.row.value { true } else { false }
                }
                return config.nextMinutes(these.map(\.session), today: today, state: state)
            }
            var card = RecordCard(
                key: .walksAndRides, today: today, exercise: nil, unit: unit, distances: distances,
                rows: active.map(\.row))
            let minutes = config.weeklyMinutes(
                active.map(\.session), historyStart: from, today: today, state: state)
            card.now = minutes.recent.map { _ in .weekly(minutes) }
            let (walk, ride) = (next(.walk), next(.ride))
            if walk != nil || ride != nil { card.next = .active(walk: walk, ride: ride) }
            card.pausedBy = soreForRunning
            card.recent = card.rows.count {
                (0..<config.recentDays).contains(today.days(since: $0.day))
            }
            if card.now != nil || card.next != nil { cards.append(card) }
        }

        // MARK: Longest run
        let longest = config.longestRuns(runs.distances, today: today)
        if let first = longest.first {
            // A longer one that the user took out stays in sight, to bring it back.
            let out = runs.distances.filter { $0.answer == false && $0.meters > first.meters }
            let rows = (longest + out).sorted { ($0.day, $0.workoutID) < ($1.day, $1.workoutID) }
                .compactMap { runs.byID[$0.workoutID] }.map { run in
                    RecordRow(
                        id: run.id.text, day: run.day, value: .distance(km: run.km ?? 0),
                        method: run.isIndoor == true ? .treadmill : .watch, isRace: run.isRace,
                        origin: .recorded, note: nil, answer: run.answer.now,
                        answerBefore: run.answer.before, place: nil, about: run.id)
                }
            var card = RecordCard(
                key: .longestRun, today: today, exercise: nil, unit: unit, distances: distances, rows: rows)
            card.bestID = first.workoutID
            cards.append(card)
        }

        // MARK: Times
        /// By the run. The longest distance stands for all of it.
        var questions: [String: (key: RecordKey, row: RecordRow, comparedWith: Int?)] = [:]
        var unplaced: Set<String> = []
        for distance in RunDistance.allCases {
            for isTreadmill in [false, true] {
                let everything = runRecords.results(distance, treadmill: isTreadmill)
                unplaced.formUnion(everything.filter { $0.status == .unplaced }.map(\.id))
                let results = everything.filter { $0.status != .unplaced }
                guard results.contains(where: { $0.status != .impossible }) else { continue }
                let key = RecordKey.run(distance, isTreadmill: isTreadmill)
                let rows = results.map { result in
                    let run = result.isTyped ? nil : runs.byID[result.id]
                    let saved = typed[result.id]
                    return RecordRow(
                        id: result.id, day: result.day, value: .time(milliseconds: result.milliseconds),
                        method: result.method, isRace: run?.isRace ?? saved?.race ?? (result.method == .race),
                        origin: result.isTyped ? .typed : .recorded, note: saved?.note,
                        answer: run?.answer.now, answerBefore: run?.answer.before, place: run?.place,
                        about: run?.id)
                }
                var card = RecordCard(
                    key: key, today: today, exercise: nil, unit: unit, distances: distances,
                    rows: rows)
                let run = runRecords.card(distance, treadmill: isTreadmill, today: today, state: runState)
                card.bestID = (run.bestInYear ?? run.best)?.id
                (card.change, card.isStart) = (run.lately, run.isStartingPoint)
                card.next = run.next.map(RecordCard.Next.seconds)
                card.isHeldBack = isHeldBack(runState)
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

        self.unplaced = areRunsRead ? runs.all.map(\.id).filter { unplaced.contains($0.text) } : []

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
        func isRefused(_ entry: LiftedExercise) -> Bool {
            lifts.answer(entry.workoutID, entry.exerciseID).now == false
        }
        let countingLifts = allLifts.filter { !isRefused($0) }
        let liftBests = bests(countingLifts)
        // The rows also have those that are no record.
        let everyLift = bests(allLifts)
        for (id, exercise) in lifts.exercises.sorted(by: { ($0.value.name, $0.key) < ($1.value.name, $1.key) }
        ) {
            let marks = everyLift.heaviestSets(id)
            guard !marks.isEmpty else { continue }
            let rows = marks.map { mark in
                let answer = lifts.answer(mark.workoutID, id)
                return RecordRow(
                    id: mark.workoutID, day: mark.day,
                    value: .lift(mark.weight, reps: mark.reps, isSeconds: mark.isSeconds), method: .lifted,
                    isRace: false,
                    origin: RecordRow.Origin(mark.origin),
                    note: typed[mark.workoutID]?.note, answer: answer.now, answerBefore: answer.before,
                    place: nil, about: lifts.place(mark.workoutID, id))
            }
            var card = RecordCard(
                key: .lift(id), today: today, exercise: (exercise.name, exercise.rules.equipment), unit: unit,
                distances: distances, rows: rows)
            let areas = exercise.rules.areas
            let lift = liftBests.card(
                id, book: lifting.book, today: today,
                state: cardState(isRun: false, off: timeOff) { areas[$0] != nil })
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
            card.isHeldBack = isHeldBack(cardState(isRun: false, off: timeOff) { areas[$0] != nil })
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
                    isRace: false, origin: .typed, note: typed[jump.id]?.note, answer: nil,
                    answerBefore: nil, place: nil, about: nil)
            }
            guard !rows.isEmpty else { continue }
            var card = RecordCard(
                key: .jump(kind, method), today: today, exercise: nil, unit: unit, distances: distances,
                rows: rows)
            let jump = jumpRecords.card(kind, method, today: today, state: runState)
            card.bestID = (jump.bestInYear ?? jump.best)?.id
            (card.change, card.isStart) = (jump.lately, jump.isStartingPoint)
            card.isHeldBack = isHeldBack(runState)
            card.pausedBy = sore.first { $0.status.area.affectsRunning }?.id
            cards.append(card)
        }
        for index in cards.indices where cards[index].recent == nil {
            cards[index].recent = cards[index].rows.count {
                (0..<config.recentDays).contains(today.days(since: $0.day))
            }
        }
        // The same order each time, also for those done equally often.
        self.cards = cards.enumerated().sorted {
            ($1.element.recent ?? 0, $0.element.order, $0.offset) < (
                $0.element.recent ?? 0, $1.element.order, $1.offset
            )
        }.map(\.element)

        // MARK: What to say
        // What was said in the 14 days before a workout follows from the ones before it. So this goes through the last
        // 90 days again each time, and the answer is the same on every look and after a restart.
        let from = today.adding(days: -HealthImport.months * 30)
        func isNew(_ day: LocalDate) -> Bool { (0..<config.lineDays).contains(today.days(since: day)) }
        var notes: [RecordID: RecordNote] = [:]
        var said: [RecordSubject: LocalDate] = [:]
        /// A line is there for a week. It wasn't said if it was held back on every one of those days, or if the app only
        /// read the run after them.
        func say(_ line: RecordLine?, of day: LocalDate, from first: LocalDate, _ loads: (BodyArea) -> Bool) {
            guard let line, line.kind == .newBest || line.kind == .bestInAYear else { return }
            let last = min(day.adding(days: config.lineDays - 1), today)
            guard first <= last else { return }
            let days = (0...last.days(since: first)).lazy.map { first.adding(days: $0) }
            if let seen = days.first(where: { !limits.isPaused(on: $0, where: loads) }) {
                said[line.subject] = seen
            }
        }
        if areRunsRead {
            for run in runs.all where run.day >= from && run.day <= today {
                // It was said before the user took it back.
                if run.answer.now == false {
                    let open = efforts.map { effort in
                        var effort = effort
                        if effort.workoutID == run.id.text { effort.answer = nil }
                        return effort
                    }
                    let before = RunRecords(efforts: open, typed: typedRuns, config: config)
                    say(
                        before.line(for: run.id.text, lastSaid: said), of: run.day, from: run.readOn,
                        \.affectsRunning)
                    if isNew(run.day) {
                        notes[run.id] = RecordNote(
                            what: .notARecord, key: .run(.k1, isTreadmill: false), about: run.id,
                            answer: false)
                    }
                    continue
                }
                let line = runRecords.line(for: run.id.text, lastSaid: said)
                say(line, of: run.day, from: run.readOn, \.affectsRunning)
                guard isNew(run.day), !runState.isSore, !runState.isIll else { continue }
                if let question = questions[run.id.text] {
                    notes[run.id] = RecordNote(
                        what: .asks(question.row, comparedWith: question.comparedWith), key: question.key,
                        about: run.id, answer: run.answer.now)
                } else if let line, case .run(let result) = line.result {
                    notes[run.id] = RecordNote(
                        what: .line(line),
                        key: .run(result.distance, isTreadmill: result.method == .treadmill), about: run.id,
                        answer: run.answer.now)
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
            let areas = rules[mark.exerciseID]?.areas ?? [:]
            say(line, of: day, from: day) { areas[$0] != nil }
            let state = cardState(isRun: false, off: timeOff) { areas[$0] != nil }
            guard isNew(day), !state.isSore, !state.isIll else { continue }
            let answer = lifts.answer(id, mark.exerciseID).now
            notes[lift.id] = RecordNote(
                what: answer == false ? .notARecord : .line(line), key: .lift(mark.exerciseID), about: about,
                answer: answer)
        }
        self.notes = notes
    }
}

extension RecordCard {
    /// Lifts, runs, then jumps.
    fileprivate var order: Int {
        switch key {
        case .lift: 0
        case .easyRuns, .walksAndRides, .run: 1
        case .jump: 2
        case .longestRun: 3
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
        let answer: RecordReplies.IsRecord
        let isIndoor: Bool?
        /// Where the user said it was. `nil` if Health says it.
        let place: RunPlace?
        /// `nil` until it was read, and for a run whose distance is wrong.
        let efforts: SavedRunEffort?
        /// So long after it the app first knew its times.
        let secondsUntilRead: Double
        /// From start to end.
        let seconds: Double

        /// The first day on which something could be said about it.
        var readOn: LocalDate { day.adding(days: max(0, Int(secondsUntilRead / 86_400))) }
    }

    /// Oldest first.
    let all: [Run]
    let byID: [String: Run]
    /// Of runs, rides and everything else but walks.
    let trainingDays: [LocalDate]
    let walkDays: [LocalDate]

    init(_ reading: RecordReading) {
        let workouts = reading.workouts
        trainingDays = workouts.filter { $0.body.counts && $0.body.type != "walk" }.map(\.body.day.date)
        walkDays = workouts.filter { $0.body.counts && $0.body.type == "walk" }.map(\.body.day.date)
        let runs = workouts.filter { $0.body.counts && $0.body.type == "run" }
            .sorted { ($0.body.endedAt, $0.id) < ($1.body.endedAt, $1.id) }
        let ofDay = Dictionary(grouping: runs, by: \.body.day.date)

        // An answer can be about a copy, or about our own record of the run.
        var same = Dictionary(
            workouts.filter { !$0.body.counts }.map { ($0.id, $0.body.groupID ?? $0.id) }
        ) { $1 }
        var ours: [RecordID: RunSession] = [:]
        for session in reading.sessions {
            let day = session.body.day.date
            let near = [day, day.adding(days: -1), day.adding(days: 1)].flatMap { ofDay[$0] ?? [] }
            guard let run = near.first(where: { session.body.isRun($0.body) }) else { continue }
            same[session.id] = run.id
            ours[run.id] = session.body
        }
        let replies = RecordReplies(reading.answers, same: same)
        let efforts = Dictionary(reading.efforts.map { ($0.body.workoutUUID, $0) }) { $1 }

        all = runs.filter { !replies.isTrue(Question.leftOut, $0.id) }.map { run in
            let isWrong = replies.isTrue(Question.wrongDistance, run.id)
            let ours = ours[run.id]
            let known = run.body.indoor ?? ours?.indoor
            let place = known == nil ? replies.places[run.id] : nil
            let read = efforts[run.id]
            return Run(
                id: run.id, day: run.body.day.date, km: isWrong ? nil : run.body.km ?? ours?.km,
                most: ours?.mostKm, effort: run.body.effort,
                isRace: replies.isTrue(Question.wasRace, run.id), answer: replies.isRecord(run.id),
                isIndoor: known ?? place.map { $0 == .treadmill }, place: place,
                efforts: isWrong ? nil : read?.body,
                secondsUntilRead: read?.editedAt.date.timeIntervalSince(run.body.endedAt.date) ?? 0,
                seconds: run.body.endedAt.date.timeIntervalSince(run.body.startedAt.date))
        }
        byID = Dictionary(all.map { ($0.id.text, $0) }) { $1 }
    }

    /// Every run, for how far it was. 0 is a distance that nobody knows, or one that nobody can run in that time.
    var distances: [RunEffort] {
        all.map { run in
            let km = run.km ?? 0
            let isPossible = run.seconds >= RecordConfig().fastestPace * km
            return RunEffort(
                workoutID: run.id.text, day: run.day, isIndoor: run.isIndoor,
                meters: isPossible ? km * 1000 : 0, stretches: BestStretches(isTrusted: false, times: [:]),
                answer: run.answer.now)
        }
    }

    /// Easy and long runs, as the rules for pace count them, of the days that those look at. Oldest first. One of an
    /// unknown place isn't here, because road and treadmill never mix.
    func easy(_ known: Known) -> [(id: RecordID, isIndoor: Bool, effort: EasyEffort)] {
        let workouts = Dictionary(known.workouts.map { ($0.id, $0.body) }) { $1 }
        return known.history.runs.sorted { ($0.start, $0.id) < ($1.start, $1.id) }.compactMap { run in
            guard run.kind != .race, run.kind != .quality,
                run.kind != nil || (run.effort?.value ?? 0) < known.config.training.hardEffort,
                known.log[run.day]?.possibleRaceKm != run.km,
                let id = known.runRecords[run.id], let indoor = byID[id.text]?.isIndoor,
                let workout = workouts[id]
            else { return nil }
            return (
                id, indoor,
                EasyEffort(
                    day: run.day, minutes: workout.activeMin ?? 0, meters: run.km * 1000,
                    heartRate: workout.avgHR)
            )
        }
    }

    func efforts(isOverLimit: (Run) -> Bool) -> [RunEffort] {
        let late = Double(RecordConfig().lineDays) * 86_400
        return all.compactMap { run in
            guard let saved = run.efforts else { return nil }
            let times = saved.efforts.compactMap { stretch in
                RunDistance(rawValue: stretch.what).map { ($0, Int((stretch.seconds * 1000).rounded())) }
            }
            return RunEffort(
                workoutID: run.id.text, day: run.day, isIndoor: run.isIndoor, meters: (run.km ?? 0) * 1000,
                stretches: BestStretches(
                    isTrusted: saved.trusted, times: Dictionary(uniqueKeysWithValues: times)),
                isOverLimit: isOverLimit(run), answer: run.answer.now,
                isFromBefore: run.secondsUntilRead > late)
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
    private let answers: [Place: RecordReplies.IsRecord]

    var days: [LocalDate] { lifts.map(\.day.date) }

    init(_ reading: RecordReading, _ lifting: Lifting) {
        let twins = Dictionary(grouping: reading.twoADay, by: \.day).values
            .reduce(into: Set<RecordID>()) { $0.formUnion($1.ownTwins().keys) }
        lifts = lifting.past.reversed().filter { !twins.contains($0.id) }
        let done = reading.done.filter { !twins.contains($0.lift) }
        entries = done.map(\.entry)
        places = Dictionary(
            done.map { (Place(lift: $0.lift.text, exercise: $0.exercise.text), $0.id) },
            uniquingKeysWith: { first, _ in first })
        let replies = RecordReplies(reading.answers)
        answers = places.mapValues(replies.isRecord)

        var exercises = Dictionary(
            uniqueKeysWithValues: KnownExercise.all.map {
                ($0.id.text, Exercise(name: $0.name, rules: $0.saved.exercise($0.id)))
            })
        for (id, saved) in lifting.exercises {
            exercises[id.text] = Exercise(name: saved.name, rules: saved.exercise(id))
        }
        for (id, plan) in reading.lost {
            exercises[id.text] = Exercise(name: plan.name, rules: plan.exercise)
        }
        self.exercises = exercises
    }

    func place(_ lift: String, _ exercise: String) -> RecordID? {
        places[Place(lift: lift, exercise: exercise)]
    }
    func answer(_ lift: String, _ exercise: String) -> RecordReplies.IsRecord {
        answers[Place(lift: lift, exercise: exercise)] ?? .init()
    }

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

    fileprivate static let ids = Set(all.map(\.id))
}

extension String {
    fileprivate var resultWords: String {
        lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "_")
    }
}
