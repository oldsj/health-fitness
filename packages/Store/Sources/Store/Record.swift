import CryptoKit
import Foundation

/// Every kind of record in the database, the export file and the sync messages. Each has its own
/// table of the same name, a `RecordBody` type, and a JSON Schema in `schemas/kinds/`.
public enum Kind: String, CaseIterable, Sendable {
    // Settings and plan
    case profile, config, availability, goal
    case planWeek = "plan_week"
    case plannedSession = "planned_session"
    case firstPlan = "first_plan"
    case handMove = "hand_move"
    case issuedPlan = "issued_plan"
    case notice
    // Worked out from Health
    case dailyMetric = "daily_metric"
    case workout
    case runEffort = "run_effort"
    // Read from Health
    case healthDay = "health_day"
    // Recorded by our app
    case runSession = "run_session"
    // Only the user knows
    case dayFeel = "day_feel"
    case painIssue = "pain_issue"
    case painCheck = "pain_check"
    case visit, answer
    case userOverride = "user_override"
    case result
    // Lifting
    case gym, exercise
    case routineVersion = "routine_version"
    case trackEvent = "track_event"
    case liftEvent = "lift_event"
    // What Claude suggests, and what the user said to it
    case proposal
    case proposalAnswer = "proposal_answer"
    // What the app said
    case pick
    case pickStart = "pick_start"

    var body: any RecordBody.Type {
        switch self {
        case .profile: Profile.self
        case .config: Config.self
        case .availability: Availability.self
        case .goal: Goal.self
        case .planWeek: PlanWeek.self
        case .plannedSession: PlannedSession.self
        case .firstPlan: FirstPlan.self
        case .handMove: HandMove.self
        case .issuedPlan: IssuedPlan.self
        case .notice: Notice.self
        case .dailyMetric: DailyMetric.self
        case .workout: Workout.self
        case .runEffort: SavedRunEffort.self
        case .healthDay: HealthDay.self
        case .runSession: RunSession.self
        case .dayFeel: DayFeel.self
        case .painIssue: PainIssue.self
        case .painCheck: PainCheck.self
        case .visit: Visit.self
        case .answer: Answer.self
        case .userOverride: UserOverride.self
        case .result: SavedResult.self
        case .gym: SavedGym.self
        case .exercise: SavedExercise.self
        case .routineVersion: RoutineVersion.self
        case .trackEvent: TrackEvent.self
        case .liftEvent: LiftEvent.self
        case .proposal: Proposal.self
        case .proposalAnswer: ProposalAnswer.self
        case .pick: Pick.self
        case .pickStart: PickStart.self
        }
    }

    /// Something only the user can say, and that a pick depends on. Not a `result`: no pick looks at one.
    fileprivate var isUserInput: Bool {
        switch self {
        case .dayFeel, .painIssue, .painCheck, .visit, .answer, .userOverride, .goal, .handMove: true
        default: false
        }
    }

    /// The page that turns the server on names all that goes there, and the user says yes to that list. This is the
    /// first list with the kind on it. `nil` for one that never goes: weight goals, food answers and the daily log
    /// won't. There is no `default`, so that every new kind has to say it.
    public var serverList: Int? {
        switch self {
        case .profile, .config, .availability, .goal, .planWeek, .plannedSession, .firstPlan, .handMove,
            .issuedPlan, .notice, .dailyMetric, .workout, .runEffort, .runSession, .dayFeel, .painIssue,
            .painCheck, .visit, .answer, .userOverride, .result, .gym, .exercise, .routineVersion,
            .trackEvent, .liftEvent, .pick, .pickStart:
            1
        case .healthDay: 2
        case .proposal, .proposalAnswer: 3
        }
    }
    /// The list on the page now. A kind that is new there, or more in a kind that is on it, needs the next number, so
    /// that everyone is asked again.
    public static let newestServerList = 3

    /// Whether the watch never gets it, whoever sends it: it has no use for the readings, and nothing that Claude wrote
    /// goes there. What the user took from a suggestion is there as any plan is.
    var isOnlyForPhone: Bool { [.healthDay, .proposal, .proposalAnswer].contains(self) }

    /// Whether it goes to the user's own server, and is taken from there.
    public var goesToServer: Bool { serverList != nil }

    /// The version of the body's format that this app writes. Raise it with a new schema file, and
    /// teach `upToDate` about the older one.
    public var schema: Int { self == .dailyMetric ? 2 : 1 }

    /// A body from an older format, as this app writes it.
    fileprivate func upToDate(_ body: JSON, from schema: Int) throws -> JSON {
        // Format 2 added the naps. A body without them is the same in both.
        if self == .dailyMetric, schema == 1, case .object(let fields) = body, fields["nap_min"] != nil {
            throw StoreError.damaged("unknown field")
        }
        return body
    }
}

