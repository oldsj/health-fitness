import GRDB

/// A kind that the app saves as a whole with `Writer.save`. The others have a method of their own,
/// because their rules need more than the new content.
public protocol WholeBody: RecordBody {}
extension Profile: WholeBody {}
extension Availability: WholeBody {}
extension IssuedPlan: WholeBody {}
extension Notice: WholeBody {}
extension DailyMetric: WholeBody {}
extension Workout: WholeBody {}
extension Visit: WholeBody {}
extension Answer: WholeBody {}
extension UserOverride: WholeBody {}
extension Pick: WholeBody {}

/// Changes the database. Valid only inside `Store.write`.
///
/// Every edit gets a time later than what it replaces, even if the clock was set back.
public final class Writer {
    public let reader: Reader
    let now: Moment
    let deviceID: RecordID
    /// What was changed so far, one entry per record, in its last version.
    var changes: [Record] {
        order.compactMap { changed[$0] }
    }

    private struct Key: Hashable {
        let kind: Kind
        let id: RecordID
    }
    private var order: [Key] = []
    private var changed: [Key: Record] = [:]
    private var db: Database { reader.db }

    init(db: Database, now: Moment, deviceID: RecordID) {
        reader = Reader(db: db)
        self.now = now
        self.deviceID = deviceID
    }

    /// Saves a record and returns its ID. Saving the same content again changes nothing. A kind
    /// with a fixed ID ignores `id`. An add-only record that exists stays as it is.
    @discardableResult
    public func save<Body: WholeBody>(_ body: Body, id: RecordID = .new()) throws -> RecordID {
        let earlier: [Moment]
        switch body {
        // Picks and answers are compared with each other, so a new one is later than all of them.
        case let answer as Answer:
            let last =
                try answer.workoutUUID.map { try reader.answer(to: answer.question, workout: $0) }
                ?? reader.answer(to: answer.question, on: answer.day)
            earlier = last.map { [$0.editedAt] } ?? []
        case let pick as Pick:
            earlier = try reader.all(Pick.self, days: pick.day...pick.day).map(\.editedAt)
        case let visit as Visit:
            earlier = try reader.all(Visit.self)
                .filter { $0.body.issueID == visit.issueID }.map(\.editedAt)
        default: earlier = []
        }
        return try put(body, id: body.fixedID ?? id, laterThan: earlier)
    }

    /// Deletes a workout that left Health, a day's metrics or a day's own free time. The deletion
    /// is a record too, so an older copy can't bring it back.
    public func delete<Body: WholeBody>(_ type: Body.Type, _ id: RecordID) throws {
        try remove(Body.kind, id)
    }

    // MARK: Settings and plan

    /// Adds a new version of the engine's settings, unless nothing changed. Returns its number.
    @discardableResult
    public func saveConfig(_ values: [String: JSON]) throws -> Int {
        let current = try reader.config()
        if let current, current.body.values.json.text == values.json.text { return current.body.version }
        let config = Config(version: (current?.body.version ?? 0) + 1, values: values)
        try put(config, id: .new(), laterThan: current.map { [$0.editedAt] } ?? [])
        return config.version
    }

    /// Replaces the plan of one week. Sessions that are done, missed or dropped stay whatever the
    /// new plan says, and it may not contain them in another form. Open sessions that the new plan
    /// leaves out are deleted. To show that one was dropped, include it with that state.
    ///
    /// If the week has begun, the plan it had before is kept as its first plan.
    public func savePlan(_ week: PlanWeek, sessions: [RecordID: PlannedSession], today: Day) throws {
        guard week.weekStart.isMonday, sessions.values.allSatisfy({ $0.weekStart == week.weekStart }) else {
            throw StoreError.refused("week_start")
        }
        let old = try reader.sessions(weekStart: week.weekStart).byID
        for (id, session) in old where !session.state.isOpen {
            guard sessions[id] ?? session == session else { throw StoreError.refused("session is over") }
        }
        try keepFirstPlan(weekStart: week.weekStart, today: today, orElse: sessions)
        try put(week, id: PlanWeek.id(weekStart: week.weekStart))
        for (id, session) in sessions.sorted(by: { $0.key < $1.key }) { try put(session, id: id) }
        for (id, session) in old.sorted(by: { $0.key < $1.key })
        where session.state.isOpen && sessions[id] == nil {
            try remove(.plannedSession, id)
        }
    }

