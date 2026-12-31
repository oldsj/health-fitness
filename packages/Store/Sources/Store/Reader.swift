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

/// An issue whose states must be worked out again.
public struct PainStatesDue: Hashable, Sendable {
    public let issueID: RecordID
    /// Changes each time something about the issue does.
    let mark: String
}

/// A kind that can be read directly. Sore spots, check-ins and planned sessions can't: what is saved
/// isn't all there is to them, so they have readers of their own.
public protocol PlainBody: RecordBody {}
extension Profile: PlainBody {}
extension Config: PlainBody {}
extension Availability: PlainBody {}
extension PlanWeek: PlainBody {}
extension FirstPlan: PlainBody {}
extension HandMove: PlainBody {}
extension IssuedPlan: PlainBody {}
extension Notice: PlainBody {}
extension DailyMetric: PlainBody {}
extension Workout: PlainBody {}
extension RunSession: PlainBody {}
extension DayFeel: PlainBody {}
extension Visit: PlainBody {}
extension Answer: PlainBody {}
extension UserOverride: PlainBody {}
extension Pick: PlainBody {}
extension PickStart: PlainBody {}

/// Reads the database. Valid only inside `Store.read` or `Store.write`.
public struct Reader {
    let db: Database

    /// All records of a kind, by day if it has one and then in the order they were made.
    public func all<Body: PlainBody>(_ type: Body.Type) throws -> [Saved<Body>] { try saved(type) }

    /// The records of a range of days. Only for a kind with a `dayField`.
    public func all<Body: PlainBody>(_ type: Body.Type, days: ClosedRange<Day>) throws -> [Saved<Body>] {
        guard let day = Body.dayField else { throw StoreError.refused("\(Body.kind) has no day") }
        return try fetch(
            type, where: "\(day) BETWEEN ? AND ?", [days.lowerBound.text, days.upperBound.text])
    }

    /// The next records of a kind after one of them, in the order of their IDs. For a long list that is read in several
    /// short reads, because a write waits for as long as a read takes.
    public func some<Body: PlainBody>(_ type: Body.Type, after id: RecordID?, most: Int) throws -> [Saved<
        Body
    >] {
        try fetch(Body.kind, where: "id > ?", [id?.text ?? ""], order: "id LIMIT \(most)").compactMap(
            Saved.init)
    }

    /// Goes up with every row that is written, for as long as the store is open. The same number in two reads: nothing
    /// changed in between.
    public var changes: Int { db.totalChangesCount }

    public func find<Body: PlainBody>(_ type: Body.Type, _ id: RecordID) throws -> Saved<Body>? {
        try saved(type, id)
    }

    /// The last workout before a day that counts, whichever of these types it was.
    public func lastWorkout(before day: Day, types: [String]) throws -> Saved<Workout>? {
        let marks = types.map { _ in "?" }.joined(separator: ", ")
        return try fetch(
            Workout.self,
            where: """
                id = (SELECT id FROM workout WHERE day < ? AND counts AND type IN (\(marks))
                ORDER BY started_at DESC LIMIT 1)
                """, StatementArguments([day.text] + types)
        ).first
    }

    /// How much there is from before a day, and the first day with something. A copy of a workout isn't counted.
    public func older(than day: Day) throws -> (workouts: Int, nights: Int, from: Day?) {
        func look(_ table: String, _ condition: String) throws -> (Int, String?) {
            let row = try Row.fetchOne(
                db, sql: "SELECT COUNT(*), MIN(day) FROM \(table) WHERE day < ? AND \(condition)",
                arguments: [day.text])!
            return (row[0], row[1])
        }
        let (workouts, first) = try look("workout", "counts")
        let (nights, firstNight) = try look("daily_metric", "1")
        return (workouts, nights, [first, firstNight].compactMap(\.self).min().flatMap(Day.init))
    }

