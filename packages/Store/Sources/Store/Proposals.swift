import Foundation
import GRDB

// What Claude suggests, and what became of it. See "What a proposal can say" in docs/planning.md.

/// A plan that waits for the user's yes. Only the server writes it, for Claude, and there is one at a time.
///
/// It is data. Nothing in it accepts it, marks something as done, or changes a limit or a stop. Claude can have read
/// a page that somebody else wrote, so nothing in it is taken for the app's own words either.
public struct Proposal: RecordBody {
    /// Every proposal has this ID, so a new one takes the place of the last.
    public static let id = RecordID("c1a0de00-0000-4000-8000-000000000001")!
    /// After so many days without an answer it is gone.
    public static let waitsDays = 7
    /// How far ahead it can go, with the week that it was made in.
    static let mostWeeks = 16

    /// New for each proposal. The answer to it has this ID.
    public let proposalID: RecordID
    public let madeAt: Moment
    public let madeOn: Day
    /// As it came in. The app only gets `claudeSays`.
    let says: String?
    public let madeFrom: Basis
    public let weeks: [Week]

    /// The plan as Claude saw it, from that day to Sunday. A day that isn't here wasn't known.
    public struct Basis: FieldGroup, Hashable {
        public let weekStart: Day
        let version: String
        public let days: [SeenDay]
    }

    public struct SeenDay: FieldGroup, Hashable {
        public let day: Day
        /// None on a day off.
        public let workouts: [SeenWorkout]
    }

    public struct SeenWorkout: FieldGroup, Hashable {
        public let kind: SessionKind
        public let session: Session?
        public let seconds: Int?
        public let meters: Int?
        public let isLight: Bool
        public let isDone: Bool
    }

    /// Only the days that it is about. Every other day stays as the app has it.
    public struct Week: FieldGroup, Hashable {
        let start: Day
        public let days: [PlannedDay]
    }

    /// What is still to be done on a day. What was done already isn't in it, and stays.
    public struct PlannedDay: FieldGroup, Hashable {
        public let day: Day
        public let workouts: [Workout]
    }

    public enum Session: String, FieldValue, CaseIterable {
        case quick, steady
        case shortRepeats = "short_repeats"
        case pyramid, threshold
        case longRepeats = "long_repeats"
        case racePace = "race_pace"
    }

    /// How much of something: a time, a distance, both or neither.
    public struct Length: Hashable, Sendable {
        public var seconds: Int?
        public var meters: Int?
        /// For a distance in miles, so that "3 miles" comes back as it was said.
        public var milesInThousandths: Int?

        public init(seconds: Int? = nil, meters: Int? = nil, milesInThousandths: Int? = nil) {
            (self.seconds, self.meters, self.milesInThousandths) = (seconds, meters, milesInThousandths)
        }

        public var km: Double? {
            meters.map { Double($0) / 1_000 } ?? milesInThousandths.map { Double($0) * 1.609344 / 1_000 }
        }
    }

    public struct Workout: FieldGroup, Hashable {
        public let kind: SessionKind
        public let session: Session?
        public let length: Length
        /// What repeats, in order. `nil` if Claude gave none.
        public let steps: [Block]?
        /// Which of the user's lift workouts. Without it the app takes the one that is due.
        public let workoutID: RecordID?
        public let isLight: Bool
        public let isShort: Bool
        /// What is different in the lift from the user's own workout.
        public let exercises: [ExerciseChange]?
        /// The day that the app has it on, if the proposal moves it.
        public let fromDay: Day?

        public init(
            _ kind: SessionKind, session: Session? = nil, length: Length = Length(), steps: [Block]? = nil,
            workoutID: RecordID? = nil, isLight: Bool = false, isShort: Bool = false
        ) {
            (self.kind, self.session, self.length, self.steps) = (kind, session, length, steps)
            (self.workoutID, self.isLight, self.isShort) = (workoutID, isLight, isShort)
            (exercises, fromDay) = (nil, nil)
        }
    }

    public struct Block: FieldGroup, Hashable {
        public let repeats: Int
        public let steps: [Step]

        public init(repeats: Int, steps: [Step]) { (self.repeats, self.steps) = (repeats, steps) }
    }

    public struct Step: FieldGroup, Hashable {
        public enum Effort: String, FieldValue, CaseIterable {
            case warmUp = "warm_up"
            case easy, walk, run, quick, steady, threshold
            case racePace = "race_pace"
            case hard
            case coolDown = "cool_down"
        }

        public let effort: Effort
        public let length: Length

