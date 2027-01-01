// The content of each kind of record. The tables are described in docs/architecture.md.

import Core

func require(_ condition: Bool, _ field: String) throws {
    guard condition else { throw StoreError.damaged(field) }
}

private func requirePain(_ value: Int?, _ field: String) throws {
    try require((0...10).contains(value ?? 0), field)
}

private func requirePositive(_ value: Double?, _ field: String) throws {
    try require(value ?? 0 >= 0, field)
}

private func requirePositive(_ value: Int?, _ field: String) throws {
    try require(value ?? 0 >= 0, field)
}

public enum SessionKind: String, FieldValue, CaseIterable {
    case runEasy = "run_easy"
    case runQuality = "run_quality"
    case runLong = "run_long"
    case race, ride, lift, walk, rest
}

public enum Tissue: String, FieldValue, CaseIterable {
    case tendon, joint, muscle
    case boneEdge = "bone_edge"
    case boneStress = "bone_stress"
}

public enum Device: String, FieldValue, CaseIterable { case phone, watch }

// MARK: Settings and plan

/// What the user set up. One record.
public struct Profile: RecordBody {
    public enum DistanceUnit: String, FieldValue, CaseIterable { case km, mi }
    public enum WeightUnit: String, FieldValue, CaseIterable { case kg, lb }

    /// A weekday the user can train. A day that isn't listed isn't free.
    public struct FreeDay: Hashable, FieldGroup {
        /// 1 is Monday, 7 is Sunday.
        public var weekday: Int
        public var minutes: Int
        public var twoSessionsOK: Bool

        public init(weekday: Int, minutes: Int, twoSessionsOK: Bool) {
            self.weekday = weekday
            self.minutes = minutes
            self.twoSessionsOK = twoSessionsOK
        }

        public static let keys: Set = ["weekday", "minutes", "two_sessions_ok"]
        public init(_ fields: Fields) throws {
            weekday = try fields.need("weekday")
            minutes = try fields.need("minutes")
            twoSessionsOK = try fields.need("two_sessions_ok")
            try require((1...7).contains(weekday), "weekday")
            try requirePositive(minutes, "minutes")
        }
        public var json: JSON {
            .object([
                "weekday": weekday.json, "minutes": minutes.json, "two_sessions_ok": twoSessionsOK.json,
            ])
        }
    }

    public var distanceUnit: DistanceUnit
    public var weightUnit: WeightUnit
    public var hrCeiling: Int?
    /// `nil` until the user has said. Then lift days are asked about one by one.
    public var liftsTrainLegs: Bool?
    public var weekPattern: [FreeDay]

    public init(
        distanceUnit: DistanceUnit, weightUnit: WeightUnit, hrCeiling: Int? = nil,
        liftsTrainLegs: Bool? = nil, weekPattern: [FreeDay]
    ) {
        self.distanceUnit = distanceUnit
        self.weightUnit = weightUnit
        self.hrCeiling = hrCeiling
        self.liftsTrainLegs = liftsTrainLegs
        self.weekPattern = weekPattern
    }

    public static let kind = Kind.profile
    public static let rule = MergeRule.latest
    public static let columns: [Column] = [
        .text("distance_unit"), .text("weight_unit"), .integer("hr_ceiling"), .bool("lifts_train_legs"),
        .json("week_pattern"),
    ]
    public init(_ fields: Fields) throws {
        distanceUnit = try fields.need("distance_unit")
        weightUnit = try fields.need("weight_unit")
        hrCeiling = try fields.maybe("hr_ceiling")
        liftsTrainLegs = try fields.maybe("lifts_train_legs")
        weekPattern = try fields.need("week_pattern")
    }
    public var json: JSON {
        .fields([
            "distance_unit": distanceUnit.json, "weight_unit": weightUnit.json,
            "hr_ceiling": hrCeiling?.json, "lifts_train_legs": liftsTrainLegs?.json,
            "week_pattern": weekPattern.json,
        ])
    }
    public var fixedID: RecordID? { .made(from: "profile") }
    public func check() throws { try requirePositive(hrCeiling, "hr_ceiling") }
}

/// The engine's settings. A new record for each change. The latest edit is the current one.
/// `version` counts up on one phone, so an old backup can hold a higher one.
public struct Config: RecordBody {
    public let version: Int
    public let values: [String: JSON]

    public static let kind = Kind.config
    public static let rule = MergeRule.addOnly
    public static let columns: [Column] = [.integer("version"), .json("values")]

    init(version: Int, values: [String: JSON]) {
        self.version = version
        self.values = values
    }
    public init(_ fields: Fields) throws {
        version = try fields.need("version")
        values = try fields.need("values")
    }
    public var json: JSON { .object(["version": version.json, "values": values.json]) }
    public func check() throws { try require(version >= 1, "version") }
}

/// The time the user has on one date, when it differs from the week pattern. 0 minutes: none.
public struct Availability: RecordBody {
    public var date: Day
    public var minutes: Int
    public var twoSessionsOK: Bool

    public init(date: Day, minutes: Int, twoSessionsOK: Bool) {
        self.date = date
        self.minutes = minutes
        self.twoSessionsOK = twoSessionsOK
    }

    public static let kind = Kind.availability
    public static let rule = MergeRule.latest
    public static let dayField: String? = "date"
    public static let columns: [Column] = [.text("date"), .integer("minutes"), .bool("two_sessions_ok")]
    public init(_ fields: Fields) throws {
        date = try fields.need("date")
        minutes = try fields.need("minutes")
        twoSessionsOK = try fields.need("two_sessions_ok")
    }
    public var json: JSON {
        .object(["date": date.json, "minutes": minutes.json, "two_sessions_ok": twoSessionsOK.json])
    }
    public var fixedID: RecordID? { .made(from: "availability", date.text) }
    public func check() throws { try requirePositive(minutes, "minutes") }
}

/// A week's plan as it is now: its targets and which sessions are in it. One per week, which starts
/// on Monday. If two phones planned the same week, the later plan counts and the sessions of the
/// other are no longer in it.
public struct PlanWeek: RecordBody {
    public enum Phase: String, FieldValue, CaseIterable {
        case steady, build, cutback, taper, race, recover
    }

    public var goalID: RecordID?
    public var weekStart: Day
    /// Goes up by one each time the week is laid out again.
    public var revision: Int
    public var phase: Phase
    public var targetKm: Double?
    public var longKm: Double?
    public var qualityCount: Int?
    public var liftMin: Int?
    /// Filled in by `Writer.savePlan`. Sorted, each once.
    public internal(set) var sessionIDs: [RecordID] = []

    public init(
        goalID: RecordID? = nil, weekStart: Day, revision: Int, phase: Phase, targetKm: Double? = nil,
        longKm: Double? = nil, qualityCount: Int? = nil, liftMin: Int? = nil
    ) {
        self.goalID = goalID
        self.weekStart = weekStart
        self.revision = revision
        self.phase = phase
        self.targetKm = targetKm
        self.longKm = longKm
        self.qualityCount = qualityCount
        self.liftMin = liftMin
    }