    /// How much there is of everything, by the type of workout, and the first day with something. A copy of a
    /// workout isn't counted.
    public func past() throws -> (workouts: [String: Int], nights: Int, from: Day?) {
        let rows = try Row.fetchAll(
            db, sql: "SELECT type, COUNT(*) AS n, MIN(day) AS day FROM workout WHERE counts GROUP BY type")
        let night = try Row.fetchOne(db, sql: "SELECT COUNT(*) AS n, MIN(day) AS day FROM daily_metric")!
        return (
            Dictionary(uniqueKeysWithValues: rows.map { ($0["type"], $0["n"]) }), night["n"],
            (rows + [night]).compactMap { $0["day"] as String? }.min().flatMap(Day.init)
        )
    }

    /// The first day with a workout from Health or a run of ours, however long ago. A lift that was only logged
    /// here or came from a file isn't one: it says nothing about runs, rides and walks.
    ///
    /// - Parameter ours: The bundle IDs of this app. Health always gives an app what it wrote itself, so a lift
    ///   of ours in there says no more than here.
    public func firstWorkout(ours: [String]) throws -> Day? {
        try String.fetchOne(
            db,
            sql: """
                SELECT MIN(day) FROM (
                    SELECT day FROM workout WHERE counts
                        AND NOT (type = 'lift' AND source_bundle IN (\(databaseQuestionMarks(count: ours.count))))
                    UNION ALL SELECT day FROM run_session)
                """, arguments: StatementArguments(ours)
        ).flatMap(Day.init)
    }

    /// The first day with a lift that has sets, logged here or from a file, however long ago.
    public func firstLift() throws -> Day? {
        try String.fetchOne(
            db, sql: "SELECT MIN(day) FROM lift_session WHERE state = 'finished' AND logged_sets > 0"
        ).flatMap(Day.init)
    }

    /// As it is saved, for any kind.
    func saved<Body: RecordBody>(_ type: Body.Type) throws -> [Saved<Body>] {
        try fetch(type, where: "1", [])
    }
    func saved<Body: RecordBody>(_ type: Body.Type, _ id: RecordID) throws -> Saved<Body>? {
        try record(Body.kind, id).flatMap(Saved.init)
    }

    // MARK: Settings and plan

    public func profile() throws -> Saved<Profile>? { try all(Profile.self).first }

    /// The current settings of the engine: the latest edit.
    public func config() throws -> Saved<Config>? {
        try all(Config.self).max { Saved.isLater($1, $0) }
    }

    /// The sessions in the week's plan. If the week was planned on two devices, the later plan
    /// counts. A session of the other one stays only if it was started or done, because that happened.
    public func sessions(weekStart: Day) throws -> [Saved<PlannedSession>] {
        let sessions = try fetch(PlannedSession.self, where: "week_start = ?", [weekStart.text])
        guard let plan = try find(PlanWeek.self, PlanWeek.id(weekStart: weekStart)) else { return sessions }
        let planned = Set(plan.body.sessionIDs)
        return sessions.filter {
            planned.contains($0.id) || $0.body.state == .started || $0.body.state == .done
        }
    }