    /// Changes one session, for example to `done`.
    public func editSession(_ id: RecordID, today: Day, _ change: (inout PlannedSession) -> Void) throws {
        guard var session = try reader.find(PlannedSession.self, id)?.body else {
            throw StoreError.refused("no such session")
        }
        let weekStart = session.weekStart
        try keepFirstPlan(weekStart: weekStart, today: today, orElse: [:])
        change(&session)
        guard session.weekStart == weekStart else { throw StoreError.refused("week_start") }
        try put(session, id: id)
    }

    /// Keeps the user's wish to have a session on another day. Doesn't move it: lay the week out
    /// again and save that with `savePlan`.
    public func keepHandMove(session id: RecordID, to date: Day) throws {
        guard let session = try reader.find(PlannedSession.self, id)?.body else {
            throw StoreError.refused("no such session")
        }
        let earlier = try reader.find(HandMove.self, HandMove.id(session: id))?.body
        let from = earlier?.fromDate ?? session.date
        guard from != date else { return try putBack(session: id) }
        let move = HandMove(
            plannedSessionID: id, weekStart: session.weekStart, kind: session.kind, fromDate: from,
            toDate: date)
        try put(move, id: HandMove.id(session: id))
    }

    /// Forgets a move by hand.
    public func putBack(session id: RecordID) throws { try remove(.handMove, HandMove.id(session: id)) }

    private func keepFirstPlan(
        weekStart: Day, today: Day, orElse new: [RecordID: PlannedSession]
    ) throws {
        guard weekStart <= today, try reader.record(.firstPlan, FirstPlan.id(weekStart: weekStart)) == nil
        else { return }
        let old = try reader.sessions(weekStart: weekStart).byID
        let sessions = old.isEmpty ? new : old
        guard !sessions.isEmpty else { return }
        try put(
            FirstPlan(weekStart: weekStart, sessions: sessions), id: FirstPlan.id(weekStart: weekStart))
    }

    // MARK: How the user feels

    /// "Ill" also stays on for the days after, until `takeBack`.
    public func saveFeel(_ feel: DayFeel.Feel, on day: Day) throws {
        try editFeel(day) { body, at in
            body.feel = Stamped(feel, at: at, deviceID: deviceID)
            if feel == .ill { body.ill = body.ill?.reported(at: at) ?? Flag(reportedAt: at) }
        }
    }

    public func reportEmergency(_ sign: String, on day: Day) throws {
        try editFeel(day) { body, at in
            body.emergency[sign] = body.emergency[sign]?.reported(at: at) ?? Flag(reportedAt: at)
        }
    }

    /// Ends reports that the user was shown (`Reader.openReports`): a mistake, or being ill has
    /// passed, or a doctor said it's OK. An emergency can't just pass.
    public func takeBack(_ reports: [OpenReport], because reason: Flag.Reason, today: Day) throws {
        for report in reports {
            try editFeel(report.day) { body, at in
                func cleared(_ flag: Flag?) -> Flag? {
                    flag?.clearing(through: report.flag.reportedAt, at: at, on: today, reason: reason)
                }
                switch report.what {
                case .ill:
                    guard reason != .doctor else { throw StoreError.refused("reason") }
                    body.ill = cleared(body.ill)
                case .emergency(let sign):
                    guard reason != .passed else { throw StoreError.refused("reason") }
                    body.emergency[sign] = cleared(body.emergency[sign])
                }
            }
        }
    }

    private func editFeel(_ day: Day, _ change: (inout DayFeel, Moment) throws -> Void) throws {
        let id = DayFeel.id(day: day)
        let old = try reader.record(.dayFeel, id)
        let at = stamp(after: old)
        var body = try reader.feel(on: day) ?? DayFeel(day: day)
        try change(&body, at)
        try put(body, id: id, at: at)
    }

    // MARK: Pain

    /// Opens a sore spot. If one was already opened in the same place on the same day, this updates
    /// it and keeps its signs.
    @discardableResult
    public func openIssue(_ issue: PainIssue, signs: Set<String>) throws -> RecordID {
        var number = 1
        while true {
            let id = PainIssue.id(
                openedOn: issue.openedOn, area: issue.area, side: issue.side, number: number)
            let old = try reader.find(PainIssue.self, id)?.body
            // Its area was corrected since, so it is another sore spot.
            if let old, old.area != issue.area || old.side != issue.side {
                number += 1
                continue
            }
            let at = stamp(after: try reader.record(.painIssue, id))
            var body = issue
            body.signs = (old?.signs ?? [:]).edited(to: signs, shown: [:], at: at, on: issue.openedOn)
            try put(body, id: id, at: at)
            return id
        }
    }