    public static let kind = Kind.planWeek
    public static let rule = MergeRule.latest
    public static let dayField: String? = "week_start"
    public static let columns: [Column] = [
        .text("goal_id"), .text("week_start"), .integer("revision"), .text("phase"), .real("target_km"),
        .real("long_km"), .integer("quality_count"), .integer("lift_min"), .json("session_ids"),
    ]
    public init(_ fields: Fields) throws {
        goalID = try fields.maybe("goal_id")
        weekStart = try fields.need("week_start")
        revision = try fields.need("revision")
        phase = try fields.need("phase")
        targetKm = try fields.maybe("target_km")
        longKm = try fields.maybe("long_km")
        qualityCount = try fields.maybe("quality_count")
        liftMin = try fields.maybe("lift_min")
        sessionIDs = try fields.need("session_ids")
    }
    public var json: JSON {
        .fields([
            "goal_id": goalID?.json, "week_start": weekStart.json, "revision": revision.json,
            "phase": phase.json, "target_km": targetKm?.json, "long_km": longKm?.json,
            "quality_count": qualityCount?.json, "lift_min": liftMin?.json,
            "session_ids": sessionIDs.json,
        ])
    }
    public var fixedID: RecordID? { Self.id(weekStart: weekStart) }
    public static func id(weekStart: Day) -> RecordID { .made(from: "plan_week", weekStart.text) }
    public func check() throws {
        try requirePositive(revision, "revision")
        try requirePositive(targetKm, "target_km")
        try requirePositive(longKm, "long_km")
        try requirePositive(qualityCount, "quality_count")
        try requirePositive(liftMin, "lift_min")
        try require(zip(sessionIDs, sessionIDs.dropFirst()).allSatisfy { $0 < $1 }, "session_ids")
    }
}

/// One planned workout, walk or rest day as it is now. It keeps its ID when it moves.
public struct PlannedSession: RecordBody {
    public enum State: String, FieldValue, CaseIterable {
        case planned, issued, started, done, dropped, missed
        /// A new layout may still change it.
        public var isOpen: Bool { self == .planned || self == .issued }
    }

    /// The Monday of the week it belongs to, even if it moved past that week's end.
    public var weekStart: Day
    public var date: Day
    /// Order within the day, from 0.
    public var dayOrder: Int
    public var kind: SessionKind
    public var light: Bool
    /// The app's estimate when it was planned. The wall draws it.
    public var minutes: Int?
    /// The steps of a run, or what a lift day asks for.
    public var spec: JSON?
    public var state: State
    public var reason: String?
    public var movedFrom: Day?
    public var revision: Int

    public init(
        weekStart: Day, date: Day, dayOrder: Int = 0, kind: SessionKind, light: Bool = false,
        minutes: Int? = nil, spec: JSON? = nil, state: State = .planned, reason: String? = nil,
        movedFrom: Day? = nil, revision: Int = 0
    ) {
        self.weekStart = weekStart
        self.date = date
        self.dayOrder = dayOrder
        self.kind = kind
        self.light = light
        self.minutes = minutes
        self.spec = spec
        self.state = state
        self.reason = reason
        self.movedFrom = movedFrom
        self.revision = revision
    }

    public static let kind = Kind.plannedSession
    public static let rule = MergeRule.latest
    public static let dayField: String? = "date"
    public static let columns: [Column] = [
        .text("week_start"), .text("date"), .integer("day_order"), .text("kind"), .bool("light"),
        .integer("minutes"), .json("spec"), .text("state"), .text("reason"), .text("moved_from"),
        .integer("revision"),
    ]
    public init(_ fields: Fields) throws {
        weekStart = try fields.need("week_start")
        date = try fields.need("date")
        dayOrder = try fields.need("day_order")
        kind = try fields.need("kind")
        light = try fields.need("light")
        minutes = try fields.maybe("minutes")
        spec = try fields.maybe("spec")
        state = try fields.need("state")
        reason = try fields.maybe("reason")
        movedFrom = try fields.maybe("moved_from")
        revision = try fields.need("revision")
    }
    public var json: JSON {
        .fields([
            "week_start": weekStart.json, "date": date.json, "day_order": dayOrder.json,
            "kind": kind.json, "light": light.json, "minutes": minutes?.json, "spec": spec,
            "state": state.json, "reason": reason?.json, "moved_from": movedFrom?.json,
            "revision": revision.json,
        ])
    }
    public func check() throws {
        try requirePositive(dayOrder, "day_order")
        try requirePositive(minutes, "minutes")
        try requirePositive(revision, "revision")
    }
}

/// A week's plan as it stood when the week began. Written once, by the store itself.
public struct FirstPlan: RecordBody {
    public struct Session: Hashable, FieldGroup {
        public let id: RecordID
        public let date: Day
        public let dayOrder: Int
        public let kind: SessionKind
        public let minutes: Int?

        init(id: RecordID, _ session: PlannedSession) {
            self.id = id
            date = session.date
            dayOrder = session.dayOrder
            kind = session.kind
            minutes = session.minutes
        }

        public static let keys: Set = ["id", "date", "day_order", "kind", "minutes"]
        public init(_ fields: Fields) throws {
            id = try fields.need("id")
            date = try fields.need("date")
            dayOrder = try fields.need("day_order")
            kind = try fields.need("kind")
            minutes = try fields.maybe("minutes")
            try requirePositive(dayOrder, "day_order")
            try requirePositive(minutes, "minutes")
        }
        public var json: JSON {
            .fields([
                "id": id.json, "date": date.json, "day_order": dayOrder.json, "kind": kind.json,
                "minutes": minutes?.json,
            ])
        }
    }

    public let weekStart: Day
    public let sessions: [Session]

    init(weekStart: Day, sessions: [RecordID: PlannedSession]) {
        self.weekStart = weekStart
        self.sessions = sessions.map { Session(id: $0, $1) }
            .sorted { ($0.date, $0.dayOrder, $0.id) < ($1.date, $1.dayOrder, $1.id) }
    }

    public static let kind = Kind.firstPlan
    public static let rule = MergeRule.addOnly
    public static let dayField: String? = "week_start"
    public static let columns: [Column] = [.text("week_start"), .json("sessions")]
    public init(_ fields: Fields) throws {
        weekStart = try fields.need("week_start")
        sessions = try fields.need("sessions")
    }
    public var json: JSON { .object(["week_start": weekStart.json, "sessions": sessions.json]) }
    public var fixedID: RecordID? { Self.id(weekStart: weekStart) }
    static func id(weekStart: Day) -> RecordID { .made(from: "first_plan", weekStart.text) }
}

/// A workout the user put on another day by hand. A new layout keeps it there if the rules allow.
/// Deleted when the user puts it back.
public struct HandMove: RecordBody {
    public let plannedSessionID: RecordID
    public let weekStart: Day
    /// Kept here because a new layout can replace the session and its ID.
    public let kind: SessionKind
    /// Where the plan had it before the first move by hand.
    public let fromDate: Day
    public let toDate: Day

    init(plannedSessionID: RecordID, weekStart: Day, kind: SessionKind, fromDate: Day, toDate: Day) {
        self.plannedSessionID = plannedSessionID
        self.weekStart = weekStart
        self.kind = kind
        self.fromDate = fromDate
        self.toDate = toDate
    }

    public static let kind = Kind.handMove
    public static let rule = MergeRule.latest
    public static let dayField: String? = "week_start"
    public static let columns: [Column] = [
        .text("planned_session_id"), .text("week_start"), .text("kind"), .text("from_date"),
        .text("to_date"),
    ]
    public init(_ fields: Fields) throws {
        plannedSessionID = try fields.need("planned_session_id")
        weekStart = try fields.need("week_start")
        kind = try fields.need("kind")
        fromDate = try fields.need("from_date")
        toDate = try fields.need("to_date")
    }
    public var json: JSON {
        .object([
            "planned_session_id": plannedSessionID.json, "week_start": weekStart.json, "kind": kind.json,
            "from_date": fromDate.json, "to_date": toDate.json,
        ])
    }
    public var fixedID: RecordID? { Self.id(session: plannedSessionID) }
    static func id(session: RecordID) -> RecordID { .made(from: "hand_move", session.text) }
}

/// A run handed to the Workout app. The record's ID is the workout plan's UUID.
public struct IssuedPlan: RecordBody {
    public enum State: String, FieldValue, CaseIterable { case issued, removed, done }

