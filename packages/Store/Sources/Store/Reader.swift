import GRDB

public enum PainState: String, CaseIterable, Sendable { case stop, worse, managed, watch, resolved }

/// A change of state of a pain issue, worked out from its check-ins and visits.
public struct PainStateChange: Hashable, Sendable {
    public let fromDay: Day
    public let state: PainState
    /// The rule behind it.
    public let rule: String
    public let engineVersion: String

    public init(fromDay: Day, state: PainState, rule: String, engineVersion: String) {
        self.fromDay = fromDay
        self.state = state
        self.rule = rule
        self.engineVersion = engineVersion
    }
}

/// Something the user reported that still counts, on the day they reported it.
public struct OpenReport: Hashable, Sendable {
    public enum What: Hashable, Sendable {
        case ill
        /// An emergency sign, by name.
        case emergency(String)
    }
    public let day: Day
    public let what: What
    public let flag: Flag
}

/// Reads the database. Valid only inside `Store.read` or `Store.write`.
public struct Reader {
    let db: Database

    /// All records of a kind, by day if it has one and then in the order they were made.
    public func all<Body: RecordBody>(_ type: Body.Type) throws -> [Saved<Body>] {
        try fetch(type, where: "1", [])
    }

    /// The records of a range of days. Only for a kind with a `dayField`.
    public func all<Body: RecordBody>(_ type: Body.Type, days: ClosedRange<Day>) throws -> [Saved<Body>] {
        guard let day = Body.dayField else { throw StoreError.refused("\(Body.kind) has no day") }
        return try fetch(
            type, where: "\(day) BETWEEN ? AND ?", [days.lowerBound.text, days.upperBound.text])
    }

    public func find<Body: RecordBody>(_ type: Body.Type, _ id: RecordID) throws -> Saved<Body>? {
        try record(Body.kind, id).flatMap(Saved.init)
    }

    // MARK: Settings and plan

    public func profile() throws -> Saved<Profile>? { try all(Profile.self).first }

    /// The current settings of the engine: the highest version.
    public func config() throws -> Saved<Config>? {
        try all(Config.self).max { a, b in
            a.body.version != b.body.version ? a.body.version < b.body.version : Saved.isLater(b, a)
        }
    }

    public func sessions(weekStart: Day) throws -> [Saved<PlannedSession>] {
        try fetch(PlannedSession.self, where: "week_start = ?", [weekStart.text])
    }

    /// The week as it was first planned. For a week that hasn't changed since, that is the plan
    /// it has now. `nil` if there is no plan.
    public func firstPlan(weekStart: Day) throws -> FirstPlan? {
        if let kept = try find(FirstPlan.self, FirstPlan.id(weekStart: weekStart)) { return kept.body }
        let sessions = try sessions(weekStart: weekStart)
        guard !sessions.isEmpty else { return nil }
        return FirstPlan(weekStart: weekStart, sessions: sessions.byID)
    }

    /// Moves by hand that a new layout of this week should respect.
    public func handMoves(weekStart: Day) throws -> [Saved<HandMove>] {
        try fetch(HandMove.self, where: "week_start = ?", [weekStart.text])
    }

    public func wasShown(_ key: String, about subjectID: RecordID? = nil) throws -> Bool {
        try find(Notice.self, Notice.id(key: key, subjectID: subjectID)) != nil
    }

    // MARK: What the user said

    /// Being ill and emergency signs that still count, from any day, oldest first.
    public func openReports() throws -> [OpenReport] {
        try all(DayFeel.self).flatMap { saved in
            let feel = saved.body
            var reports: [OpenReport] = []
            if let ill = feel.ill, ill.isOn { reports.append(.init(day: feel.day, what: .ill, flag: ill)) }
            for (sign, flag) in feel.emergency.sorted(by: { $0.key < $1.key }) where flag.isOn {
                reports.append(.init(day: feel.day, what: .emergency(sign), flag: flag))
            }
            return reports
        }
    }

    public func feel(on day: Day) throws -> DayFeel? { try find(DayFeel.self, DayFeel.id(day: day))?.body }

    public func painChecks(issue: RecordID) throws -> [Saved<PainCheck>] {
        try fetch(PainCheck.self, where: "issue_id = ?", [issue.text])
    }

    /// The visits that count, oldest first: without those that a correction replaced. If two
    /// devices corrected the same visit, the later correction counts.
    public func visits(issue: RecordID) throws -> [Saved<Visit>] {
        let all = try fetch(Visit.self, where: "issue_id = ?", [issue.text])
        let replaced = Set(all.compactMap(\.body.replacesID))
        return all.filter { visit in
            guard !replaced.contains(visit.id) else { return false }
            guard let old = visit.body.replacesID else { return true }
            return !all.contains { $0.body.replacesID == old && Saved.isLater($0, visit) }
        }
    }

    /// The latest reply to a question about a workout, or else about a day.
    public func answer(to question: String, workout: RecordID) throws -> Saved<Answer>? {
        try fetch(Answer.self, where: "question = ? AND workout_uuid = ?", [question, workout.text])
            .max { Saved.isLater($1, $0) }
    }
    public func answer(to question: String, on day: Day) throws -> Saved<Answer>? {
        try fetch(
            Answer.self, where: "question = ? AND day = ? AND workout_uuid IS NULL", [question, day.text]
        ).max { Saved.isLater($1, $0) }
    }

