import CryptoKit
import Foundation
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
extension RunSession: WholeBody {}
extension Visit: WholeBody {}
extension Answer: WholeBody {}
extension UserOverride: WholeBody {}

/// Changes the database. Valid only inside `Store.write`.
///
/// Every edit gets a time later than what it replaces, even if the clock was set back.
public final class Writer {
    public let reader: Reader
    public private(set) var now: Moment
    let deviceID: RecordID
    public let role: Store.Role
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
    /// What `settleLifts` still has to do.
    var unsettled = Unsettled()
    /// Lifts as `settleLifts` left them, so that one tap doesn't work a lift out again and again.
    var settled: [RecordID: LiftSession] = [:]
    var db: Database { reader.db }

    init(db: Database, now: Moment, deviceID: RecordID, role: Store.Role) {
        reader = Reader(db: db)
        self.now = now
        self.deviceID = deviceID
        self.role = role
    }

    /// What `body` saves gets another time than the rest, for something that has to count before everything else.
    public func at(_ time: Date, _ body: () throws -> Void) rethrows {
        let before = now
        now = Moment(time)
        defer { now = before }
        try body()
    }

    /// Saves a record and returns its ID. Saving the same content again changes nothing. A kind
    /// with a fixed ID ignores `id`. An add-only record that exists stays as it is.
    ///
    /// - Parameter evenIfSame: Gives the same content a new time, because the user has said it again.
    @discardableResult
    public func save<Body: WholeBody>(
        _ body: Body, id: RecordID = .new(), evenIfSame: Bool = false
    ) throws -> RecordID {
        let earlier: [Moment]
        switch body {
        // Answers and visits are compared with each other, so a new one is later than all of them.
        case let answer as Answer:
            let last =
                try answer.workoutUUID.map { try reader.answer(to: answer.question, workout: $0) }
                ?? reader.answer(to: answer.question, on: answer.day)
            earlier = last.map { [$0.editedAt] } ?? []
        case let visit as Visit:
            let all = try reader.visits()
            guard visit.replacesID.map({ old in all.contains { $0.id == old } }) ?? true else {
                throw StoreError.refused("no such visit")
            }
            earlier = all.map(\.editedAt)
        default: earlier = []
        }
        return try put(body, id: body.fixedID ?? id, laterThan: earlier, evenIfSame: evenIfSame)
    }

    /// Deletes a workout that left Health, a run recorded by mistake, a day's metrics or a day's own
    /// free time. The deletion is a record too, so an older copy can't bring it back.
    public func delete<Body: WholeBody>(_ type: Body.Type, _ id: RecordID) throws {
        try remove(Body.kind, id)
    }

    // MARK: Settings and plan

    /// Adds a new version of the engine's settings, unless nothing changed. Returns its number.
    ///
    /// - Parameter evenIfSame: As in `save`.
    @discardableResult
    public func saveConfig(_ values: [String: JSON], evenIfSame: Bool = false) throws -> Int {
        let all = try reader.all(Config.self)
        if !evenIfSame, let current = try reader.config(), values.json.isPortable,
            current.body.values.json.isIdentical(to: values.json)
        {
            return current.body.version
        }
        let config = Config(version: (all.map(\.body.version).max() ?? 0) + 1, values: values)
        try put(config, id: .new(), laterThan: all.map(\.editedAt))
        return config.version
    }