    public var plannedSessionID: RecordID
    public var specHash: String
    public var scheduledFor: Day?
    public var state: State

    public init(plannedSessionID: RecordID, specHash: String, scheduledFor: Day? = nil, state: State) {
        self.plannedSessionID = plannedSessionID
        self.specHash = specHash
        self.scheduledFor = scheduledFor
        self.state = state
    }

    public static let kind = Kind.issuedPlan
    public static let rule = MergeRule.latest
    public static let columns: [Column] = [
        .text("planned_session_id"), .text("spec_hash"), .text("scheduled_for"), .text("state"),
    ]
    public init(_ fields: Fields) throws {
        plannedSessionID = try fields.need("planned_session_id")
        specHash = try fields.need("spec_hash")
        scheduledFor = try fields.maybe("scheduled_for")
        state = try fields.need("state")
    }
    public var json: JSON {
        .fields([
            "planned_session_id": plannedSessionID.json, "spec_hash": specHash.json,
            "scheduled_for": scheduledFor?.json, "state": state.json,
        ])
    }
}

/// Something the app says only once. One record per key and subject.
public struct Notice: RecordBody {
    /// For something said again later, the key says which time, such as `still_there_12w`.
    public let key: String
    /// The issue or goal it is about.
    public let subjectID: RecordID?
    public let day: Day

    public init(key: String, subjectID: RecordID? = nil, day: Day) {
        self.key = key
        self.subjectID = subjectID
        self.day = day
    }

    public static let kind = Kind.notice
    public static let rule = MergeRule.addOnly
    public static let dayField: String? = "day"
    public static let columns: [Column] = [.text("key"), .text("subject_id"), .text("day")]
    public init(_ fields: Fields) throws {
        key = try fields.need("key")
        subjectID = try fields.maybe("subject_id")
        day = try fields.need("day")
    }
    public var json: JSON {
        .fields(["key": key.json, "subject_id": subjectID?.json, "day": day.json])
    }
    public var fixedID: RecordID? { Self.id(key: key, subjectID: subjectID) }
    static func id(key: String, subjectID: RecordID?) -> RecordID {
        .made(from: "notice", key, subjectID?.text ?? "")
    }
    public func check() throws { try require(key.isName, "key") }
}

// MARK: Worked out from Health

/// One night and what it says about the day. `day` is the local date of waking up.
public struct DailyMetric: RecordBody {
    public var day: Day
    public var tz: String
    public var hrvRMSSD: Double?
    public var hrvSDNN: Double?
    public var sleepingHR: Double?
    /// Left out if part of the night wasn't recorded.
    public var asleepMin: Double?
    /// Other sleep that ended on the day. Left out if there is none in Health.
    public var napMin: Double?
    public var score: Int?
    public var scoreParts: JSON?
    /// Names of what Health didn't have.
    public var missing: [String]
    public var methodVersion: Int

    public init(
        day: Day, tz: String, hrvRMSSD: Double? = nil, hrvSDNN: Double? = nil, sleepingHR: Double? = nil,
        asleepMin: Double? = nil, napMin: Double? = nil, score: Int? = nil, scoreParts: JSON? = nil,
        missing: [String] = [], methodVersion: Int
    ) {
        self.day = day
        self.tz = tz
        self.hrvRMSSD = hrvRMSSD
        self.hrvSDNN = hrvSDNN
        self.sleepingHR = sleepingHR
        self.asleepMin = asleepMin
        self.napMin = napMin
        self.score = score
        self.scoreParts = scoreParts
        self.missing = missing
        self.methodVersion = methodVersion
    }

    public static let kind = Kind.dailyMetric
    public static let rule = MergeRule.latest
    public static let dayField: String? = "day"
    public static let columns: [Column] = [
        .text("day"), .text("tz"), .real("hrv_rmssd"), .real("hrv_sdnn"), .real("sleeping_hr"),
        .real("asleep_min"), .real("nap_min"), .integer("score"), .json("score_parts"),
        .json("missing"), .integer("method_version"),
    ]
    public init(_ fields: Fields) throws {
        day = try fields.need("day")
        tz = try fields.need("tz")
        hrvRMSSD = try fields.maybe("hrv_rmssd")
        hrvSDNN = try fields.maybe("hrv_sdnn")
        sleepingHR = try fields.maybe("sleeping_hr")
        asleepMin = try fields.maybe("asleep_min")
        napMin = try fields.maybe("nap_min")
        score = try fields.maybe("score")
        scoreParts = try fields.maybe("score_parts")
        missing = try fields.need("missing")
        methodVersion = try fields.need("method_version")
    }
    public var json: JSON {
        .fields([
            "day": day.json, "tz": tz.json, "hrv_rmssd": hrvRMSSD?.json, "hrv_sdnn": hrvSDNN?.json,
            "sleeping_hr": sleepingHR?.json, "asleep_min": asleepMin?.json, "nap_min": napMin?.json,
            "score": score?.json, "score_parts": scoreParts, "missing": missing.json,
            "method_version": methodVersion.json,
        ])
    }
    public var fixedID: RecordID? { .made(from: "daily_metric", day.text) }
    public func check() throws {
        try requirePositive(hrvRMSSD, "hrv_rmssd")
        try requirePositive(hrvSDNN, "hrv_sdnn")
        try requirePositive(sleepingHR, "sleeping_hr")
        try requirePositive(asleepMin, "asleep_min")
        try requirePositive(napMin, "nap_min")
        try require((1...100).contains(score ?? 1), "score")
        try require(missing.allSatisfy(\.isName), "missing")
        try requirePositive(methodVersion, "method_version")
    }
}

/// A workout found in Health. The record's ID is its UUID there, in lower case. What the user says
/// about it, such as "this was a race", is an `Answer`, so reading Health again can't lose it.
public struct Workout: RecordBody {
    public enum EffortSource: String, FieldValue, CaseIterable {
        case user, apple
        case assumed = "default"
    }
    public enum RunClass: String, FieldValue, CaseIterable { case easy, quality, long, race }

    /// Such as `run` or `lift`.
    public var type: String
    public var startedAt: Moment
    public var endedAt: Moment
    public var day: Day
    public var tz: String
    /// The source app's bundle ID. Never its name, which can hold the owner's first name.
    public var sourceBundle: String
    /// Shared by copies of one workout from different apps.
    public var groupID: RecordID?
    /// False for a copy, so the group counts once.
    public var counts: Bool
    /// `nil` if Health doesn't say, which is not the same as outdoors.
    public var indoor: Bool?
    public var km: Double?
    /// Without the pauses.
    public var activeMin: Double?
    public var avgHR: Double?
    public var effort: Double?
    public var effortSource: EffortSource?
    public var sessionLoad: Double?
    public var runClass: RunClass?
    public var hardRun: Bool?
    /// `nil` if unknown, which is not the same as no.
    public var heavyLegs: Bool?
    public var plannedSessionID: RecordID?
    public var liftSessionID: RecordID?

    public init(
        type: String, startedAt: Moment, endedAt: Moment, day: Day, tz: String, sourceBundle: String,
        groupID: RecordID? = nil, counts: Bool = true, indoor: Bool? = nil, km: Double? = nil,
        activeMin: Double? = nil, avgHR: Double? = nil,
        effort: Double? = nil, effortSource: EffortSource? = nil, sessionLoad: Double? = nil,
        runClass: RunClass? = nil, hardRun: Bool? = nil, heavyLegs: Bool? = nil,
        plannedSessionID: RecordID? = nil, liftSessionID: RecordID? = nil
    ) {
        self.type = type
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.day = day
        self.tz = tz
        self.sourceBundle = sourceBundle
        self.groupID = groupID
        self.counts = counts
        self.indoor = indoor
        self.km = km
        self.activeMin = activeMin
        self.avgHR = avgHR
        self.effort = effort
        self.effortSource = effortSource
        self.sessionLoad = sessionLoad
        self.runClass = runClass
        self.hardRun = hardRun
        self.heavyLegs = heavyLegs
        self.plannedSessionID = plannedSessionID
        self.liftSessionID = liftSessionID
    }