    /// When the user last told the app something a pick depends on. Read it together with the
    /// inputs of `decide`, and keep it in the pick.
    public func lastInputAt() throws -> Moment? {
        let kinds: [Kind] = [.dayFeel, .painIssue, .painCheck, .visit, .answer, .userOverride]
        return try kinds.compactMap {
            try String.fetchOne(db, sql: "SELECT MAX(edited_at) FROM \($0.rawValue)").flatMap(Moment.init)
        }.max()
    }

    // MARK: What the app said

    /// The pick that counts for a day, the same on every device with the same records:
    ///
    /// 1. one the user started, the first if there are two
    /// 2. the one that knows the latest thing the user said
    /// 3. one made with last night's data
    /// 4. the newest
    public func currentPick(on day: Day) throws -> Saved<Pick>? {
        let picks = try all(Pick.self, days: day...day)
        let starts = try all(PickStart.self, days: day...day).sorted { Saved.isLater($1, $0) }
        for start in starts {
            if let pick = picks.first(where: { $0.id == start.body.pickID }) { return pick }
        }
        return picks.max { a, b in
            if a.body.lastInputAt != b.body.lastInputAt {
                guard let new = b.body.lastInputAt else { return false }
                return a.body.lastInputAt.map { $0 < new } ?? true
            }
            if a.body.hasLastNight != b.body.hasLastNight { return b.body.hasLastNight }
            return Saved.isLater(b, a)
        }
    }

    public func wasStarted(pick: RecordID) throws -> Bool {
        try find(PickStart.self, PickStart.id(pick: pick)) != nil
    }

    // MARK: Pain states

    public func painStates(issue: RecordID) throws -> [PainStateChange] {
        try Row.fetchAll(
            db, sql: "SELECT * FROM pain_state WHERE issue_id = ? ORDER BY from_day", arguments: [issue.text]
        ).map { row in
            guard let day = Day(row["from_day"]), let state = PainState(rawValue: row["state"]) else {
                throw StoreError.damaged("pain_state")
            }
            return PainStateChange(
                fromDay: day, state: state, rule: row["rule"], engineVersion: row["engine_version"])
        }
    }

    /// Issues whose states must be worked out again, because the issue, a check-in or a visit
    /// changed since. Until then, keep to the more careful of the old state and the new input.
    public func painStatesDue() throws -> [RecordID] {
        try String.fetchAll(db, sql: "SELECT issue_id FROM pain_state_due ORDER BY issue_id")
            .compactMap(RecordID.init)
    }

    // MARK: Records

    /// Every record, deleted ones included, by kind and ID.
    func records() throws -> [Record] {
        try Kind.allCases.sorted { $0.rawValue < $1.rawValue }.flatMap { kind in
            let live = try fetch(kind, where: "1", [])
            let deleted = try Row.fetchAll(
                db, sql: "SELECT * FROM deleted_record WHERE kind = ?", arguments: [kind.rawValue]
            ).map { try record(kind, $0, body: nil) }
            return (live + deleted).sorted { $0.id < $1.id }
        }
    }

    func record(_ kind: Kind, _ id: RecordID) throws -> Record? {
        if let live = try fetch(kind, where: "id = ?", [id.text]).first { return live }
        return try Row.fetchOne(
            db, sql: "SELECT * FROM deleted_record WHERE kind = ? AND id = ?",
            arguments: [kind.rawValue, id.text]
        ).map { try record(kind, $0, body: nil) }
    }

    private func fetch<Body: RecordBody>(
        _ type: Body.Type, where condition: String, _ arguments: StatementArguments
    ) throws -> [Saved<Body>] {
        let order = (Body.dayField.map { [$0] } ?? []) + ["edited_at", "device_id", "id"]
        return try fetch(Body.kind, where: condition, arguments, order: order.joined(separator: ", "))
            .compactMap(Saved.init)
    }

    private func fetch(
        _ kind: Kind, where condition: String, _ arguments: StatementArguments, order: String = "id"
    ) throws -> [Record] {
        let statement = try db.cachedStatement(
            sql: "SELECT * FROM \(kind.rawValue) WHERE \(condition) ORDER BY \(order)")
        let columns = kind.body.columns
        return try Row.fetchAll(statement, arguments: arguments).map { row in
            var fields: [String: JSON] = [:]
            for column in columns { fields[column.field] = try Self.value(of: column, in: row) }
            return try record(kind, row, body: .object(fields))
        }
    }

    private func record(_ kind: Kind, _ row: Row, body: JSON?) throws -> Record {
        guard let id = RecordID(row["id"]), let editedAt = Moment(row["edited_at"] as String),
            let deviceID = RecordID(row["device_id"])
        else { throw StoreError.damaged(kind.rawValue) }
        return Record(kind: kind, id: id, editedAt: editedAt, deviceID: deviceID, body: body)
    }

    private static func value(of column: Column, in row: Row) throws -> JSON? {
        switch column.storage {
        case .text: (row[column.name] as String?)?.json
        case .integer: (row[column.name] as Int?)?.json
        case .real: (row[column.name] as Double?)?.json
        case .bool: (row[column.name] as Bool?)?.json
        case .json: try (row[column.name] as String?).map(JSON.init(parsing:))
        }
    }
}

extension [Saved<PlannedSession>] {
    var byID: [RecordID: PlannedSession] {
        Dictionary(uniqueKeysWithValues: map { ($0.id, $0.body) })
    }
}