    /// Replaces the plan of one week. Sessions that are done, missed or dropped stay whatever the
    /// new plan says, and it may not contain them in another form. Open sessions that the new plan
    /// leaves out are no longer in the week. They aren't deleted, because the other device may have
    /// done one meanwhile. To show that one was dropped, include it with that state.
    ///
    /// If the week has begun, the plan it had before is kept as its first plan.
    public func savePlan(_ week: PlanWeek, sessions: [RecordID: PlannedSession], today: Day) throws {
        guard week.weekStart.isMonday, sessions.values.allSatisfy({ $0.weekStart == week.weekStart }) else {
            throw StoreError.refused("week_start")
        }
        let old = try reader.sessions(weekStart: week.weekStart).byID
        for id in sessions.keys {
            guard let other = try reader.saved(PlannedSession.self, id)?.body else { continue }
            guard other.weekStart == week.weekStart, other.state.isOpen || other == sessions[id] else {
                throw StoreError.refused("session is over or in another week")
            }
        }
        try keepFirstPlan(weekStart: week.weekStart, today: today, orElse: sessions)
        var week = week
        week.sessionIDs = Set(sessions.keys).union(old.filter { !$0.value.state.isOpen }.keys).sorted()
        try put(week, id: PlanWeek.id(weekStart: week.weekStart))
        for (id, session) in sessions.sorted(by: { $0.key < $1.key }) { try put(session, id: id) }
    }