    public static let kind = Kind.workout
    public static let rule = MergeRule.latest
    public static let dayField: String? = "day"
    public static let columns: [Column] = [
        .text("type"), .text("started_at"), .text("ended_at"), .text("day"), .text("tz"),
        .text("source_bundle"), .text("group_id"), .bool("counts"), .bool("indoor"), .real("km"),
        .real("active_min"), .real("avg_hr"),
        .real("effort"), .text("effort_source"), .real("session_load"), .text("run_class"),
        .bool("hard_run"), .bool("heavy_legs"), .text("planned_session_id"), .text("lift_session_id"),
    ]
    public init(_ fields: Fields) throws {
        type = try fields.need("type")
        startedAt = try fields.need("started_at")
        endedAt = try fields.need("ended_at")
        day = try fields.need("day")
        tz = try fields.need("tz")
        sourceBundle = try fields.need("source_bundle")
        groupID = try fields.maybe("group_id")
        counts = try fields.need("counts")
        indoor = try fields.maybe("indoor")
        km = try fields.maybe("km")
        activeMin = try fields.maybe("active_min")
        avgHR = try fields.maybe("avg_hr")
        effort = try fields.maybe("effort")
        effortSource = try fields.maybe("effort_source")
        sessionLoad = try fields.maybe("session_load")
        runClass = try fields.maybe("run_class")
        hardRun = try fields.maybe("hard_run")
        heavyLegs = try fields.maybe("heavy_legs")
        plannedSessionID = try fields.maybe("planned_session_id")
        liftSessionID = try fields.maybe("lift_session_id")
    }
    public var json: JSON {
        .fields([
            "type": type.json, "started_at": startedAt.json, "ended_at": endedAt.json, "day": day.json,
            "tz": tz.json, "source_bundle": sourceBundle.json, "group_id": groupID?.json,
            "counts": counts.json, "indoor": indoor?.json, "km": km?.json, "active_min": activeMin?.json,
            "avg_hr": avgHR?.json, "effort": effort?.json,
            "effort_source": effortSource?.json, "session_load": sessionLoad?.json,
            "run_class": runClass?.json, "hard_run": hardRun?.json, "heavy_legs": heavyLegs?.json,
            "planned_session_id": plannedSessionID?.json, "lift_session_id": liftSessionID?.json,
        ])
    }
    public func check() throws {
        try require(type.isName, "type")
        try requirePositive(km, "km")
        try require(activeMin.map { $0 > 0 } ?? true, "active_min")
        try requirePositive(avgHR, "avg_hr")
        try require((0...10).contains(effort ?? 0), "effort")
        try requirePositive(sessionLoad, "session_load")
    }
}

// MARK: Recorded by our app

/// A run that our own watch app recorded, with how each part of it went. The record's ID is the
/// run's, which Health has too. The `Workout` still comes from Health: the two are joined by
/// `pickID` and time. It never says where the run was. Only Health has the route.
public struct RunSession: RecordBody {
    public enum Ending: String, FieldValue, CaseIterable {
        case done, early
        /// "Something feels wrong" ended it.
        case feltWrong = "felt_wrong"
        /// The watch stopped, for example with an empty battery, and what was left was saved later.
        case lost
    }

    /// What a part is held to. A pace is in seconds a km.
    public typealias Target = RunDetails.Step.Target

    /// One step of the plan as it was run, with repeats written out.
    public struct Part: Hashable, FieldGroup {
        /// A step's role, or else its kind.
        public enum Role: String, FieldValue, CaseIterable {
            case warmUp = "warm_up"
            case run, hard, quick, recovery, walk
            case coolDown = "cool_down"

            public init(_ step: RunDetails.Step) {
                self =
                    switch (step.role, step.kind) {
                    case (.warmUp, _): .warmUp
                    case (.recovery, _): .recovery
                    case (.coolDown, _): .coolDown
                    case (.quick, _): .quick
                    case (nil, .run): .run
                    case (nil, .hard): .hard
                    case (nil, .walk): .walk
                    // From a pick without roles.
                    case (nil, .easy): .recovery
                    }
            }
        }
        public enum Result: String, FieldValue, CaseIterable {
            case done, short, skipped
            /// The user asked for one more.
            case added
        }

        public var role: Role
        /// Which of the repeats, from 1, and of how many. `nil` for a part that comes once.
        public var number: Int?
        public var of: Int?
        /// Without the pauses.
        public var seconds: Double
        /// `nil` if it wasn't measured, which is not the same as 0.
        public var km: Double?
        public var avgHR: Double?
        public var target: Target?
        public var result: Result

        public init(
            role: Role, number: Int? = nil, of: Int? = nil, seconds: Double, km: Double? = nil,
            avgHR: Double? = nil, target: Target? = nil, result: Result
        ) {
            self.role = role
            self.number = number
            self.of = of
            self.seconds = seconds
            self.km = km
            self.avgHR = avgHR
            self.target = target
            self.result = result
        }

        public static let keys: Set = [
            "role", "repeat", "of", "seconds", "km", "avg_hr", "target", "result",
        ]
        public init(_ fields: Fields) throws {
            role = try fields.need("role")
            number = try fields.maybe("repeat")
            of = try fields.maybe("of")
            seconds = try fields.need("seconds")
            km = try fields.maybe("km")
            avgHR = try fields.maybe("avg_hr")
            target = try fields.maybe("target")
            result = try fields.need("result")
            try require(number ?? 1 >= 1, "repeat")
            try require(of ?? 1 >= 1, "of")
            try requirePositive(seconds, "seconds")
            try requirePositive(km, "km")
            try requirePositive(avgHR, "avg_hr")
        }
        public var json: JSON {
            .fields([
                "role": role.json, "repeat": number?.json, "of": of?.json, "seconds": seconds.json,
                "km": km?.json, "avg_hr": avgHR?.json, "target": target?.json, "result": result.json,
            ])
        }
    }

    /// A whole mile or km in the user's unit, or the last piece, which is shorter.
    public struct Split: Hashable, FieldGroup {
        public var km: Double
        /// Without the pauses.
        public var seconds: Double
        public var avgHR: Double?

        public init(km: Double, seconds: Double, avgHR: Double? = nil) {
            self.km = km
            self.seconds = seconds
            self.avgHR = avgHR
        }

        public static let keys: Set = ["km", "seconds", "avg_hr"]
        public init(_ fields: Fields) throws {
            km = try fields.need("km")
            seconds = try fields.need("seconds")
            avgHR = try fields.maybe("avg_hr")
            try requirePositive(km, "km")
            try requirePositive(seconds, "seconds")
            try requirePositive(avgHR, "avg_hr")
        }
        public var json: JSON {
            .fields(["km": km.json, "seconds": seconds.json, "avg_hr": avgHR?.json])
        }
    }

    /// `nil` for a run that went on without its plan.
    public var pickID: RecordID?
    public var startedAt: Moment
    public var endedAt: Moment
    public var day: Day
    public var tz: String
    public var indoor: Bool
    /// Without the pauses.
    public var activeSeconds: Double
    /// `nil` if nothing measured it, which is not the same as 0.
    public var km: Double?
    /// `RunDetails.mostKm` of the pick: the furthest that day's limits let it go.
    public var mostKm: Double?
    public var endedAs: Ending
    /// In the order they were run.
    public var parts: [Part]
    public var splits: [Split]