/// What happens when two versions of one record meet. Every rule gives the same result in any
/// order, and any number of times.
public enum MergeRule: Sendable {
    /// The later edit replaces the earlier. The only rule that allows deleting.
    case latest
    /// Never changed. If two devices made it, the first one stays, or for a `ProposalAnswer` the one that used it. If
    /// only one can have, the one that is saved stays, see `Record.isFixed`.
    case addOnly
    /// The body has its own rule, in `merged`.
    case byField
}

/// A column of a kind's table. A JSON column's name ends in `_json`, and its field's name doesn't.
public struct Column: Sendable {
    enum Storage { case text, integer, real, bool, json }
    let field: String
    let storage: Storage

    var name: String { storage == .json ? field + "_json" : field }

    static func text(_ field: String) -> Column { Column(field: field, storage: .text) }
    static func integer(_ field: String) -> Column { Column(field: field, storage: .integer) }
    static func real(_ field: String) -> Column { Column(field: field, storage: .real) }
    static func bool(_ field: String) -> Column { Column(field: field, storage: .bool) }
    static func json(_ field: String) -> Column { Column(field: field, storage: .json) }
}

/// The content of a record.
public protocol RecordBody: Hashable, Sendable {
    static var kind: Kind { get }
    static var rule: MergeRule { get }
    static var columns: [Column] { get }
    /// The field with the user's local day, for reading a range of days.
    static var dayField: String? { get }

    init(_ fields: Fields) throws
    var json: JSON { get }

    /// The ID it must have, for a kind with one record per day, week, issue or the like.
    var fixedID: RecordID? { get }
    /// The latest edit inside the body. The record can't be older than this.
    var lastEdit: Moment? { get }
    /// Throws if a value is out of range.
    func check() throws
    /// For `byField`. `self` is the version with the later edit.
    func merged(withEarlier other: Self) -> Self
}

extension RecordBody {
    public static var dayField: String? { nil }
    public var fixedID: RecordID? { nil }
    public var lastEdit: Moment? { nil }
    public func check() throws {}
    public func merged(withEarlier other: Self) -> Self { self }

    static func read(_ json: JSON) throws -> Self {
        guard json.isPortable else { throw StoreError.damaged("unusual value") }
        guard let fields = Fields(json, keys: Set(columns.map(\.field))) else {
            throw StoreError.damaged("unknown field")
        }
        let body = try Self(fields)
        try body.check()
        return body
    }

    static func merge(_ later: JSON, _ earlier: JSON) throws -> JSON {
        try read(later).merged(withEarlier: read(earlier)).json
    }
}

/// One record as it is kept, exported and synced. The format is in `schemas/record.json`.
public struct Record: Hashable, Sendable {
    public let kind: Kind
    public let id: RecordID
    public let editedAt: Moment
    /// The device it was last edited on.
    public let deviceID: RecordID
    /// `nil` if it was deleted. What's left keeps an older copy from bringing it back.
    public let body: JSON?

    static let keys: Set = ["kind", "id", "schema", "edited_at", "device_id", "deleted", "body"]

    /// Something only the user can say, and that a pick depends on.
    var isUserInput: Bool {
        if kind == .answer, case .object(let fields) = body, case .string(let question)? = fields["question"],
            [
                Answer.notARecord, Answer.runPlace, Answer.restReminder, Answer.restSeconds,
                Answer.plateLooks, Answer.sameLift, Answer.sameSet, Answer.progressCards,
            ].contains(question)
        {
            return false
        }
        return kind.isUserInput
    }

    init(kind: Kind, id: RecordID, editedAt: Moment, deviceID: RecordID, body: JSON?) {
        self.kind = kind
        self.id = id
        self.editedAt = editedAt
        self.deviceID = deviceID
        self.body = body
    }

    /// Reads a record from a file or another device, and refuses anything this app would not have
    /// written itself, so nothing is dropped or changed without a word.
    public init(json: JSON) throws {
        guard case .object(let values) = json else { throw StoreError.damaged("not a record") }
        guard let name = values["kind"].flatMap(String.init(json:)),
            let schema = values["schema"].flatMap(Int.init(json:))
        else { throw StoreError.damaged("kind or schema") }
        guard let kind = Kind(rawValue: name), schema <= kind.schema else { throw StoreError.fromNewerApp }
        guard schema >= 1, let fields = Fields(json, keys: Self.keys) else {
            throw StoreError.damaged("\(name): unknown field or schema")
        }
        do {
            self.init(
                kind: kind, id: try fields.need("id"), editedAt: try fields.need("edited_at"),
                deviceID: try fields.need("device_id"),
                body: try values["body"].map { try kind.upToDate($0, from: schema) })
            let deleted: Bool? = try fields.maybe("deleted")
            guard deleted == (body == nil ? true : nil) else { throw StoreError.damaged("deleted") }
            if let body {
                let read = try kind.body.read(body)
                guard read.json.isIdentical(to: body) else { throw StoreError.damaged("unusual value") }
                guard read.fixedID ?? id == id else { throw StoreError.damaged("id") }
                guard read.lastEdit ?? editedAt <= editedAt else { throw StoreError.damaged("edited_at") }
            } else if kind.body.rule != .latest {
                throw StoreError.damaged("deleted")
            }
        } catch StoreError.damaged(let place) {
            throw StoreError.damaged("\(name): \(place)")
        }
    }