    /// Changes a sore spot, closes it, or corrects it. `signs` are the ones that apply now, and
    /// `shown` is what the user was looking at. Without them the signs stay as they are.
    public func editIssue(
        _ id: RecordID, signs: (now: Set<String>, shown: PainIssue)? = nil, today: Day,
        _ change: (inout PainIssue) -> Void
    ) throws {
        guard let record = try reader.record(.painIssue, id), let old = try Saved<PainIssue>(record) else {
            throw StoreError.refused("no such issue")
        }
        let at = stamp(after: record)
        var body = old.body
        change(&body)
        if let signs {
            body.signs = body.signs.edited(to: signs.now, shown: signs.shown.signs, at: at, on: today)
        }
        try put(body, id: id, at: at)
    }

    /// Saves a check-in, new or corrected.
    ///
    /// `shown` is the check-in the user was looking at, `nil` for an empty one. Only what differs
    /// from it is changed, so an answer from the other device that they never saw is kept.
    /// `during` and `thisMorning` are `nil` for a question that wasn't answered now.
    @discardableResult
    public func savePainCheck(
        issue: RecordID, day: Day, moment: PainCheck.Occasion, workout: RecordID? = nil,
        during: Int? = nil, thisMorning: Int? = nil, signs: Set<String>, shown: PainCheck? = nil,
        today: Day
    ) throws -> RecordID {
        let id = PainCheck.id(issueID: issue, day: day, moment: moment, workoutUUID: workout)
        let at = stamp(after: try reader.record(.painCheck, id))
        var body =
            try reader.find(PainCheck.self, id)?.body
            ?? PainCheck(issueID: issue, day: day, moment: moment, workoutUUID: workout)
        if let during, during != shown?.during?.value {
            body.during = Stamped(during, at: at, deviceID: deviceID)
        }
        if let thisMorning, thisMorning != shown?.thisMorning?.value {
            body.thisMorning = Stamped(thisMorning, at: at, deviceID: deviceID)
        }
        body.signs = body.signs.edited(to: signs, shown: shown?.signs ?? [:], at: at, on: today)
        try put(body, id: id, at: at)
        return id
    }

    /// Replaces the states of an issue with newly worked out ones.
    public func savePainStates(_ changes: [PainStateChange], issue: RecordID) throws {
        try db.execute(sql: "DELETE FROM pain_state WHERE issue_id = ?", arguments: [issue.text])
        for change in changes {
            try db.execute(
                sql: "INSERT INTO pain_state VALUES (?, ?, ?, ?, ?)",
                arguments: [
                    issue.text, change.fromDay.text, change.state.rawValue, change.rule, change.engineVersion,
                ])
        }
        try db.execute(sql: "DELETE FROM pain_state_due WHERE issue_id = ?", arguments: [issue.text])
    }

    // MARK: Picks

    /// The user started this pick. From now on it is the day's pick.
    public func start(pick id: RecordID) throws {
        guard let pick = try reader.find(Pick.self, id) else { throw StoreError.refused("no such pick") }
        let start = PickStart(pickID: id, day: pick.body.day)
        try put(start, id: PickStart.id(pick: id))
    }

    // MARK: Merging

    /// What happened to the records that came in.
    public struct MergeResult: Equatable, Sendable {
        public internal(set) var added = 0
        public internal(set) var updated = 0
        /// Already here in the same or a newer version.
        public internal(set) var unchanged = 0
        /// Whether something the user said is new here, so today's pick has to be made again.
        public internal(set) var hasNewInput = false
        /// Records that this device now holds in another version than the one that came in. The
        /// sender needs these back.
        public internal(set) var toSendBack: [Record] = []
    }

    /// Takes in records from a file, the other device or the server, in any order.
    public func merge(_ records: [Record]) throws -> MergeResult {
        try merge(records) { _ in }
    }