    public init(
        pickID: RecordID? = nil, startedAt: Moment, endedAt: Moment, day: Day, tz: String, indoor: Bool,
        activeSeconds: Double, km: Double? = nil, mostKm: Double? = nil, endedAs: Ending,
        parts: [Part] = [], splits: [Split] = []
    ) {
        self.pickID = pickID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.day = day
        self.tz = tz
        self.indoor = indoor
        self.activeSeconds = activeSeconds
        self.km = km
        self.mostKm = mostKm
        self.endedAs = endedAs
        self.parts = parts
        self.splits = splits
    }

    public static let kind = Kind.runSession
    public static let rule = MergeRule.latest
    public static let dayField: String? = "day"
    public static let columns: [Column] = [
        .text("pick_id"), .text("started_at"), .text("ended_at"), .text("day"), .text("tz"),
        .bool("indoor"), .real("active_s"), .real("km"), .real("most_km"), .text("ended_as"),
        .json("parts"), .json("splits"),
    ]
    static let table = """
        CREATE TABLE run_session (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            pick_id TEXT, started_at TEXT NOT NULL, ended_at TEXT NOT NULL, day TEXT NOT NULL,
            tz TEXT NOT NULL, indoor INTEGER NOT NULL, active_s REAL NOT NULL, km REAL, most_km REAL,
            ended_as TEXT NOT NULL, parts_json TEXT NOT NULL, splits_json TEXT NOT NULL
        ) STRICT;
        CREATE INDEX run_session_day ON run_session (day);
        """
    public init(_ fields: Fields) throws {
        pickID = try fields.maybe("pick_id")
        startedAt = try fields.need("started_at")
        endedAt = try fields.need("ended_at")
        day = try fields.need("day")
        tz = try fields.need("tz")
        indoor = try fields.need("indoor")
        activeSeconds = try fields.need("active_s")
        km = try fields.maybe("km")
        mostKm = try fields.maybe("most_km")
        endedAs = try fields.need("ended_as")
        parts = try fields.need("parts")
        splits = try fields.need("splits")
    }
    public var json: JSON {
        .fields([
            "pick_id": pickID?.json, "started_at": startedAt.json, "ended_at": endedAt.json,
            "day": day.json, "tz": tz.json, "indoor": indoor.json, "active_s": activeSeconds.json,
            "km": km?.json, "most_km": mostKm?.json, "ended_as": endedAs.json, "parts": parts.json,
            "splits": splits.json,
        ])
    }
    public func check() throws {
        try requirePositive(activeSeconds, "active_s")
        try requirePositive(km, "km")
        try requirePositive(mostKm, "most_km")
    }
}

extension RunDetails.Step.Target: FieldGroup {
    private enum By: String, FieldValue, CaseIterable {
        case feel, pace
        case heartRate = "heart_rate"
    }

    public static var keys: Set<String> { ["by", "at_most", "fastest", "slowest"] }
    public init(_ fields: Fields) throws {
        let by: By = try fields.need("by")
        switch by {
        case .feel: self = .feel
        case .heartRate: self = .heartRate(atMost: try fields.need("at_most"))
        case .pace: self = .pace(fastest: try fields.need("fastest"), slowest: try fields.need("slowest"))
        }
        switch self {
        case .feel: break
        case .heartRate(let most): try requirePositive(most, "at_most")
        case .pace(let fastest, let slowest):
            try requirePositive(fastest, "fastest")
            try requirePositive(slowest, "slowest")
        }
    }
    public var json: JSON {
        switch self {
        case .feel: .object(["by": By.feel.json])
        case .heartRate(let most): .object(["by": By.heartRate.json, "at_most": most.json])
        case .pace(let fastest, let slowest):
            .object(["by": By.pace.json, "fastest": fastest.json, "slowest": slowest.json])
        }
    }
}

// MARK: Only the user knows

/// How the user feels on a day. One per day. Written with `Writer.saveFeel`, `reportEmergency` and
/// `takeBack`.
public struct DayFeel: RecordBody {
    public enum Feel: String, FieldValue, CaseIterable { case fine, tired, ill }

    public internal(set) var day: Day
    /// The latest answer.
    public internal(set) var feel: Stamped<Feel>?
    /// Stays on, whatever the later answers, until the user says it has passed.
    public internal(set) var ill: Flag?
    /// Emergency signs by name. Each stays on until the user confirms that a doctor says it's OK, or
    /// takes it back at once as a mis-tap.
    public internal(set) var emergency: Signs

    init(day: Day) {
        self.day = day
        emergency = [:]
    }

    public static let kind = Kind.dayFeel
    public static let rule = MergeRule.byField
    public static let dayField: String? = "day"
    public static let columns: [Column] = [.text("day"), .json("feel"), .json("ill"), .json("emergency")]
    public init(_ fields: Fields) throws {
        day = try fields.need("day")
        feel = try fields.maybe("feel")
        ill = try fields.maybe("ill")
        emergency = try fields.need("emergency")
    }
    public var json: JSON {
        .fields(["day": day.json, "feel": feel?.json, "ill": ill?.json, "emergency": emergency.json])
    }
    public var fixedID: RecordID? { Self.id(day: day) }
    static func id(day: Day) -> RecordID { .made(from: "day_feel", day.text) }
    public var lastEdit: Moment? {
        ([feel?.at, ill?.last] + emergency.values.map(\.last)).compactMap(\.self).max()
    }
    public func check() throws {
        try require(ill?.isCleared(onlyFor: [.mistake, .passed]) ?? true, "ill")
        try require(emergency.keys.allSatisfy(\.isName), "emergency")
        // An emergency can't just pass.
        try require(emergency.values.allSatisfy { $0.isCleared(onlyFor: [.mistake, .doctor]) }, "emergency")
    }
    public func merged(withEarlier other: DayFeel) -> DayFeel {
        var merged = self
        merged.feel = feel.map { mine in other.feel.map(mine.later) ?? mine } ?? other.feel
        merged.ill = ill.map { mine in other.ill.map(mine.merged) ?? mine } ?? other.ill
        merged.emergency = emergency.merged(with: other.emergency)
        return merged
    }
}

/// A sore spot, from when it is opened until it is closed. Only the phone opens and changes one, so
/// an old copy on the watch can't undo a correction.
public struct PainIssue: RecordBody {
    public enum Side: String, FieldValue, CaseIterable { case left, right, both }
    public enum OpenedAs: String, FieldValue, CaseIterable {
        case new
        case alreadyHad = "already_had"
    }
    public enum Trend: String, FieldValue, CaseIterable { case better, steady, worse }

    public var area: String
    public var side: Side?
    /// The limits in use, unless a visit names another.
    public var tissue: Tissue
    public var openedOn: Day
    public var openedAs: OpenedAs
    public var hadSince: Day?
    public var trend: Trend?
    public var usualDuring: Int?
    public var usualMorning: Int?
    /// Every answer given at opening.
    public var opening: JSON?
    /// The signs and bone questions answered yes at opening. Like the signs of a check-in, they
    /// stay until the user removes them, whichever device has the later edit.
    public internal(set) var signs: Signs
    public var holdWeekKm: Double?
    public var holdLongestKm: Double?
    /// The day the user said that it was never there, so nothing in it counts. Written with
    /// `Writer.closeIssue`. A sore spot that got better isn't closed: `Core` works that out.
    public var closedOn: Day? { closing?.on }
    /// The last time it was closed or opened again.
    var closing: Closing?
    public var note: String?