    public var json: JSON {
        .fields([
            "kind": .string(kind.rawValue), "id": id.json, "schema": kind.schema.json,
            "edited_at": editedAt.json, "device_id": deviceID.json,
            "deleted": body == nil ? .bool(true) : nil, "body": body,
        ])
    }

    func isIdentical(to other: Record) -> Bool { json.isIdentical(to: other.json) }

    /// Names this exact version, for `Receipt`.
    var version: String {
        SHA256.hash(data: Data(json.text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Nothing replaces it, whatever the time on the other version: a visit, a set or an answer has an ID
    /// that was drawn at random, once, on one device. Two devices can each make a first plan, a notice, a
    /// started pick, the events of an imported lift or an answer to a proposal, because those IDs are worked out from
    /// what they are about.
    /// The server has the same rule: `can_be_made_twice` in `server/crates/records/src/merge.rs`.
    var isFixed: Bool {
        guard kind.body.rule == .addOnly else { return false }
        switch kind {
        case .firstPlan, .notice, .pickStart, .proposalAnswer: return false
        case .liftEvent: return !id.isMade
        default: return true
        }
    }

    /// Both versions as one, by the kind's rule. `self` is the one that is saved here.
    func merged(with other: Record) throws -> Record {
        let (earlier, later) = isEarlier(than: other) ? (self, other) : (other, self)
        switch kind.body.rule {
        case .latest: return later
        case .addOnly:
            if isFixed { return self }
            // Put away on one phone and used on another: the days are in the plan, and the answer says so.
            return later.isUse && !earlier.isUse ? later : earlier
        case .byField:
            guard let new = later.body, let old = earlier.body else { return later }
            return Record(
                kind: kind, id: id, editedAt: later.editedAt, deviceID: later.deviceID,
                body: try kind.body.merge(new, old))
        }
    }

    /// The user used a proposal.
    private var isUse: Bool {
        guard kind == .proposalAnswer, case .object(let fields)? = body else { return false }
        return fields["answer"] == ProposalAnswer.Answer.used.json
    }

    /// By time, then device, then content, so that two devices never disagree on the order.
    private func isEarlier(than other: Record) -> Bool {
        if editedAt != other.editedAt { return editedAt < other.editedAt }
        if deviceID != other.deviceID { return deviceID < other.deviceID }
        return (body?.text ?? "").utf8.lexicographicallyPrecedes((other.body?.text ?? "").utf8)
    }
}

/// Says that a device or the server now holds this version of a record.
public struct Receipt: Hashable, FieldGroup {
    let kind: String
    let id: RecordID
    let version: String

    public init(for record: Record) {
        kind = record.kind.rawValue
        id = record.id
        version = record.version
    }

    public static let keys: Set = ["kind", "id", "version"]
    public init(_ fields: Fields) throws {
        kind = try fields.need("kind")
        id = try fields.need("id")
        version = try fields.need("version")
    }
    public var json: JSON { .object(["kind": kind.json, "id": id.json, "version": version.json]) }
}

/// A record with its content read.
public struct Saved<Body: RecordBody>: Hashable, Sendable {
    public let id: RecordID
    public let editedAt: Moment
    public let deviceID: RecordID
    public let body: Body

    init?(_ record: Record) throws {
        guard let json = record.body else { return nil }
        id = record.id
        editedAt = record.editedAt
        deviceID = record.deviceID
        body = try Body.read(json)
    }

    /// The same record with other content.
    func with(_ body: Body) -> Self {
        Self(id: id, editedAt: editedAt, deviceID: deviceID, body: body)
    }

    private init(id: RecordID, editedAt: Moment, deviceID: RecordID, body: Body) {
        self.id = id
        self.editedAt = editedAt
        self.deviceID = deviceID
        self.body = body
    }

    /// Whether this is the later of two records of the same kind.
    static func isLater(_ a: Self, _ b: Self) -> Bool {
        (a.editedAt, a.deviceID, a.id) > (b.editedAt, b.deviceID, b.id)
    }
}

public enum StoreError: Error, Equatable {
    /// The file isn't one of the app's exports.
    case notAnExport
    /// The file or database was made by a newer version of the app. Nothing was changed.
    case fromNewerApp
    /// Something in it can't be right. Holds the place, never the value.
    case damaged(String)
    /// Only the app creates or upgrades the database. Open the app first.
    case needsApp
    /// The copy made before an upgrade doesn't match the database, so the upgrade didn't start.
    case copyFailed
    /// There is too little room for the copy and the upgrade. Nothing was changed.
    case noSpace
    /// The change isn't allowed, such as replanning a run that was already done.
    case refused(String)
}
