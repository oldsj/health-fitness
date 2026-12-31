import Core
import Foundation
import Store

/// Everything saved that the records come from, read a little at a time. A write waits for as long as a read takes, and
/// a set, a pick or a pain check-in must never wait for records.
///
/// What is written in between can be in here only in part. That does no harm. Nothing is saved from this, and no pick
/// looks at it. Everything is found by its ID, so what is missing is left out, and nothing is there twice. `isWhole`
/// says so, and then the screen that shows it reads again.
struct RecordReading: Sendable {
    let workouts: [Saved<Store::Workout>]
    let sessions: [Saved<RunSession>]
    /// Oldest first, as they were given.
    let answers: [Saved<Answer>]
    let efforts: [Saved<SavedRunEffort>]
    let results: [Saved<SavedResult>]
    /// Of the days with a run in the last 90 days. Each has a whole plan in it.
    let picks: [Saved<Store::Pick>]
    /// Every exercise of the lifts, oldest first.
    let done: [DoneExercise]
    /// The lifts of days that have more than one.
    let twoADay: [LiftSession]
    /// Exercises that aren't saved any more, as they were in their last lift.
    let lost: [RecordID: ExercisePlan]
    /// Nothing was written meanwhile.
    let isWhole: Bool

    /// - Parameter lifts: Oldest first.
    init(_ store: Store, _ known: Known, _ lifts: [LiftSummary], exercises: Set<RecordID>) throws {
        let before = try store.read(\.changes)
        workouts = try store.inParts(Store::Workout.self)
        sessions = try store.inParts(RunSession.self, 20)
        answers = try store.inParts(Answer.self).sorted {
            ($0.editedAt, $0.deviceID) < ($1.editedAt, $1.deviceID)
        }
        efforts = try store.inParts(SavedRunEffort.self)
        results = try store.inParts(SavedResult.self)
        let first = OverLimits.first(before: known.today)
        picks = try Set(known.history.runs.map(\.day)).filter { (first...known.today).contains($0) }.sorted()
            .flatMap { day in try store.read { try $0.all(Store::Pick.self, days: Day(day)...Day(day)) } }
        done = try lifts.map(\.id).inParts(of: 10).flatMap { part in
            try store.read { try $0.exercisesDone(in: part) }
        }
        twoADay = try Dictionary(grouping: lifts, by: \.day).values.filter { $0.count > 1 }.joined()
            .compactMap { lift in try store.read { try $0.lift(lift.id) } }
        var lost: [RecordID: ExercisePlan] = [:]
        for (id, lift) in Dictionary(done.map { ($0.exercise, $0.lift) }, uniquingKeysWith: { $1 })
        where !exercises.contains(id) {
            lost[id] = try store.read { try $0.lift(lift) }?.exercises.last {
                $0.plan.exercise.id == id.text
            }?
            .plan
        }
        self.lost = lost
        isWhole = try store.read(\.changes) == before
    }
}

extension Store {
    fileprivate func inParts<Body: PlainBody>(_ type: Body.Type, _ most: Int = 50) throws -> [Saved<Body>] {
        var all: [Saved<Body>] = []
        while true {
            let next = try read { try $0.some(type, after: all.last?.id, most: most) }
            all += next
            if next.count < most { return all }
        }
    }
}

extension Array {
    func inParts(of most: Int) -> [[Element]] {
        stride(from: 0, to: count, by: most).map { Array(self[$0..<Swift.min($0 + most, count)]) }
    }
}

// MARK: What was said

/// The replies about runs and lifts, by question.
struct RecordReplies {
    /// "It's right" is `true`, and "Not a record" is `false`.
    struct IsRecord: Hashable, Sendable {
        var now: Bool?
        /// What it was before the last change.
        var before: Bool?
    }

    private var values: [String: [RecordID: [JSON]]] = [:]
    /// Of runs that Health doesn't say it of.
    private(set) var places: [RecordID: RunPlace] = [:]

    /// - Parameters:
    ///   - answers: Oldest first.
    ///   - same: What an answer about something else is about too, such as a copy of a run.
    init(_ answers: [Saved<Answer>], same: [RecordID: RecordID] = [:]) {
        for answer in answers.map(\.body) {
            if answer.question == Question.runPlace {
                guard let (place, runs) = RunPlace.read(answer.value) else { continue }
                for run in runs { places[same[run] ?? run] = place }
            } else if let id = answer.workoutUUID {
                values[answer.question, default: [:]][same[id] ?? id, default: []].append(answer.value)
            }
        }
    }

    func isTrue(_ question: String, _ id: RecordID) -> Bool {
        values[question]?[id]?.last.flatMap(Bool.init(json:)) == true
    }

    func isRecord(_ id: RecordID) -> IsRecord {
        var said = IsRecord()
        for value in values[Question.notARecord]?[id] ?? [] {
            let next = Bool(json: value).map { !$0 }
            if next != said.now { said = IsRecord(now: next, before: said.now) }
        }
        return said
    }
}

/// Where a run was, if Health doesn't say so. Part of saved data.
public enum RunPlace: String, Sendable {
    case outside, treadmill

    /// So many runs are in one answer.
    fileprivate static let most = 200

    /// The place is `nil` if it was taken back.
    fileprivate static func read(_ value: JSON) -> (RunPlace?, [RecordID])? {
        guard case .object(let fields) = value, case .array(let runs)? = fields["runs"] else { return nil }
        let place = fields["place"].flatMap(String.init(json:)).flatMap(RunPlace.init)
        return (place, runs.compactMap { String(json: $0).flatMap(RecordID.init) })
    }
}

extension Writer {
    /// Says where some runs were. `nil` takes it back.
    public func say(_ place: RunPlace?, of runs: [RecordID], on day: LocalDate) throws {
        for part in runs.inParts(of: RunPlace.most) {
            try answer(
                Question.runPlace,
                .object([
                    "place": .string(place?.rawValue ?? "open"),
                    "runs": .array(part.map { .string($0.text) }),
                ]), on: day)
        }
    }
}