    public init(
        area: String, side: Side? = nil, tissue: Tissue, openedOn: Day, openedAs: OpenedAs = .new,
        hadSince: Day? = nil, trend: Trend? = nil, usualDuring: Int? = nil, usualMorning: Int? = nil,
        opening: JSON? = nil, holdWeekKm: Double? = nil, holdLongestKm: Double? = nil, note: String? = nil
    ) {
        self.area = area
        self.side = side
        self.tissue = tissue
        self.openedOn = openedOn
        self.openedAs = openedAs
        self.hadSince = hadSince
        self.trend = trend
        self.usualDuring = usualDuring
        self.usualMorning = usualMorning
        self.opening = opening
        signs = [:]
        self.holdWeekKm = holdWeekKm
        self.holdLongestKm = holdLongestKm
        self.note = note
    }

    public static let kind = Kind.painIssue
    public static let rule = MergeRule.byField
    public static let columns: [Column] = [
        .text("area"), .text("side"), .text("tissue"), .text("opened_on"), .text("opened_as"),
        .text("had_since"), .text("trend"), .integer("usual_during"), .integer("usual_morning"),
        .json("opening"), .json("signs"), .real("hold_week_km"), .real("hold_longest_km"),
        .json("closing"), .text("note"),
    ]
    public init(_ fields: Fields) throws {
        area = try fields.need("area")
        side = try fields.maybe("side")
        tissue = try fields.need("tissue")
        openedOn = try fields.need("opened_on")
        openedAs = try fields.need("opened_as")
        hadSince = try fields.maybe("had_since")
        trend = try fields.maybe("trend")
        usualDuring = try fields.maybe("usual_during")
        usualMorning = try fields.maybe("usual_morning")
        opening = try fields.maybe("opening")
        signs = try fields.need("signs")
        holdWeekKm = try fields.maybe("hold_week_km")
        holdLongestKm = try fields.maybe("hold_longest_km")
        closing = try fields.maybe("closing")
        note = try fields.maybe("note")
    }
    public var json: JSON {
        .fields([
            "area": area.json, "side": side?.json, "tissue": tissue.json, "opened_on": openedOn.json,
            "opened_as": openedAs.json, "had_since": hadSince?.json, "trend": trend?.json,
            "usual_during": usualDuring?.json, "usual_morning": usualMorning?.json, "opening": opening,
            "signs": signs.json, "hold_week_km": holdWeekKm?.json,
            "hold_longest_km": holdLongestKm?.json, "closing": closing?.json, "note": note?.json,
        ])
    }
    /// The first issue in this place on this day. The ID stays if the area is corrected later, so
    /// it is not a `fixedID`. A second issue gets a different `number`.
    static func id(openedOn: Day, area: String, side: Side?, number: Int) -> RecordID {
        .made(from: "pain_issue", openedOn.text, area, side?.rawValue ?? "", String(number))
    }
    public var lastEdit: Moment? { ([closing?.at] + signs.values.map(\.last)).compactMap(\.self).max() }
    public func check() throws {
        try require(area.isName, "area")
        try requirePain(usualDuring, "usual_during")
        try requirePain(usualMorning, "usual_morning")
        try require(signs.keys.allSatisfy(\.isName), "signs")
        try requirePositive(holdWeekKm, "hold_week_km")
        try requirePositive(holdLongestKm, "hold_longest_km")
        try require(signs.values.allSatisfy { $0.isCleared(onlyFor: [.mistake, .issueClosed]) }, "signs")
    }
    public func merged(withEarlier other: PainIssue) -> PainIssue {
        var merged = self
        merged.closing = closing.map { mine in other.closing.map(mine.later) ?? mine } ?? other.closing
        merged.signs = signs.merged(with: other.signs)
        return merged
    }
}

/// The user closed a sore spot, or opened it again. It has its own time, so that another change to the
/// spot on a second phone can't undo it.
struct Closing: Hashable, FieldGroup {
    let at: Moment
    let deviceID: RecordID
    /// The day it was closed. `nil` if this opened it again.
    let on: Day?
    /// The answers with pain that the user saw when they closed it. Any other one keeps it open.
    let seenPain: [PainAnswer]?

    init(at: Moment, deviceID: RecordID, on: Day? = nil, seenPain: Set<PainAnswer> = []) {
        self.at = at
        self.deviceID = deviceID
        self.on = on
        self.seenPain =
            seenPain.isEmpty ? nil : seenPain.sorted { ($0.at, $0.deviceID) < ($1.at, $1.deviceID) }
    }
    static let keys: Set = ["at", "device_id", "on", "seen_pain"]
    init(_ fields: Fields) throws {
        at = try fields.need("at")
        deviceID = try fields.need("device_id")
        on = try fields.maybe("on")
        seenPain = try fields.maybe("seen_pain")
        guard seenPain == nil || on != nil else { throw StoreError.damaged("seen_pain") }
    }
    var json: JSON {
        .fields(["at": at.json, "device_id": deviceID.json, "on": on?.json, "seen_pain": seenPain?.json])
    }

    func later(_ other: Self) -> Self {
        (at, deviceID, json.text) < (other.at, other.deviceID, other.json.text) ? other : self
    }
}

/// Names one answer about pain by when and where it was given.
struct PainAnswer: Hashable, FieldGroup {
    let at: Moment
    let deviceID: RecordID

    init(at: Moment, deviceID: RecordID) {
        self.at = at
        self.deviceID = deviceID
    }
    static let keys: Set = ["at", "device_id"]
    init(_ fields: Fields) throws {
        at = try fields.need("at")
        deviceID = try fields.need("device_id")
    }
    var json: JSON { .object(["at": at.json, "device_id": deviceID.json]) }
}

/// One check-in: one per issue in the morning, and one after each workout. Written with
/// `Writer.savePainCheck`.
public struct PainCheck: RecordBody {
    public enum Occasion: String, FieldValue, CaseIterable {
        case morning
        case afterSession = "after_session"
    }

    public let issueID: RecordID
    public let day: Day
    public let moment: Occasion
    /// The workout it follows. `nil` until it is known, because Health can have it later.
    public internal(set) var workoutUUID: RecordID?
    /// 0 to 10. `nil` if it was not asked or not answered, which is not 0.
    public internal(set) var during: Stamped<Int>?
    public internal(set) var thisMorning: Stamped<Int>?
    /// `nil` if the question wasn't answered, and empty if the answer was "none".
    public internal(set) var signs: Signs?

    init(issueID: RecordID, day: Day, moment: Occasion, workoutUUID: RecordID? = nil) {
        self.issueID = issueID
        self.day = day
        self.moment = moment
        self.workoutUUID = workoutUUID
    }