    /// Changes one session, for example to `done`.
    public func editSession(_ id: RecordID, today: Day, _ change: (inout PlannedSession) -> Void) throws {
        guard var session = try reader.saved(PlannedSession.self, id)?.body else {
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
        guard let session = try reader.saved(PlannedSession.self, id)?.body else {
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

    /// The same for a week that is only in the picks: the user put a workout of this week on another day.
    /// Each move is one of its own, in the order they were made.
    public func keepHandMove(_ kind: SessionKind, from: Day, to: Day, weekStart: Day) throws {
        let id = RecordID.new()
        try put(
            HandMove(plannedSessionID: id, weekStart: weekStart, kind: kind, fromDate: from, toDate: to),
            id: HandMove.id(session: id), laterThan: reader.handMoves(weekStart: weekStart).map(\.editedAt))
    }

    /// Forgets every move by hand of a week.
    public func putBackAll(weekStart: Day) throws {
        for move in try reader.handMoves(weekStart: weekStart) { try remove(.handMove, move.id) }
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
            if feel == .ill { body.ill = body.ill.adding(Report(at: at, deviceID: deviceID)) }
        }
    }

    public func reportEmergency(_ sign: String, on day: Day) throws {
        try editFeel(day) { body, at in
            body.emergency[sign] = body.emergency[sign].adding(Report(at: at, deviceID: deviceID))
        }
    }

    /// Ends reports that the user was shown (`Reader.openReports`): a mistake, or being ill has
    /// passed, or a doctor said it's OK. An emergency can't just pass, and it can be a mistake only
    /// within `undoMinutes` (`emergencyUndoMinutes` in `Core`): after that, a mis-tap and feeling fine
    /// again look the same.
    public func takeBack(
        _ reports: [OpenReport], because reason: Report.Reason, undoMinutes: Double, today: Day
    ) throws {
        guard reason != .issueClosed else { throw StoreError.refused("reason") }
        for report in reports {
            try editFeel(report.day) { body, at in
                func cleared(_ flag: Flag?) -> Flag? {
                    flag?.clearing(report.flag, .init(at: at, on: today, reason: reason))
                }
                switch report.what {
                case .ill:
                    guard reason != .doctor else { throw StoreError.refused("reason") }
                    body.ill = cleared(body.ill)
                case .emergency(let sign):
                    guard reason != .passed else { throw StoreError.refused("reason") }
                    let open = report.flag.reports.filter { $0.cleared == nil }
                    guard
                        reason != .mistake
                            || open.allSatisfy({
                                Double(at.milliseconds - $0.at.milliseconds) <= undoMinutes * 60_000
                            })
                    else { throw StoreError.refused("too late for a mistake") }
                    body.emergency[sign] = cleared(body.emergency[sign])
                }
            }
        }
    }

    /// A doctor allows easy training and nothing more, after the emergency signs that the user was shown. They stay
    /// on, until `takeBack` says that a doctor allows everything. A sign that comes later isn't covered.
    public func allowOnlyEasy(after reports: [OpenReport], today: Day) throws {
        let open = reports.filter { $0.what != .ill }.flatMap(\.flag.open)
        guard !open.isEmpty else { return }
        try save(Answer(day: today, question: Answer.doctorAllowsEasy, value: open.json))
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
        try requirePhone()
        var number = 1
        while true {
            let id = PainIssue.id(
                openedOn: issue.openedOn, area: issue.area, side: issue.side, number: number)
            let old = try reader.saved(PainIssue.self, id)?.body
            // Its area was corrected since, so it is another sore spot.
            if let old, old.area != issue.area || old.side != issue.side {
                number += 1
                continue
            }
            let at = stamp(after: try reader.record(.painIssue, id))
            var body = issue
            body.signs = old?.signs ?? [:]
            body.closing = old?.closing.map { _ in Closing(at: at, deviceID: deviceID) }
            body.signs.edit(
                to: signs, shown: [:], Report(at: at, deviceID: deviceID), today: issue.openedOn)
            try put(body, id: id, at: at)
            return id
        }
    }

    /// Changes a sore spot or corrects it. `signs` are the ones that apply now, and `shown` is what
    /// the user was looking at. Without them the signs stay as they are.
    public func editIssue(
        _ id: RecordID, signs: (now: Set<String>, shown: PainIssue)? = nil, today: Day,
        _ change: (inout PainIssue) -> Void
    ) throws {
        try changeIssue(id) { body, at in
            change(&body)
            if let signs {
                body.signs.edit(
                    to: signs.now, shown: signs.shown.signs, Report(at: at, deviceID: deviceID), today: today)
            }
        }
    }

    /// Closes a sore spot that was never there. That takes back the signs that were `shown`, in the
    /// issue and in `checks`. It is refused if there is something the user hasn't seen: a sign that is
    /// on, or an answer with pain.
    ///
    /// A sore spot that got better isn't closed. `Core` works that out from the check-ins.
    public func closeIssue(
        _ id: RecordID, shown: PainIssue, checks: [Saved<PainCheck>], today: Day
    ) throws {
        guard let now = try reader.issue(id)?.body else { throw StoreError.refused("no such issue") }
        let nowChecks = try reader.painChecks(issue: id)
        let shownChecks = Dictionary(checks.map { ($0.id, $0.body) }) { $1 }
        guard now.signs.areShown(in: shown.signs),
            nowChecks.allSatisfy({ check in
                let shown = shownChecks[check.id]
                return check.body.signs?.areShown(in: shown?.signs ?? [:]) ?? true
                    && Set(check.body.pain).isSubset(of: shown?.pain ?? [])
            })
        else { throw StoreError.refused("there is a sign or pain that wasn't shown") }

        try changeIssue(id) { body, at in
            body.closing = Closing(
                at: at, deviceID: deviceID, on: today, seenPain: Set(nowChecks.flatMap(\.body.pain)))
            body.signs.clear(now.signs, .init(at: at, on: today, reason: .issueClosed))
        }
        for check in nowChecks {
            guard let signs = check.body.signs, !signs.on.isEmpty,
                var body = try reader.saved(PainCheck.self, check.id)?.body
            else { continue }
            let at = stamp(after: try reader.record(.painCheck, check.id))
            body.signs?.clear(signs, .init(at: at, on: today, reason: .issueClosed))
            try put(body, id: check.id, at: at)
        }
    }

    /// Opens a closed sore spot again. Everything that closing it took back counts again.
    public func reopenIssue(_ id: RecordID) throws {
        try changeIssue(id) { body, at in body.closing = Closing(at: at, deviceID: deviceID) }
    }

    private func changeIssue(_ id: RecordID, _ change: (inout PainIssue, Moment) -> Void) throws {
        try requirePhone()
        guard let record = try reader.record(.painIssue, id), let old = try Saved<PainIssue>(record) else {
            throw StoreError.refused("no such issue")
        }
        let at = stamp(after: record)
        var body = old.body
        change(&body, at)
        try put(body, id: id, at: at)
    }

    private func requirePhone() throws {
        guard role == .phone else { throw StoreError.refused("only the phone changes a sore spot") }
    }

    /// Saves a check-in, new or corrected.
    ///
    /// `shown` is the check-in the user was looking at, `nil` for an empty one. Only what differs
    /// from it is changed, so an answer from the other device that they never saw is kept. A sign
    /// that is still ticked counts as reported again. `during`, `thisMorning` and `signs` are `nil`
    /// for a question that wasn't answered now, and `signs` is empty for the answer "none".
    ///
    /// After a session whose workout isn't in Health yet, leave out `workout`. Once it is known, save
    /// again with it and with `shown`, and the check-in stays one.
    @discardableResult
    public func savePainCheck(
        issue: RecordID, day: Day, moment: PainCheck.Occasion, workout: RecordID? = nil,
        during: Int? = nil, thisMorning: Int? = nil, signs: Set<String>?, shown: Saved<PainCheck>? = nil,
        today: Day
    ) throws -> RecordID {
        let id = try painCheckID(issue: issue, day: day, moment: moment, workout: workout, shown: shown)
        let at = stamp(after: try reader.record(.painCheck, id))
        var body =
            try reader.saved(PainCheck.self, id)?.body
            ?? PainCheck(issueID: issue, day: day, moment: moment)
        body.workoutUUID = body.workoutUUID ?? workout
        if let during, during != shown?.body.during?.value {
            body.during = Stamped(during, at: at, deviceID: deviceID)
        }
        if let thisMorning, thisMorning != shown?.body.thisMorning?.value {
            body.thisMorning = Stamped(thisMorning, at: at, deviceID: deviceID)
        }
        if let signs {
            var edited = body.signs ?? [:]
            edited.edit(
                to: signs, shown: shown?.body.signs ?? [:], Report(at: at, deviceID: deviceID), today: today)
            body.signs = edited
        }
        try put(body, id: id, at: at)
        return id
    }

    private func painCheckID(
        issue: RecordID, day: Day, moment: PainCheck.Occasion, workout: RecordID?, shown: Saved<PainCheck>?
    ) throws -> RecordID {
        if let shown {
            let old = shown.body
            guard old.issueID == issue, old.day == day, old.moment == moment,
                workout == nil || old.workoutUUID == nil || old.workoutUUID == workout
            else { throw StoreError.refused("another check-in was shown") }
            return shown.id
        }
        guard moment == .afterSession else {
            guard workout == nil else { throw StoreError.refused("a morning has no workout") }
            return PainCheck.morningID(issueID: issue, day: day)
        }
        if let workout {
            let same = try reader.painChecks(issue: issue).first { $0.body.workoutUUID == workout }
            return same?.id ?? PainCheck.afterSessionID(issueID: issue, workout: workout)
        }
        var number = 1
        while try reader.record(
            .painCheck,
            PainCheck.afterSessionID(issueID: issue, day: day, device: deviceID, number: number)) != nil
        { number += 1 }
        return PainCheck.afterSessionID(issueID: issue, day: day, device: deviceID, number: number)
    }

    /// Replaces the states of an issue with newly worked out ones. `due` is the issue's entry in
    /// `Reader.painStatesDue` from when they were worked out. If something changed since, the issue
    /// stays due.
    public func savePainStates(_ changes: [PainStateChange], due: PainStatesDue) throws {
        let issue = due.issueID
        // Without it nobody knows the area or the tissue. It is on its way from the other device.
        guard try reader.saved(PainIssue.self, issue) != nil else {
            throw StoreError.refused("no such issue")
        }
        let old = try reader.painStates(issue: issue)
        try db.execute(sql: "DELETE FROM pain_state WHERE issue_id = ?", arguments: [issue.text])
        for change in changes {
            try db.execute(
                sql: "INSERT INTO pain_state VALUES (?, ?, ?, ?, ?)",
                arguments: [
                    issue.text, change.fromDay.text, change.state.rawValue, change.rule, change.engineVersion,
                ])
        }
        try db.execute(
            sql: "DELETE FROM pain_state_due WHERE issue_id = ? AND mark = ?",
            arguments: [issue.text, due.mark])
        // A pick made with the old states knows less than this device does now.
        if try reader.painStates(issue: issue) != old { try raiseInputCounter() }
    }

    /// Has every issue's states worked out again, for example after the rules changed.
    public func markPainStatesDue() throws {
        for issue in try reader.saved(PainIssue.self) { try markDue(issue.id.text) }
    }

    // MARK: Picks

    /// How long the full inputs of a pick are kept. They are about 70 KB.
    static let daysToKeepInputs = 30

    /// Saves a pick, and on this device only also what `decide` was given.
    @discardableResult
    public func savePick(_ pick: Pick, inputs: JSON) throws -> RecordID {
        guard inputs.isPortable else { throw StoreError.damaged("inputs: unusual value") }
        var pick = pick
        let text = inputs.text
        pick.inputsHash = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        // Picks are compared with each other, so a new one is later than all of the day's.
        let earlier = try reader.all(Pick.self, days: pick.day...pick.day).map(\.editedAt)
        let id = try put(pick, id: .new(), laterThan: earlier)
        let tooOld = Moment(now.date.addingTimeInterval(-Double(Self.daysToKeepInputs) * 86_400))
        try db.execute(sql: "DELETE FROM pick_inputs WHERE saved_at < ?", arguments: [tooOld.text])
        try db.execute(
            sql: "INSERT INTO pick_inputs VALUES (?, ?, ?)", arguments: [id.text, now.text, text])
        return id
    }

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
        /// Already here in the same or a newer version, or in one that nothing replaces.
        public internal(set) var unchanged = 0
        /// Whether something the user said is new here, so today's pick has to be made again.
        public internal(set) var hasNewInput = false
    }

    /// Takes in records from a file, the other device or the server, in any order. With `sender`,
    /// they don't go back to it, except those that this device holds in another version.
    public func merge(_ records: [Record], from sender: RecordID? = nil) throws -> MergeResult {
        try merge(records, from: sender) { _ in }
    }

    /// `afterEach` gets the number of records done. For tests that interrupt it.
    func merge(
        _ records: [Record], from sender: RecordID?, afterEach: (Int) throws -> Void
    ) throws -> MergeResult {
        var result = MergeResult()
        for (index, incoming) in records.enumerated() {
            let old = try reader.record(incoming.kind, incoming.id)
            let isFromServer = sender == ServerLink.peer
            let new =
                try (isFromServer ? serverReading(incoming, over: old) : nil)
                ?? old?.merged(with: incoming) ?? incoming
            if let old, old.isIdentical(to: new) {
                result.unchanged += 1
            } else {
                try write(new)
                if old == nil { result.added += 1 } else { result.updated += 1 }
                if incoming.isUserInput { result.hasNewInput = true }
            }
            if let sender {
                // Of a record that nothing replaces, the sender keeps its version too. Ours doesn't go
                // back, or both would send theirs forever.
                if new.isIdentical(to: incoming) || new.isFixed {
                    try confirm([Receipt(for: new)], from: sender)
                } else {
                    try queue(new, for: sender)
                }
            }
            try afterEach(index + 1)
        }
        try settleLifts()
        if result.hasNewInput { try raiseInputCounter() }
        return result
    }

    /// This device now knows more than any pick it has seen.
    private func raiseInputCounter() throws {
        let seen = try Int.fetchOne(db, sql: "SELECT MAX(input_counter) FROM pick") ?? 0
        let next = max(Int(now.milliseconds), try reader.inputCounter() + 1, seen + 1)
        try db.execute(
            sql: "UPDATE device SET input_counter = ?", arguments: [min(next, Int(Moment.last))])
    }

    // MARK: Sending

    /// From now on, keeps a list of what `peer` hasn't confirmed, for these kinds. It starts with
    /// everything there is of them. Use the other device's ID, or one for the server.
    public func connect(to peer: RecordID, sending kinds: Set<Kind>) throws {
        try connect(to: peer, sending: kinds, listing: kinds)
    }

    /// - Parameter new: Of those, the kinds that everything goes on the list of. The others are on it already.
    func connect(to peer: RecordID, sending kinds: Set<Kind>, listing new: Set<Kind>) throws {
        try db.execute(
            sql: "INSERT INTO peer VALUES (?, ?) ON CONFLICT DO UPDATE SET takes = excluded.takes",
            arguments: [peer.text, kinds.map(\.rawValue).sorted().joined(separator: " ")])
        // Picks come last here, after what they know.
        for kind in Kind.allCases {
            let arguments: StatementArguments = [peer.text, kind.rawValue]
            guard kinds.contains(kind) else {
                try db.execute(sql: "DELETE FROM unsent WHERE peer_id = ? AND kind = ?", arguments: arguments)
                continue
            }
            guard new.contains(kind) else { continue }
            for (table, condition) in [
                (kind.rawValue, "1"), ("deleted_record", "kind = '\(kind.rawValue)'"),
            ] {
                try db.execute(
                    sql: """
                        INSERT OR IGNORE INTO unsent (peer_id, kind, id)
                        SELECT ?, ?, id FROM \(table) WHERE \(condition) ORDER BY edited_at, id
                        """, arguments: arguments)
            }
        }
    }

    /// Forgets a device that is no longer paired, and what it hasn't received.
    public func disconnect(from peer: RecordID) throws {
        try db.execute(sql: "DELETE FROM peer WHERE id = ?", arguments: [peer.text])
    }

    /// `peer` says it has saved these versions. A record that changed since stays on the list.
    public func confirm(_ receipts: [Receipt], from peer: RecordID) throws {
        for receipt in receipts {
            guard let kind = Kind(rawValue: receipt.kind),
                try reader.record(kind, receipt.id)?.version == receipt.version
            else { continue }
            try db.cachedStatement(sql: "DELETE FROM unsent WHERE peer_id = ? AND kind = ? AND id = ?")
                .execute(arguments: [peer.text, receipt.kind, receipt.id.text])
        }
    }

    /// Puts a record on the lists of every peer that takes its kind, or only of `peer`. One that is
    /// on a list keeps its place, so it still goes out before the picks that know of it.
    func queue(_ record: Record, for peer: RecordID? = nil) throws {
        try db.cachedStatement(
            sql: """
                INSERT OR IGNORE INTO unsent (peer_id, kind, id)
                SELECT id, :kind, :id FROM peer
                WHERE ' ' || takes || ' ' LIKE '% ' || :kind || ' %' AND (:peer IS NULL OR id = :peer)
                """
        ).execute(arguments: ["kind": record.kind.rawValue, "id": record.id.text, "peer": peer?.text])
    }

    // MARK: Rows

    /// The time for an edit of `old`: now, or just after it if the clock says otherwise.
    private func stamp(after old: Record?, _ others: [Moment] = []) -> Moment {
        ([now] + others.map(\.next) + (old.map { [$0.editedAt.next] } ?? [])).max()!
    }

    @discardableResult
    func put<Body: RecordBody>(
        _ body: Body, id: RecordID, laterThan others: [Moment] = [], at: Moment? = nil,
        evenIfSame: Bool = false
    ) throws -> RecordID {
        let json = body.json
        // The same checks as for a record that comes in, so nothing is saved that can't be exported.
        guard try Body.read(json).json.isIdentical(to: json) else {
            throw StoreError.damaged("\(Body.kind.rawValue): unusual value")
        }
        let old = try reader.record(Body.kind, id)
        if let old, let content = old.body {
            if Body.rule == .addOnly || content.isIdentical(to: json) && !evenIfSame { return id }
        }
        let record = Record(
            kind: Body.kind, id: id, editedAt: at ?? stamp(after: old, others), deviceID: deviceID, body: json
        )
        try save(record)
        return id
    }

    /// Later than every other goal, so that there is never a doubt which one counts.
    func putGoal(_ goal: Goal, id: RecordID) throws {
        try put(goal, id: id, laterThan: reader.all(Goal.self).map(\.editedAt))
    }

    func remove(_ kind: Kind, _ id: RecordID) throws {
        guard kind.body.rule == .latest else { throw StoreError.refused("\(kind.rawValue) is never deleted") }
        guard let old = try reader.record(kind, id), old.body != nil else { return }
        try save(Record(kind: kind, id: id, editedAt: stamp(after: old), deviceID: deviceID, body: nil))
    }

    private func save(_ record: Record) throws {
        try write(record)
        let key = Key(kind: record.kind, id: record.id)
        if changed.updateValue(record, forKey: key) == nil { order.append(key) }
        if record.isUserInput { try raiseInputCounter() }
    }

    private func write(_ record: Record) throws {
        let isReading = record.kind == .healthDay
        // The watch has no use for them, whoever sends them.
        guard !isReading || role == .phone else { throw StoreError.refused("health_day") }
        if isReading { try keepSaid(before: record) }
        let kind = record.kind.rawValue
        let head: [(any DatabaseValueConvertible)?] = [
            record.id.text, record.editedAt.text, record.deviceID.text,
        ]
        if case .object(let fields) = record.body {
            let columns = record.kind.body.columns
            let names = (["id", "edited_at", "device_id"] + columns.map(\.name)).map(
                \.quotedDatabaseIdentifier)
            let marks = names.map { _ in "?" }.joined(separator: ", ")
            // A reading's row says more than its record, and that stays.
            let update = names.map { "\($0) = excluded.\($0)" }.joined(separator: ", ")
            try db.cachedStatement(
                sql: """
                    INSERT \(isReading ? "" : "OR REPLACE") INTO \(kind) (\(names.joined(separator: ", ")))
                    VALUES (\(marks)) \(isReading ? "ON CONFLICT (id) DO UPDATE SET \(update)" : "")
                    """
            ).execute(arguments: StatementArguments(head + columns.map { Self.value(of: $0, in: fields) }))
            if isReading { try markSaid(record.id) }
            try db.cachedStatement(sql: "DELETE FROM deleted_record WHERE kind = ? AND id = ?")
                .execute(arguments: [kind, record.id.text])
        } else {
            try db.execute(sql: "DELETE FROM \(kind) WHERE id = ?", arguments: [record.id.text])
            try db.execute(
                sql: "INSERT OR REPLACE INTO deleted_record VALUES (?, ?, ?, ?)",
                arguments: [kind] + StatementArguments(head))
        }
        try queue(record)
        switch record.kind {
        case .painIssue: try markDue(record.id.text)
        case .painCheck:
            if case .object(let fields) = record.body, case .string(let issue) = fields["issue_id"] {
                try markDue(issue)
            }
        case .visit: try markDue(visit: record.id)
        case .liftEvent, .trackEvent, .answer: try unsettled.add(record)
        default: break
        }
    }

    private func markDue(_ issue: String) throws {
        try db.execute(
            sql: "INSERT OR REPLACE INTO pain_state_due VALUES (?, ?)",
            arguments: [issue, RecordID.new().text])
    }

    /// Marks every issue that this visit, what it corrects or its corrections belong to. The
    /// correction can be on another issue, and it can arrive before what it corrects.
    private func markDue(visit id: RecordID) throws {
        let visits = try reader.visits()
        var linked: Set = [id]
        var count = 0
        while count < linked.count {
            count = linked.count
            for visit in visits {
                guard let old = visit.body.replacesID else { continue }
                if linked.contains(old) || linked.contains(visit.id) { linked.formUnion([old, visit.id]) }
            }
        }
        for issue in Set(visits.filter { linked.contains($0.id) }.map(\.body.issueID.text)) {
            try markDue(issue)
        }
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