        public init(_ effort: Effort, _ length: Length) { (self.effort, self.length) = (effort, length) }
    }

    public struct ExerciseChange: FieldGroup, Hashable {
        public let exerciseID: RecordID
        public let newExerciseID: RecordID?
        public let sets: Int?
        public let isLeftOut: Bool
    }

    public static let kind = Kind.proposal
    public static let rule = MergeRule.latest
    public static let columns: [Column] = [
        .text("proposal_id"), .text("made_at"), .text("made_on"), .text("from"), .text("says"),
        .json("made_from"), .json("weeks"),
    ]
    public var fixedID: RecordID? { Self.id }

    static let tables = """
        CREATE TABLE proposal (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            proposal_id TEXT NOT NULL, made_at TEXT NOT NULL, made_on TEXT NOT NULL, "from" TEXT NOT NULL,
            says TEXT, made_from_json TEXT NOT NULL, weeks_json TEXT NOT NULL
        ) STRICT;
        CREATE TABLE proposal_answer (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            answered_on TEXT NOT NULL, answer TEXT NOT NULL, days_json TEXT
        ) STRICT;
        """
}

extension Proposal {
    public init(_ fields: Fields) throws {
        proposalID = try fields.need("proposal_id")
        madeAt = try fields.need("made_at")
        madeOn = try fields.need("made_on")
        try require(try fields.need("from") == "claude", "from")
        says = try fields.maybe("says")
        madeFrom = try fields.need("made_from")
        weeks = try fields.need("weeks")
        try require(!weeks.isEmpty, "weeks")
        // The server allows no more either, and the app looks at every day up to the last one.
        let last = weeks.flatMap { [$0.start] + $0.days.map(\.day) }.max() ?? madeOn
        try require(last.date.days(since: madeOn.date) < Self.mostWeeks * 7, "weeks")
    }
    public var json: JSON {
        .fields([
            "proposal_id": proposalID.json, "made_at": madeAt.json, "made_on": madeOn.json,
            "from": .string("claude"), "says": says?.json, "made_from": madeFrom.json, "weeks": weeks.json,
        ])
    }