    public static let kind = Kind.painCheck
    public static let rule = MergeRule.byField
    public static let dayField: String? = "day"
    public static let columns: [Column] = [
        .text("issue_id"), .text("day"), .text("moment"), .text("workout_uuid"), .json("during"),
        .json("this_morning"), .json("signs"),
    ]
    public init(_ fields: Fields) throws {
        issueID = try fields.need("issue_id")
        day = try fields.need("day")
        moment = try fields.need("moment")
        workoutUUID = try fields.maybe("workout_uuid")
        during = try fields.maybe("during")
        thisMorning = try fields.maybe("this_morning")
        signs = try fields.maybe("signs")
    }
    public var json: JSON {
        .fields([
            "issue_id": issueID.json, "day": day.json, "moment": moment.json,
            "workout_uuid": workoutUUID?.json, "during": during?.json,
            "this_morning": thisMorning?.json, "signs": signs?.json,
        ])
    }
    /// After a session the ID can't be checked: it can be made before the workout is known.
    public var fixedID: RecordID? {
        moment == .morning ? Self.morningID(issueID: issueID, day: day) : nil
    }
    static func morningID(issueID: RecordID, day: Day) -> RecordID {
        .made(from: "pain_check", issueID.text, Occasion.morning.rawValue, day.text)
    }
    static func afterSessionID(issueID: RecordID, workout: RecordID) -> RecordID {
        .made(from: "pain_check", issueID.text, Occasion.afterSession.rawValue, workout.text)
    }
    /// For a session that isn't known. Two devices can mean two sessions, so they never share one.
    static func afterSessionID(issueID: RecordID, day: Day, device: RecordID, number: Int) -> RecordID {
        .made(
            from: "pain_check", issueID.text, Occasion.afterSession.rawValue, day.text, device.text,
            String(number))
    }
    /// The answers that say there was pain.
    var pain: [PainAnswer] {
        [during, thisMorning].compactMap(\.self).filter { $0.value > 0 }
            .map { PainAnswer(at: $0.at, deviceID: $0.deviceID) }
    }
    public var lastEdit: Moment? {
        ([during?.at, thisMorning?.at] + (signs ?? [:]).values.map(\.last)).compactMap(\.self).max()
    }
    public func check() throws {
        try requirePain(during?.value, "during")
        try requirePain(thisMorning?.value, "this_morning")
        try require((signs ?? [:]).keys.allSatisfy(\.isName), "signs")
        // A sign doesn't end because it passed, and a doctor's OK is a visit.
        try require(
            (signs ?? [:]).values.allSatisfy { $0.isCleared(onlyFor: [.mistake, .issueClosed]) }, "signs")
    }
    public func merged(withEarlier other: PainCheck) -> PainCheck {
        func both<Value>(_ mine: Value?, _ theirs: Value?, _ merge: (Value, Value) -> Value) -> Value? {
            guard let mine, let theirs else { return mine ?? theirs }
            return merge(mine, theirs)
        }
        var merged = self
        merged.workoutUUID = both(workoutUUID, other.workoutUUID, min)
        merged.during = both(during, other.during) { $0.later($1) }
        merged.thisMorning = both(thisMorning, other.thisMorning) { $0.later($1) }
        merged.signs = both(signs, other.signs) { $0.merged(with: $1) }
        return merged
    }
}

/// A check by someone qualified. A correction is a new record that names the one it replaces, which
/// can be on another issue if the visit was saved with the wrong one. `Core` decides which count.
public struct Visit: RecordBody {
    public enum SeenBy: String, FieldValue, CaseIterable { case doctor, physio, other }
    public enum Result: String, FieldValue, CaseIterable {
        case ok
        case okWithLimits = "ok_with_limits"
        case noRunning = "no_running"
        /// Takes back the visit in `replacesID`, which then never happened.
        case withdrawn
    }

    public struct Limits: Hashable, FieldGroup {
        public var painMax: Int?
        public var longestKm: Double?
        public var runsPerWeek: Int?
        public var noSpeed: Bool?
        public var noHills: Bool?
        /// The IDs of the exercises to avoid. Visits from before there was a list have the user's words, which rule
        /// out nothing.
        public var avoid: [String]?

        public init(
            painMax: Int? = nil, longestKm: Double? = nil, runsPerWeek: Int? = nil, noSpeed: Bool? = nil,
            noHills: Bool? = nil, avoid: [String]? = nil
        ) {
            self.painMax = painMax
            self.longestKm = longestKm
            self.runsPerWeek = runsPerWeek
            self.noSpeed = noSpeed
            self.noHills = noHills
            self.avoid = avoid
        }

        public static let keys: Set = [
            "pain_max", "longest_km", "runs_per_week", "no_speed", "no_hills", "avoid",
        ]
        public init(_ fields: Fields) throws {
            painMax = try fields.maybe("pain_max")
            longestKm = try fields.maybe("longest_km")
            runsPerWeek = try fields.maybe("runs_per_week")
            noSpeed = try fields.maybe("no_speed")
            noHills = try fields.maybe("no_hills")
            avoid = try fields.maybe("avoid")
            try requirePain(painMax, "pain_max")
            try requirePositive(longestKm, "longest_km")
            try requirePositive(runsPerWeek, "runs_per_week")
        }
        public var json: JSON {
            .fields([
                "pain_max": painMax?.json, "longest_km": longestKm?.json,
                "runs_per_week": runsPerWeek?.json, "no_speed": noSpeed?.json, "no_hills": noHills?.json,
                "avoid": avoid?.json,
            ])
        }
    }

    public var issueID: RecordID
    public var date: Day
    /// Never a name.
    public var seenBy: SeenBy
    public var result: Result
    public var noRunUntil: Day?
    /// Whether they said that riding a bike is fine. `nil` means no.
    public var ridingOK: Bool?
    public var tissue: Tissue?
    public var limits: Limits?
    public var limitsUntil: Day?
    /// Names of the signs they looked at. No other sign is ever kept quiet.
    public var signs: [String]
    public var painAtVisit: Int?
    public var replacesID: RecordID?

    public init(
        issueID: RecordID, date: Day, seenBy: SeenBy, result: Result, noRunUntil: Day? = nil,
        ridingOK: Bool? = nil, tissue: Tissue? = nil, limits: Limits? = nil, limitsUntil: Day? = nil,
        signs: [String] = [],
        painAtVisit: Int? = nil, replacesID: RecordID? = nil
    ) {
        self.issueID = issueID
        self.date = date
        self.seenBy = seenBy
        self.result = result
        self.noRunUntil = noRunUntil
        self.ridingOK = ridingOK
        self.tissue = tissue
        self.limits = limits
        self.limitsUntil = limitsUntil
        self.signs = signs
        self.painAtVisit = painAtVisit
        self.replacesID = replacesID
    }

    public static let kind = Kind.visit
    public static let rule = MergeRule.addOnly
    public static let dayField: String? = "date"
    public static let columns: [Column] = [
        .text("issue_id"), .text("date"), .text("seen_by"), .text("result"), .text("no_run_until"),
        .bool("riding_ok"),
        .text("tissue"), .json("limits"), .text("limits_until"), .json("signs"),
        .integer("pain_at_visit"), .text("replaces_id"),
    ]
    public init(_ fields: Fields) throws {
        issueID = try fields.need("issue_id")
        date = try fields.need("date")
        seenBy = try fields.need("seen_by")
        result = try fields.need("result")
        noRunUntil = try fields.maybe("no_run_until")
        ridingOK = try fields.maybe("riding_ok")
        tissue = try fields.maybe("tissue")
        limits = try fields.maybe("limits")
        limitsUntil = try fields.maybe("limits_until")
        signs = try fields.need("signs")
        painAtVisit = try fields.maybe("pain_at_visit")
        replacesID = try fields.maybe("replaces_id")
    }
    public var json: JSON {
        .fields([
            "issue_id": issueID.json, "date": date.json, "seen_by": seenBy.json, "result": result.json,
            "no_run_until": noRunUntil?.json, "riding_ok": ridingOK?.json, "tissue": tissue?.json,
            "limits": limits?.json,
            "limits_until": limitsUntil?.json, "signs": signs.json, "pain_at_visit": painAtVisit?.json,
            "replaces_id": replacesID?.json,
        ])
    }
    public func check() throws {
        try requirePain(painAtVisit, "pain_at_visit")
        try require(result != .withdrawn || replacesID != nil, "replaces_id")
        try require(signs.allSatisfy(\.isName), "signs")
    }
}

/// The reply to a one-off question, such as "Did you train legs?". The latest reply counts.
public struct Answer: RecordBody {
    /// The question that a new sore spot reported on the watch answers with `true`. No run that was
    /// made without knowing it is offered that day.
    public static let newSoreSpot = "new_sore_spot"