    /// One session, if it is in its week's plan or was started or done.
    public func session(_ id: RecordID) throws -> Saved<PlannedSession>? {
        guard let weekStart = try saved(PlannedSession.self, id)?.body.weekStart else { return nil }
        return try sessions(weekStart: weekStart).first { $0.id == id }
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

    /// The emergency signs after which a doctor allowed easy training and nothing more, each with the first day that
    /// the user said so. They are open reports as long as the doctor hasn't allowed everything.
    public func easyOnlyDays() throws -> [Report.Key: Day] {
        try fetch(Answer.self, where: "question = ?", [Answer.doctorAllowsEasy]).reduce(into: [:]) {
            days, answer in
            // One that can't be read allows nothing.
            for key in [Report.Key](json: answer.body.value) ?? [] {
                days[key] = min(days[key] ?? answer.body.day, answer.body.day)
            }
        }
    }

    public func feel(on day: Day) throws -> DayFeel? { try find(DayFeel.self, DayFeel.id(day: day))?.body }

    /// Every sore spot, closed ones included.
    ///
    /// One that the user closed as a mistake is open again (`closedOn` is `nil`) if there is something
    /// they didn't see when they closed it: a sign that is on, or an answer with pain.
    public func issues() throws -> [Saved<PainIssue>] {
        try saved(PainIssue.self).map { try asItCounts($0) }
    }
    public func issue(_ id: RecordID) throws -> Saved<PainIssue>? {
        try saved(PainIssue.self, id).map { try asItCounts($0) }
    }

    private func asItCounts(_ issue: Saved<PainIssue>) throws -> Saved<PainIssue> {
        var body = issue.body
        guard body.closedOn != nil else {
            body.signs = body.signs.mapValues(\.reopened)
            return issue.with(body)
        }
        let seen = Set(body.closing?.seenPain ?? [])
        let checks = try painChecks(issue: issue.id).map(\.body)
        if !body.signs.on.isEmpty || checks.contains(where: { $0.signs?.on.isEmpty == false })
            || !checks.flatMap(\.pain).allSatisfy(seen.contains)
        {
            body.closing = nil
        }
        return issue.with(body)
    }

    /// The check-ins of a sore spot, oldest first.
    public func painChecks(issue: RecordID) throws -> [Saved<PainCheck>] {
        let checks = try fetch(PainCheck.self, where: "issue_id = ?", [issue.text])
        if try saved(PainIssue.self, issue)?.body.closedOn != nil { return checks }
        return checks.map { check in
            var body = check.body
            body.signs = body.signs?.mapValues(\.reopened)
            return check.with(body)
        }
    }

    /// Every visit for every issue, corrected and withdrawn ones included, oldest first. Give all of
    /// them to `Visit.counted` in `Core`, the one place that decides which count.
    public func visits() throws -> [Saved<Visit>] { try all(Visit.self) }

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

    /// Goes up whenever this device learns something from the user, typed here or on another device.
    /// Read it together with the inputs of `decide`, and keep it in the pick.
    public func inputCounter() throws -> Int {
        try Int.fetchOne(db, sql: "SELECT input_counter FROM device")!
    }

    // MARK: What the app said

    /// The pick to show for a day. `nil` means that there is none this device may offer: work out the
    /// pain states that are due, make a pick, and ask again.
    ///
    /// Another device's pick can be made without knowing a stop sign and still lead, because one
    /// number can't tell what a pick knew. So while something can stop or limit training, only a pick
    /// counts that this device made knowing all it knows now, even if another was started. A screen
    /// for a workout under way uses `wasStarted`.
    public func pickToOffer(on day: Day) throws -> Saved<Pick>? {
        guard try painStatesDue().isEmpty else { return nil }
        guard try hasLimits(on: day) else { return try currentPick(on: day) }
        let me = try Store.deviceID(db)
        let counter = try inputCounter()
        return try all(Pick.self, days: day...day)
            .filter { $0.deviceID == me && $0.body.inputCounter == counter }
            .max { Saved.isLater($1, $0) }
    }

    /// Whether something can stop or limit training on this day. What it means for the pick is
    /// up to `Core`.
    private func hasLimits(on day: Day) throws -> Bool {
        if try !openReports().isEmpty { return true }
        // There is no training on the day that a doctor's OK comes for that day's emergency.
        let hasEnded = try all(DayFeel.self).contains { feel in
            feel.body.emergency.values.flatMap(\.reports).contains {
                guard let cleared = $0.cleared, cleared.reason == .doctor else { return false }
                return max(cleared.on, feel.body.day) >= day
            }
        }
        if hasEnded { return true }
        let spots = try all(Answer.self, days: day...day).filter { $0.body.question == Answer.newSoreSpot }
        if !spots.isEmpty { return true }
        return try Bool.fetchOne(
            db,
            sql: """
                SELECT EXISTS (SELECT 1 FROM pain_state s WHERE state <> 'resolved' AND from_day =
                (SELECT MAX(from_day) FROM pain_state WHERE issue_id = s.issue_id))
                """)!
    }

    /// The leading pick of a day, the same on every device with the same records. It may not know
    /// what this device knows, so the app only gets `pickToOffer`:
    ///
    /// 1. one the user started, the first if there are two
    /// 2. the one that knows most of what the user said, by its `inputCounter`
    /// 3. one made with last night's data
    /// 4. the newest
    func currentPick(on day: Day) throws -> Saved<Pick>? {
        let picks = try all(Pick.self, days: day...day)
        let starts = try all(PickStart.self, days: day...day).sorted { Saved.isLater($1, $0) }
        for start in starts {
            if let pick = picks.first(where: { $0.id == start.body.pickID }) { return pick }
        }
        return picks.max { a, b in
            if a.body.inputCounter != b.body.inputCounter { return a.body.inputCounter < b.body.inputCounter }
            if a.body.hasLastNight != b.body.hasLastNight { return b.body.hasLastNight }
            return Saved.isLater(b, a)
        }
    }

    public func wasStarted(pick: RecordID) throws -> Bool {
        try find(PickStart.self, PickStart.id(pick: pick)) != nil
    }

    /// What each pick of these days was for, by its ID. It reads nothing else of them, so it is quick for
    /// many days.
    public func pickKinds(days: ClosedRange<Day>) throws -> [RecordID: SessionKind] {
        try Row.fetchAll(
            db, sql: "SELECT id, kind FROM pick WHERE day BETWEEN ? AND ?",
            arguments: [days.lowerBound.text, days.upperBound.text]
        ).reduce(into: [:]) { kinds, row in
            guard let id = RecordID(row["id"]), let kind = SessionKind(rawValue: row["kind"]) else {
                throw StoreError.damaged("pick")
            }
            kinds[id] = kind
        }
    }

    /// What `decide` was given for this pick. `nil` if another device made it or after 30 days.
    public func inputs(pick: RecordID) throws -> JSON? {
        try String.fetchOne(
            db, sql: "SELECT inputs_json FROM pick_inputs WHERE pick_id = ?", arguments: [pick.text]
        ).map(JSON.init(parsing:))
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
    /// changed since. Until then, keep to the more careful of the old state and the new input. Read
    /// it together with what the states are worked out from. An issue that hasn't arrived yet stays due.
    public func painStatesDue() throws -> [PainStatesDue] {
        try Row.fetchAll(db, sql: "SELECT * FROM pain_state_due ORDER BY issue_id").compactMap { row in
            RecordID(row["issue_id"]).map { PainStatesDue(issueID: $0, mark: row["mark"]) }
        }
    }

    // MARK: Sending

    /// What this device or the server hasn't confirmed yet, in the order it was saved. Send it in
    /// this order, so that a stop sign arrives before a pick that knows it.
    public func unsent(to peer: RecordID, limit: Int = 500) throws -> [Record] {
        try Row.fetchAll(
            db, sql: "SELECT kind, id FROM unsent WHERE peer_id = ? ORDER BY number LIMIT ?",
            arguments: [peer.text, limit]
        ).compactMap { row in
            guard let kind = Kind(rawValue: row["kind"]), let id = RecordID(row["id"]) else { return nil }
            return try record(kind, id)
        }
    }

    // MARK: Records

    /// Every record, deleted ones included, by kind and ID.
    func records(of kinds: [Kind] = Kind.allCases) throws -> [Record] {
        try kinds.sorted { $0.rawValue < $1.rawValue }.flatMap { kind in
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

    func fetch<Body: RecordBody>(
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