    /// What Claude says to it, as plain text in one line of at most 200 characters. Show it only under "Claude says",
    /// apart from the app's own words, and never as Markdown or with a link that opens: it can be written to sound like
    /// the app. Nowhere else, so not in a notification, a log, a reason or a question to Claude.
    ///
    /// The server has cut it already. This doesn't rely on that.
    public var claudeSays: String? {
        guard let says else { return nil }
        let seen = says.unicodeScalars.filter { one in
            one.properties.isWhitespace || !(one.properties.generalCategory == .control || one.isHidden)
        }
        let words = seen.split(whereSeparator: \.properties.isWhitespace).map {
            String(String.UnicodeScalarView($0))
        }
        let line = words.joined(separator: " ").unicodeScalars.prefix(Self.mostSaid)
        let text = String(String.UnicodeScalarView(line)).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
    private static let mostSaid = 200

    /// Whether it still waits on `today`. One from a day to come was made where it is later, or with a wrong clock.
    public func waits(on today: Day) -> Bool {
        (-1..<Self.waitsDays).contains(today.date.days(since: madeOn.date))
    }
}

extension Unicode.Scalar {
    /// It can't be seen, or it turns the text around it.
    fileprivate var isHidden: Bool {
        switch value {
        case 0xAD, 0x61C, 0x180E, 0x200B...0x200F, 0x2028...0x202E, 0x2060...0x206F, 0xFEFF, 0xFFF9...0xFFFB,
            0xE0000...0xE0FFF:
            true
        default: false
        }
    }
}

extension Fields {
    /// A field that is there only if it is so.
    fileprivate func mark(_ key: String) throws -> Bool {
        let value: Bool? = try maybe(key)
        try require(value != false, key)
        return value == true
    }
    fileprivate func number(_ key: String, _ range: ClosedRange<Int>) throws -> Int? {
        let value: Int? = try maybe(key)
        try require(value.map(range.contains) ?? true, key)
        return value
    }
    fileprivate func length() throws -> Proposal.Length {
        Proposal.Length(
            seconds: try number("seconds", 1...86_400), meters: try number("meters", 1...300_000),
            milesInThousandths: try number("thousandths_of_a_mile", 1...186_000))
    }
    fileprivate func some<Value: FieldValue>(_ key: String) throws -> [Value]? {
        let values: [Value]? = try maybe(key)
        try require(values?.isEmpty != true, key)
        return values
    }
}

extension Proposal.Length {
    fileprivate static let keys: Set = ["seconds", "meters", "thousandths_of_a_mile"]
    fileprivate var fields: [String: JSON?] {
        [
            "seconds": seconds?.json, "meters": meters?.json,
            "thousandths_of_a_mile": milesInThousandths?.json,
        ]
    }
}

extension Bool {
    fileprivate var mark: JSON? { self ? .bool(true) : nil }
}

extension Proposal.Basis {
    public static let keys: Set = ["week_start", "version", "days"]
    public init(_ fields: Fields) throws {
        weekStart = try fields.need("week_start")
        version = try fields.need("version")
        days = try fields.need("days")
    }
    public var json: JSON {
        .object(["week_start": weekStart.json, "version": version.json, "days": days.json])
    }
}

extension Proposal.SeenDay {
    public static let keys: Set = ["day", "workouts"]
    public init(_ fields: Fields) throws {
        day = try fields.need("day")
        workouts = try fields.need("workouts")
    }
    public var json: JSON { .object(["day": day.json, "workouts": workouts.json]) }
}

extension Proposal.SeenWorkout {
    public static let keys: Set = ["kind", "session", "seconds", "meters", "is_light", "is_done"]
    public init(_ fields: Fields) throws {
        kind = try fields.need("kind")
        session = try fields.maybe("session")
        seconds = try fields.number("seconds", 0...Int.max)
        meters = try fields.number("meters", 0...Int.max)
        isLight = try fields.mark("is_light")
        isDone = try fields.mark("is_done")
    }
    public var json: JSON {
        .fields([
            "kind": kind.json, "session": session?.json, "seconds": seconds?.json, "meters": meters?.json,
            "is_light": isLight.mark, "is_done": isDone.mark,
        ])
    }
}

extension Proposal.Week {
    public static let keys: Set = ["start", "days"]
    public init(_ fields: Fields) throws {
        start = try fields.need("start")
        days = try fields.need("days")
        try require(!days.isEmpty, "days")
    }
    public var json: JSON { .object(["start": start.json, "days": days.json]) }
}

extension Proposal.PlannedDay {
    public static let keys: Set = ["day", "workouts"]
    public init(_ fields: Fields) throws {
        day = try fields.need("day")
        workouts = try fields.need("workouts")
        try require(!workouts.isEmpty, "workouts")
    }
    public var json: JSON { .object(["day": day.json, "workouts": workouts.json]) }
}

extension Proposal.Workout {
    public static let keys: Set = Proposal.Length.keys.union([
        "kind", "session", "steps", "workout_id", "is_light", "is_short", "exercises", "from_day",
    ])
    public init(_ fields: Fields) throws {
        kind = try fields.need("kind")
        session = try fields.maybe("session")
        length = try fields.length()
        steps = try fields.some("steps")
        workoutID = try fields.maybe("workout_id")
        isLight = try fields.mark("is_light")
        isShort = try fields.mark("is_short")
        exercises = try fields.some("exercises")
        fromDay = try fields.maybe("from_day")
    }
    public var json: JSON {
        .fields(
            length.fields.merging([
                "kind": kind.json, "session": session?.json, "steps": steps?.json,
                "workout_id": workoutID?.json, "is_light": isLight.mark, "is_short": isShort.mark,
                "exercises": exercises?.json, "from_day": fromDay?.json,
            ]) { $1 })
    }
}

extension Proposal.Block {
    public static let keys: Set = ["repeats", "steps"]
    public init(_ fields: Fields) throws {
        guard let count = try fields.number("repeats", 1...99) else { throw StoreError.damaged("repeats") }
        repeats = count
        steps = try fields.need("steps")
        try require(!steps.isEmpty, "steps")
    }
    public var json: JSON { .object(["repeats": repeats.json, "steps": steps.json]) }
}

extension Proposal.Step {
    public static let keys: Set = Proposal.Length.keys.union(["effort"])
    public init(_ fields: Fields) throws {
        effort = try fields.need("effort")
        length = try fields.length()
    }
    public var json: JSON { .fields(length.fields.merging(["effort": effort.json]) { $1 }) }
}

extension Proposal.ExerciseChange {
    public static let keys: Set = ["exercise_id", "new_exercise_id", "sets", "is_left_out"]
    public init(_ fields: Fields) throws {
        exerciseID = try fields.need("exercise_id")
        newExerciseID = try fields.maybe("new_exercise_id")
        sets = try fields.number("sets", 1...10)
        isLeftOut = try fields.mark("is_left_out")
    }
    public var json: JSON {
        .fields([
            "exercise_id": exerciseID.json, "new_exercise_id": newExerciseID?.json, "sets": sets?.json,
            "is_left_out": isLeftOut.mark,
        ])
    }
}

/// What the user decided about a proposal. Its ID is the proposal's. If two phones answered it, the one that used it
/// counts, because its days are in the plan, and otherwise the first answer.
public struct ProposalAnswer: RecordBody {
    public enum Answer: String, FieldValue, CaseIterable {
        case used
        case notNow = "not_now"
    }