    /// The question that "Yes, but only easy for now" answers: does a doctor allow training after an emergency sign?
    /// The value lists the reports that the user was shown, each with its `at` and `device_id`. The reports stay on
    /// until a doctor allows everything, so a version that doesn't know this allows no training at all.
    public static let doctorAllowsEasy = "doctor_allows_easy"

    /// About a run, or about one exercise in a lift: `true` is "Not a record", `false` is "It's right", and anything
    /// else takes that back. No pick looks at it.
    public static let notARecord = "not_a_record"

    /// Where runs were that Health doesn't say it of. The value lists them, because many old ones are asked about at
    /// once: `runs` has the IDs, and `place` is `outside` or `treadmill`. Anything else takes that back. No pick looks
    /// at it.
    public static let runPlace = "run_place"

    /// What the watch does when the planned rest of a lift is over: `off`, `tap` or `sound`. For good and not for a day.
    /// No pick looks at it.
    public static let restReminder = "rest_reminder"

    /// The rest that the user chose on the watch, for good: `exercise` has the ID, and `seconds` how long. The phone puts
    /// it in the exercise. No pick looks at it.
    public static let restSeconds = "rest_seconds"

    /// How the plates of a gym look, for good: `gym` has its ID. `PlateLooks` says what else is in it. No pick looks at
    /// it.
    static let plateLooks = "plate_looks"

    /// Which cards Progress shows and which one comes first, for good. `CardChoice` in `AppLogic` says what is in it. No
    /// pick looks at it.
    public static let progressCards = "progress_cards"

    /// Lifts that are one, started on two devices. The value lists them. No pick looks at it.
    static let sameLift = "same_lift"

    /// Whether two logs of a lift are one set. `LiftFacts` says what is in it. No pick looks at it.
    static let sameSet = "same_set"

    public var day: Day
    public var question: String
    public var workoutUUID: RecordID?
    public var value: JSON

    public init(day: Day, question: String, workoutUUID: RecordID? = nil, value: JSON) {
        self.day = day
        self.question = question
        self.workoutUUID = workoutUUID
        self.value = value
    }

    public static let kind = Kind.answer
    public static let rule = MergeRule.addOnly
    public static let dayField: String? = "day"
    public static let columns: [Column] = [
        .text("day"), .text("question"), .text("workout_uuid"), .json("value"),
    ]
    public init(_ fields: Fields) throws {
        day = try fields.need("day")
        question = try fields.need("question")
        workoutUUID = try fields.maybe("workout_uuid")
        value = try fields.need("value")
    }
    public var json: JSON {
        .fields([
            "day": day.json, "question": question.json, "workout_uuid": workoutUUID?.json, "value": value,
        ])
    }
    public func check() throws { try require(question.isName, "question") }
}

/// The user chose something other than the pick.
public struct UserOverride: RecordBody {
    public enum OverrideKind: String, FieldValue, CaseIterable {
        case easier, swap
        case somethingElse = "something_else"
        case notToday = "not_today"
        case harder
    }

    public var day: Day
    public var pickID: RecordID?
    public var kind: OverrideKind
    public var from: JSON
    public var to: JSON?
    public var reason: String?

    public init(
        day: Day, pickID: RecordID? = nil, kind: OverrideKind, from: JSON, to: JSON? = nil,
        reason: String? = nil
    ) {
        self.day = day
        self.pickID = pickID
        self.kind = kind
        self.from = from
        self.to = to
        self.reason = reason
    }

    public static let kind = Kind.userOverride
    public static let rule = MergeRule.addOnly
    public static let dayField: String? = "day"
    public static let columns: [Column] = [
        .text("day"), .text("pick_id"), .text("kind"), .json("from"), .json("to"), .text("reason"),
    ]
    public init(_ fields: Fields) throws {
        day = try fields.need("day")
        pickID = try fields.maybe("pick_id")
        kind = try fields.need("kind")
        from = try fields.need("from")
        to = try fields.maybe("to")
        reason = try fields.maybe("reason")
    }
    public var json: JSON {
        .fields([
            "day": day.json, "pick_id": pickID?.json, "kind": kind.json, "from": from, "to": to,
            "reason": reason?.json,
        ])
    }
}

// MARK: What the app said

/// One answer to "what should I do today?", exactly as shown. Never edited: a new pick is a new
/// record, and `Reader.currentPick` says which one counts.
public struct Pick: RecordBody {
    public var day: Day
    public var kind: SessionKind
    public var plannedSessionID: RecordID?
    /// Exactly what the user was shown, with the short facts behind the reason.
    public var output: JSON
    /// Of everything `decide` was given, which stays on the device that made the pick, for 30 days.
    /// See `Reader.inputs`.
    public internal(set) var inputsHash = ""
    public var engineVersion: String
    public var configVersion: Int
    public var madeOn: Device
    public var hasLastNight: Bool
    /// `Reader.inputCounter` when the inputs were read. A higher one knows more of what the user said.
    public var inputCounter: Int

    public init(
        day: Day, kind: SessionKind, plannedSessionID: RecordID? = nil, output: JSON, engineVersion: String,
        configVersion: Int, madeOn: Device, hasLastNight: Bool, inputCounter: Int
    ) {
        self.day = day
        self.kind = kind
        self.plannedSessionID = plannedSessionID
        self.output = output
        self.engineVersion = engineVersion
        self.configVersion = configVersion
        self.madeOn = madeOn
        self.hasLastNight = hasLastNight
        self.inputCounter = inputCounter
    }

    public static let kind = Kind.pick
    public static let rule = MergeRule.addOnly
    public static let dayField: String? = "day"
    public static let columns: [Column] = [
        .text("day"), .text("kind"), .text("planned_session_id"), .json("output"),
        .text("inputs_hash"), .text("engine_version"), .integer("config_version"), .text("made_on"),
        .bool("has_last_night"), .integer("input_counter"),
    ]
    public init(_ fields: Fields) throws {
        day = try fields.need("day")
        kind = try fields.need("kind")
        plannedSessionID = try fields.maybe("planned_session_id")
        output = try fields.need("output")
        inputsHash = try fields.need("inputs_hash")
        engineVersion = try fields.need("engine_version")
        configVersion = try fields.need("config_version")
        madeOn = try fields.need("made_on")
        hasLastNight = try fields.need("has_last_night")
        inputCounter = try fields.need("input_counter")
    }
    public var json: JSON {
        .fields([
            "day": day.json, "kind": kind.json, "planned_session_id": plannedSessionID?.json,
            "output": output, "inputs_hash": inputsHash.json,
            "engine_version": engineVersion.json, "config_version": configVersion.json,
            "made_on": madeOn.json, "has_last_night": hasLastNight.json,
            "input_counter": inputCounter.json,
        ])
    }
    public func check() throws {
        try requirePositive(configVersion, "config_version")
        try require((1...Int(Moment.last)).contains(inputCounter), "input_counter")
        try require(inputsHash.wholeMatch(of: /[0-9a-f]{64}/) != nil, "inputs_hash")
    }
}

/// The user started this pick, so it stays the day's pick.
public struct PickStart: RecordBody {
    public let pickID: RecordID
    public let day: Day

    init(pickID: RecordID, day: Day) {
        self.pickID = pickID
        self.day = day
    }

    public static let kind = Kind.pickStart
    public static let rule = MergeRule.addOnly
    public static let dayField: String? = "day"
    public static let columns: [Column] = [.text("pick_id"), .text("day")]
    public init(_ fields: Fields) throws {
        pickID = try fields.need("pick_id")
        day = try fields.need("day")
    }
    public var json: JSON { .object(["pick_id": pickID.json, "day": day.json]) }
    public var fixedID: RecordID? { Self.id(pick: pickID) }
    static func id(pick: RecordID) -> RecordID { .made(from: "pick_start", pick.text) }
}