    /// `afterEach` gets the number of records done. For tests that interrupt it.
    func merge(_ records: [Record], afterEach: (Int) throws -> Void) throws -> MergeResult {
        var result = MergeResult()
        for (index, incoming) in records.enumerated() {
            let old = try reader.record(incoming.kind, incoming.id)
            let new = try old?.merged(with: incoming) ?? incoming
            if let old, old.json.text == new.json.text {
                result.unchanged += 1
            } else {
                try write(new)
                if old == nil { result.added += 1 } else { result.updated += 1 }
                switch incoming.kind {
                case .dayFeel, .painIssue, .painCheck, .visit, .answer, .userOverride:
                    result.hasNewInput = true
                default: break
                }
            }
            if new.json.text != incoming.json.text { result.toSendBack.append(new) }
            try afterEach(index + 1)
        }
        return result
    }

    // MARK: Rows

    /// The time for an edit of `old`: now, or just after it if the clock says otherwise.
    private func stamp(after old: Record?, _ others: [Moment] = []) -> Moment {
        ([now] + others.map(\.next) + (old.map { [$0.editedAt.next] } ?? [])).max()!
    }

    @discardableResult
    private func put<Body: RecordBody>(
        _ body: Body, id: RecordID, laterThan others: [Moment] = [], at: Moment? = nil
    ) throws -> RecordID {
        let json = body.json
        // The same checks as for a record that comes in, so nothing is saved that can't be exported.
        guard try Body.read(json).json.text == json.text else {
            throw StoreError.damaged("\(Body.kind.rawValue): unusual value")
        }
        let old = try reader.record(Body.kind, id)
        if let old, let content = old.body {
            if Body.rule == .addOnly || content.text == json.text { return id }
        }
        let record = Record(
            kind: Body.kind, id: id, editedAt: at ?? stamp(after: old, others), deviceID: deviceID, body: json
        )
        try save(record)
        return id
    }

    private func remove(_ kind: Kind, _ id: RecordID) throws {
        guard kind.body.rule == .latest else { throw StoreError.refused("\(kind.rawValue) is never deleted") }
        guard let old = try reader.record(kind, id), old.body != nil else { return }
        try save(Record(kind: kind, id: id, editedAt: stamp(after: old), deviceID: deviceID, body: nil))
    }

    private func save(_ record: Record) throws {
        try write(record)
        let key = Key(kind: record.kind, id: record.id)
        if changed.updateValue(record, forKey: key) == nil { order.append(key) }
    }

    private func write(_ record: Record) throws {
        let kind = record.kind.rawValue
        let head: [(any DatabaseValueConvertible)?] = [
            record.id.text, record.editedAt.text, record.deviceID.text,
        ]
        if case .object(let fields) = record.body {
            let columns = record.kind.body.columns
            let names = (["id", "edited_at", "device_id"] + columns.map(\.name)).map(
                \.quotedDatabaseIdentifier)
            let marks = names.map { _ in "?" }.joined(separator: ", ")
            try db.cachedStatement(
                sql: "INSERT OR REPLACE INTO \(kind) (\(names.joined(separator: ", "))) VALUES (\(marks))"
            ).execute(arguments: StatementArguments(head + columns.map { Self.value(of: $0, in: fields) }))
            try db.cachedStatement(sql: "DELETE FROM deleted_record WHERE kind = ? AND id = ?")
                .execute(arguments: [kind, record.id.text])
        } else {
            try db.execute(sql: "DELETE FROM \(kind) WHERE id = ?", arguments: [record.id.text])
            try db.execute(
                sql: "INSERT OR REPLACE INTO deleted_record VALUES (?, ?, ?, ?)",
                arguments: [kind] + StatementArguments(head))
        }
        switch record.kind {
        case .painIssue: try markDue(record.id.text)
        case .painCheck, .visit:
            if case .object(let fields) = record.body, case .string(let issue) = fields["issue_id"] {
                try markDue(issue)
            }
        default: break
        }
    }

    private func markDue(_ issue: String) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO pain_state_due VALUES (?)", arguments: [issue])
    }

    private static func value(of column: Column, in fields: [String: JSON]) -> (any DatabaseValueConvertible)?
    {
        guard let json = fields[column.field] else { return nil }
        return switch (column.storage, json) {
        case (.json, _): json.text
        case (.bool, .bool(let value)): value
        case (.integer, .number(let value)): Int64(value)
        case (_, .number(let value)): value
        case (_, .string(let value)): value
        default: nil
        }
    }
}