    /// What became of a day. Claude is told.
    public struct DayResult: FieldGroup, Hashable {
        public enum Result: String, FieldValue, CaseIterable {
            case fits
            case fitsBut = "fits_but"
            case madeSmaller = "made_smaller"
            case notPossible = "not_possible"
            /// The user left it out.
            case changedByHand = "changed_by_hand"
        }
        /// What the reason has to do with. Claude hears it only if the user shares that.
        public enum Group: String, FieldValue, CaseIterable {
            case sleepAndHeart = "sleep_and_heart"
            case painAndIllness = "pain_and_illness"
            case weightAndFood = "weight_and_food"
        }

        public let day: Day
        public let result: Result
        public let group: Group?

        public init(day: Day, result: Result, group: Group? = nil) {
            (self.day, self.result, self.group) = (day, result, group)
        }

        public static let keys: Set = ["day", "result", "group"]
        public init(_ fields: Fields) throws {
            day = try fields.need("day")
            result = try fields.need("result")
            group = try fields.maybe("group")
        }
        public var json: JSON {
            .fields(["day": day.json, "result": result.json, "group": group?.json])
        }
    }

    public let answeredOn: Day
    public let answer: Answer
    public let days: [DayResult]?

    public init(answeredOn: Day, answer: Answer, days: [DayResult]? = nil) {
        (self.answeredOn, self.answer, self.days) = (answeredOn, answer, days)
    }

    public static let kind = Kind.proposalAnswer
    public static let rule = MergeRule.addOnly
    public static let columns: [Column] = [.text("answered_on"), .text("answer"), .json("days")]
    public init(_ fields: Fields) throws {
        answeredOn = try fields.need("answered_on")
        answer = try fields.need("answer")
        days = try fields.maybe("days")
    }
    public var json: JSON {
        .fields(["answered_on": answeredOn.json, "answer": answer.json, "days": days?.json])
    }
}

extension Reader {
    /// What Claude suggests, if it still waits for an answer on `today`. Nothing older gets out of here, whatever an old
    /// copy or a server that was away brought back.
    public func proposal(on today: Day) throws -> Saved<Proposal>? {
        guard let proposal = try saved(Proposal.self, Proposal.id), proposal.body.waits(on: today),
            try answer(to: proposal.body.proposalID) == nil
        else { return nil }
        return proposal
    }

    func answer(to proposalID: RecordID) throws -> ProposalAnswer? {
        try saved(ProposalAnswer.self, proposalID)?.body
    }

    /// When a record of these kinds was last written or deleted, on any device.
    public func lastChange(of kinds: [Kind]) throws -> Moment? {
        try records(of: kinds).map(\.editedAt).max()
    }
}

extension Writer {
    /// The user's answer. Throws if another proposal waits by now, or this one has an answer: then nothing that hangs
    /// on it may be saved either.
    public func answer(_ proposalID: RecordID, _ answer: ProposalAnswer) throws {
        guard role == .phone else { throw StoreError.refused("only the phone answers a proposal") }
        guard try reader.proposal(on: answer.answeredOn)?.body.proposalID == proposalID else {
            throw StoreError.refused("no such proposal")
        }
        try put(answer, id: proposalID)
    }

    /// Saves what the user decided for several days, all at one moment, which is later than any choice before it and than
    /// today's picks. So the newest is never only a part of it.
    public func choose(_ days: [UserOverride], on today: Day) throws {
        let earlier =
            try reader.all(UserOverride.self).map(\.editedAt)
            + reader.all(Pick.self, days: today...today).map(\.editedAt)
        for day in days { try put(day, id: .new(), laterThan: earlier) }
    }

    /// Deletes one that had no answer for `Proposal.waitsDays`, or whose answer Claude has had time to hear of. The
    /// server does the same, when Claude asks something.
    public func forgetOldProposal(today: Day) throws {
        guard role == .phone, let old = try reader.saved(Proposal.self, Proposal.id)?.body,
            today.date.days(since: old.madeOn.date) >= Proposal.waitsDays
        else { return }
        try remove(.proposal, Proposal.id)
    }
}
