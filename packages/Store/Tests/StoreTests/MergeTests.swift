import Foundation
import Testing

@testable import Store

private let today = day("2026-03-04")

/// A phone and a watch that share nothing yet.
struct Pair {
    let folder: TestFolder
    let phone: Store
    let watch: Store

    init(_ other: String = "watch", as role: Store.Role = .watch) throws {
        folder = try TestFolder()
        phone = try folder.store("phone")
        watch = try folder.store(other, as: role)
    }

    /// Exchanges everything, in both directions, and checks that both end up the same.
    func sync() throws {
        let fromPhone = try phone.read { try $0.records() }
        try phone.merge(try watch.read { try $0.records() })
        try watch.merge(fromPhone)
        #expect(try phone.export() == watch.export())
    }
}

@Test func checkInsFromBothDevicesBecomeOne() throws {
    let pair = try Pair()
    let issue = Samples.issue
    func check() throws -> Saved<PainCheck> { try pair.phone.read { try $0.painChecks(issue: issue) }[0] }

    // The watch asked first and got a sign. The phone, which doesn't know, gets other numbers.
    try pair.watch.write(now: at("04T07:00")) {
        try $0.savePainCheck(
            issue: issue, day: today, moment: .morning, during: 2, thisMorning: 3,
            signs: ["limp_walking"], today: today)
    }
    try pair.phone.write(now: at("04T07:05")) {
        try $0.savePainCheck(
            issue: issue, day: today, moment: .morning, thisMorning: 1, signs: [], today: today)
    }
    try pair.sync()
    #expect(try pair.phone.read { try $0.painChecks(issue: issue) }.count == 1)
    #expect(try check().body.during?.value == 2)  // Not asked on the phone, which is not 0.
    #expect(try check().body.thisMorning?.value == 1)
    #expect(try check().body.signs?.on == ["limp_walking"])
    #expect(try pair.phone.read { try $0.painStatesDue() }.map(\.issueID) == [issue])

    // The user sees the sign on the phone and takes it off. The watch reported another meanwhile.
    let shown = try check()
    try pair.watch.write(now: at("04T07:20")) {
        try $0.savePainCheck(
            issue: issue, day: today, moment: .morning, during: 2, thisMorning: 1,
            signs: ["pop"], today: today)
    }
    try pair.phone.write(now: at("04T07:30")) {
        try $0.savePainCheck(
            issue: issue, day: today, moment: .morning, during: 2, thisMorning: 1, signs: [], shown: shown,
            today: today)
    }
    try pair.sync()
    #expect(try check().body.signs?.on == ["pop"])
}

@Test func aSignReportedAgainUnseenSurvivesItsRemoval() throws {
    let pair = try Pair()
    func save(_ store: Store, _ time: String, _ signs: Set<String>, shown: Saved<PainCheck>?) throws {
        try store.write(now: at(time)) {
            try $0.savePainCheck(
                issue: Samples.issue, day: today, moment: .morning, signs: signs, shown: shown, today: today)
        }
    }
    func check() throws -> Saved<PainCheck> {
        try pair.phone.read { try $0.painChecks(issue: Samples.issue) }[0]
    }
    try save(pair.phone, "04T07:00", ["numb"], shown: nil)
    let shown = try check()
    try save(pair.watch, "04T07:59", ["numb"], shown: nil)
    try save(pair.phone, "04T08:00", [], shown: shown)
    #expect(try check().body.signs?.on == [])
    try pair.sync()
    #expect(try check().body.signs?.on == ["numb"])
}

@Test func afterASessionThereIsOneCheckInPerWorkout() throws {
    let store = try TestFolder().store()
    try store.write(now: at("04T18:00")) { writer in
        for workout in [Samples.device, Samples.other, Samples.other] {
            try writer.savePainCheck(
                issue: Samples.issue, day: today, moment: .afterSession, workout: workout, during: 1,
                signs: [], today: today)
        }
    }
    #expect(try store.read { try $0.painChecks(issue: Samples.issue) }.count == 2)
}

@Test func illStaysUntilItHasPassed() throws {
    let pair = try Pair()
    try pair.watch.write(now: at("04T06:30")) { try $0.saveFeel(.ill, on: today) }
    try pair.phone.write(now: at("04T07:00")) { try $0.saveFeel(.fine, on: today) }
    try pair.sync()
    #expect(try pair.phone.read { try $0.feel(on: today)?.feel?.value } == .fine)
    let open = try pair.phone.read { try $0.openReports() }
    #expect(open.map(\.what) == [.ill])

    // Two days later, on another day's screen.
    try pair.phone.write(now: at("06T07:00")) {
        try $0.takeBack(open, because: .passed, undoMinutes: 10, today: day("2026-03-06"))
    }
    try pair.sync()
    #expect(try pair.watch.read { try $0.openReports() }.isEmpty)
    #expect(try pair.watch.read { try $0.feel(on: today)?.ill?.reports[0].cleared?.on } == day("2026-03-06"))
}

@Test func clearingAnEmergencyCoversOnlyWhatWasShown() throws {
    let pair = try Pair()
    try pair.phone.write(now: at("04T07:00")) { try $0.reportEmergency("chest_pain", on: today) }
    let shown = try pair.phone.read { try $0.openReports() }
    try pair.watch.write(now: at("04T07:50")) { try $0.reportEmergency("chest_pain", on: today) }
    #expect(throws: StoreError.self) {
        try pair.phone.write(now: at("04T08:00")) {
            try $0.takeBack(shown, because: .passed, undoMinutes: 10, today: today)
        }
    }
    try pair.phone.write(now: at("04T08:00")) {
        try $0.takeBack(shown, because: .doctor, undoMinutes: 10, today: today)
    }
    #expect(try pair.phone.read { try $0.openReports() }.isEmpty)
    try pair.sync()
    #expect(try pair.phone.read { try $0.openReports() }.map(\.what) == [.emergency("chest_pain")])
}

@Test func theSameSoreSpotOpenedTwiceIsOneIssue() throws {
    let pair = try Pair("new phone", as: .phone)
    let knee = PainIssue(area: "knee", side: .left, tissue: .joint, openedOn: today)
    var tendon = knee
    tendon.tissue = .tendon
    let id = try pair.watch.make("04T07:00") { try $0.openIssue(knee, signs: ["gave_way"]) }
    #expect(try pair.phone.make("04T07:10") { try $0.openIssue(tendon, signs: []) } == id)
    try pair.sync()
    let issues = try pair.phone.read { try $0.saved(PainIssue.self) }
    #expect(issues.count == 1)
    #expect(issues[0].body.tissue == .tendon)
    #expect(issues[0].body.signs.on == ["gave_way"])

    // Its area was wrong. A real knee issue on the same day is then another issue.
    let second = try pair.phone.make("04T08:00") { writer in
        try writer.editIssue(id, today: today) { $0.area = "calf" }
        return try writer.openIssue(knee, signs: [])
    }
    #expect(second != id)
    #expect(try pair.phone.read { try $0.saved(PainIssue.self) }.count == 2)
}

@Test func visitsAnswersAndNoticesAreOnlyAdded() throws {
    let pair = try Pair()
    let visit = Visit(issueID: Samples.issue, date: today, seenBy: .physio, result: .ok)
    let id = try pair.phone.make("04T07:00") { try $0.save(visit) }
    try pair.sync()
    var correction = visit
    correction.replacesID = id
    correction.result = .noRunning
    try pair.phone.write(now: at("04T08:00")) { try $0.save(correction) }
    correction.result = .okWithLimits
    try pair.watch.write(now: at("04T08:01")) { try $0.save(correction) }
    try pair.sync()
    #expect(try pair.phone.read { try $0.all(Visit.self) }.count == 3)
    #expect(try pair.phone.read { try $0.visits() }.map(\.body.replacesID) == [nil, id, id])

    // An existing one can't be changed or deleted.
    try pair.phone.write(now: at("04T09:00")) { try $0.save(correction, id: id) }
    #expect(try pair.phone.read { try $0.find(Visit.self, id)?.body } == visit)
    #expect(throws: StoreError.self) {
        try pair.phone.write(now: at("04T09:00")) { try $0.delete(Visit.self, id) }
    }

    let run = Samples.other
    for (store, time, value) in [(pair.phone, "04T09:00", true), (pair.watch, "04T09:01", false)] {
        try store.write(now: at(time)) {
            try $0.save(Answer(day: today, question: "was_race", workoutUUID: run, value: .bool(value)))
            try $0.save(Notice(key: "race_week_risk", day: today))
        }
    }
    try pair.sync()
    #expect(try pair.phone.read { try $0.answer(to: "was_race", workout: run)?.body.value } == .bool(false))
    #expect(try pair.phone.read { try $0.all(Answer.self) }.count == 2)
    #expect(try pair.phone.read { try $0.all(Notice.self) }.count == 1)
    #expect(try pair.phone.read { try $0.wasShown("race_week_risk") })
}

private func pick(
    _ kind: SessionKind, night: Bool = false, on day: Day = today, _ writer: Writer, output: JSON = .null
) throws -> RecordID {
    try writer.savePick(
        Pick(
            day: day, kind: kind, output: output, engineVersion: "1", configVersion: 1, madeOn: .phone,
            hasLastNight: night, inputCounter: writer.reader.inputCounter()), inputs: .null)
}

@Test func thePickThatCounts() throws {
    let pair = try Pair()
    func current() throws -> SessionKind? {
        try pair.sync()
        return try pair.phone.read { try $0.currentPick(on: today)?.body.kind }
    }
    #expect(try current() == nil)

    // Last night's data beats a newer pick without it.
    let run = try pair.watch.make("04T06:30") { try pick(.runQuality, night: true, $0) }
    _ = try pair.phone.make("04T07:00") { try pick(.runEasy, $0) }
    #expect(try current() == .runQuality)

    // But not one that knows of a check-in the other never saw.
    let rest = try pair.phone.make("04T08:00") {
        try $0.saveFeel(.tired, on: today)
        return try pick(.rest, $0)
    }
    #expect(try current() == .rest)

    // Once started, it is fixed. If both were started, the first counts.
    try pair.watch.write(now: at("04T08:10")) { try $0.start(pick: run) }
    try pair.phone.write(now: at("04T08:20")) {
        try $0.start(pick: rest)
        try $0.saveFeel(.fine, on: today)
        _ = try pick(.walk, night: true, $0)
    }
    #expect(try current() == .runQuality)
    #expect(try pair.phone.read { try $0.wasStarted(pick: run) })
}

/// The phone knows a stop sign that the watch's pick didn't, whatever the watch's clock says.
@Test(arguments: [0.0, 365]) func aPickThatKnowsTheStopSignWins(daysAhead: Double) throws {
    let pair = try Pair()
    try pair.phone.write(now: at("04T07:00")) {
        try $0.savePainCheck(
            issue: Samples.issue, day: today, moment: .morning, signs: ["limp_walking"], today: today)
    }
    try pair.watch.write(now: at("04T07:05").addingTimeInterval(daysAhead * 86_400)) {
        try $0.saveFeel(.fine, on: today)
        _ = try pick(.runQuality, night: true, $0)
    }
    let fromWatch = try pair.watch.read { try $0.records() }
    #expect(try pair.phone.merge(fromWatch, now: at("04T07:06")).hasNewInput)
    _ = try pair.phone.make("04T07:10") { try pick(.rest, $0) }
    try pair.sync()
    #expect(try pair.watch.read { try $0.currentPick(on: today)?.body.kind } == .rest)
}

@Test func aClockThatWasOnceAheadDoesNotFreezeThePick() throws {
    let store = try TestFolder().store()
    try store.write(now: at("04T07:00").addingTimeInterval(365 * 86_400)) {
        try $0.saveFeel(.fine, on: day("2026-03-01"))
    }
    _ = try store.make("04T07:00") { try pick(.runQuality, night: true, $0) }
    _ = try store.make("04T08:00") {
        try $0.savePainCheck(
            issue: Samples.issue, day: today, moment: .morning, signs: ["limp_walking"], today: today)
        return try pick(.rest, $0)
    }
    #expect(try store.read { try $0.currentPick(on: today)?.body.kind } == .rest)
}

@Test func fullInputsStayOnTheDeviceFor30Days() throws {
    let pair = try Pair()
    let inputs = json(#"{"invented_marker":[1,2]}"#)
    func save(_ time: Date) throws -> RecordID {
        var id: RecordID?
        try pair.phone.write(now: time) {
            id = try $0.savePick(
                Pick(
                    day: today, kind: .rest, output: json(#"{"reason":"Rest."}"#), engineVersion: "1",
                    configVersion: 1, madeOn: .phone, hasLastNight: false, inputCounter: 1), inputs: inputs)
        }
        return id!
    }
    let first = try save(at("04T07:00"))
    try pair.sync()
    #expect(try pair.phone.read { try $0.inputs(pick: first) } == inputs)
    #expect(try pair.watch.read { try $0.inputs(pick: first) } == nil)
    #expect(try !String(decoding: pair.phone.export(), as: UTF8.self).contains("invented_marker"))

    _ = try save(at("04T07:00").addingTimeInterval(29 * 86_400))
    #expect(try pair.phone.read { try $0.inputs(pick: first) } == inputs)
    let last = try save(at("04T07:01").addingTimeInterval(30 * 86_400))
    #expect(try pair.phone.read { try $0.inputs(pick: first) } == nil)
    #expect(try pair.phone.read { try $0.inputs(pick: last) } == inputs)
    #expect(try pair.phone.read { try $0.find(Pick.self, first) } != nil)
}

/// The watch made a run without knowing the stop sign, and its pick leads by its counter.
@Test func onlyAPickThatKnowsTheStopIsOffered() throws {
    let pair = try Pair()
    let knee = PainIssue(area: "knee", tissue: .joint, openedOn: today)
    let id = try pair.phone.make("04T06:00") { try $0.openIssue(knee, signs: []) }
    func offer(_ store: Store) throws -> SessionKind? {
        try store.read { try $0.pickToOffer(on: today)?.body.kind }
    }
    func work(_ store: Store, _ time: String, _ state: PainState) throws {
        try store.write(now: at(time)) {
            for due in try $0.reader.painStatesDue() {
                let change = PainStateChange(fromDay: today, state: state, rule: "r", engineVersion: "1")
                try $0.savePainStates([change], due: due)
            }
        }
    }
    try pair.phone.write(now: at("04T07:00")) { try $0.saveFeel(.fine, on: today) }
    try pair.sync()
    try work(pair.watch, "04T07:00", .managed)
    try pair.phone.write(now: at("04T07:01")) {
        try $0.savePainCheck(issue: id, day: today, moment: .morning, signs: ["pop"], today: today)
    }
    _ = try pair.watch.make("04T07:02") { try pick(.runQuality, night: true, $0) }
    #expect(try offer(pair.watch) == .runQuality)
    let picks = try pair.watch.read { try $0.records() }.filter { $0.kind == .pick }
    try pair.phone.merge(picks, now: at("04T07:03"))

    #expect(try offer(pair.phone) == nil)  // The states are due.
    let early = try pair.phone.make("04T07:03") { try pick(.runEasy, $0) }
    try work(pair.phone, "04T07:03", .stop)
    #expect(try offer(pair.phone) == nil)  // This run was made before the states were.
    _ = try pair.phone.make("04T07:04") { try pick(.rest, $0) }
    #expect(try offer(pair.phone) == .rest)
    #expect(try pair.phone.read { try $0.find(Pick.self, early) } != nil)

    // The watch hears of the sign. The phone's rest doesn't count there until it made its own, and
    // that one doesn't send the phone back to work.
    try pair.sync()
    #expect(try offer(pair.watch) == nil)
    try work(pair.watch, "04T07:06", .stop)
    _ = try pair.watch.make("04T07:06") { try pick(.rest, $0) }
    try pair.sync()
    #expect(try offer(pair.watch) == .rest)
    #expect(try offer(pair.phone) == .rest)

    // A run that was started leads, but it isn't offered.
    try pair.watch.write(now: at("04T07:07")) { try $0.start(pick: early) }
    #expect(try pair.watch.read { try $0.currentPick(on: today)?.id } == early)
    #expect(try offer(pair.watch) == .rest)
}

@Test(arguments: ["emergency", "ended", "ill", "new spot", "watch"])
func aRunMadeWithoutKnowingIsNotOffered(what: String) throws {
    let store = try TestFolder().store()
    let old = try store.read { try $0.inputCounter() }
    func offer(_ time: String, _ kind: SessionKind, _ counter: Int) throws -> SessionKind? {
        try store.write(now: at(time)) {
            try $0.savePick(
                Pick(
                    day: today, kind: kind, output: .null, engineVersion: "1", configVersion: 1,
                    madeOn: .phone, hasLastNight: true, inputCounter: counter), inputs: .null)
        }
        return try store.read { try $0.pickToOffer(on: today)?.body.kind }
    }
    #expect(try offer("04T06:00", .runEasy, old) == .runEasy)
    try store.write(now: at("04T07:00")) {
        switch what {
        case "ill": try $0.saveFeel(.ill, on: today)
        case "watch":
            _ = try $0.openIssue(PainIssue(area: "knee", tissue: .joint, openedOn: today), signs: [])
            let state = PainStateChange(fromDay: today, state: .watch, rule: "new", engineVersion: "1")
            try $0.savePainStates([state], due: $0.reader.painStatesDue()[0])
        case "new spot":
            try $0.save(Answer(day: today, question: Answer.newSoreSpot, value: .bool(true)))
        default: try $0.reportEmergency("fainted", on: today)
        }
        if what == "ended" {
            try $0.takeBack(
                $0.reader.openReports(), because: .doctor, undoMinutes: 10, today: today)
        }
    }
    #expect(try store.read { try $0.pickToOffer(on: today) } == nil)
    #expect(try offer("04T07:01", .runEasy, old) == nil)
    #expect(try offer("04T07:02", .rest, store.read { try $0.inputCounter() }) == .rest)
}

/// Two devices with clocks that disagree do random things and only sometimes hear from each other.
/// Whatever order the records arrive in, and however often, everyone ends with the same bytes.
@Test(arguments: 0..<10) func anyOrderGivesOneResult(seed: Int) throws {
    var random = SeededRandom(seed)
    let folder = try TestFolder()
    let devices = [try folder.store("phone"), try folder.store("other phone")]
    let days = ["2026-03-02", "2026-03-03"].map(day)
    let signs = ["limp_walking", "numb", "pop"]
    var log: [Record] = []
    var stale: [Saved<PainCheck>] = []

    for step in 0..<120 {
        let store = devices.randomElement(using: &random)!
        if random.chance(0.2) {
            // Part of what was made so far arrives.
            try store.merge(log.filter { _ in random.chance(0.3) }.shuffled(using: &random))
            continue
        }
        let now = Date(
            timeIntervalSince1970: moment("03T07:00").date.timeIntervalSince1970
                + Double(step / 4 + Int.random(in: -5...5, using: &random)))
        let date = days.randomElement(using: &random)!
        let sign = signs.randomElement(using: &random)!
        let level = Int.random(in: 0...10, using: &random)
        let issues = try store.read { try $0.saved(PainIssue.self) }
        let picks = try store.read { try $0.all(Pick.self) }
        let action = Int.random(in: 0...10, using: &random)
        let chosen = Set(signs.filter { _ in random.chance(0.4) })
        let shown = stale.randomElement(using: &random)
        let flip = random.chance(0.5)
        let issue = issues.randomElement(using: &random)
        let pick = picks.randomElement(using: &random)
        log += try store.write(now: now) { writer in
            switch action {
            case 0: try writer.saveFeel([.fine, .tired, .ill][level % 3], on: date)
            case 1: try writer.reportEmergency(sign, on: date)
            case 2:
                try writer.takeBack(
                    writer.reader.openReports().filter { _ in flip }, because: .mistake, undoMinutes: 1e9,
                    today: date)
            case 3:
                try writer.openIssue(
                    PainIssue(area: flip ? "knee" : "calf", tissue: .joint, openedOn: date), signs: chosen)
            case 4:
                guard let issue else { return }
                try writer.editIssue(issue.id, signs: (chosen, issue.body), today: date) {
                    $0.usualDuring = level
                }
            case 5, 6, 7:
                // Sometimes from a screen that was opened long ago.
                let day = shown?.body.day ?? date
                let moment = shown?.body.moment ?? (flip ? .morning : .afterSession)
                let id = try writer.savePainCheck(
                    issue: Samples.issue, day: day, moment: moment, during: flip ? level : nil,
                    thisMorning: flip ? nil : level, signs: chosen, shown: shown, today: day)
                if let saved = try writer.reader.saved(PainCheck.self, id) { stale.append(saved) }
            case 8:
                try writer.save(
                    Answer(
                        day: date, question: flip ? "trained_legs" : "was_race", value: .number(Double(level))
                    ))
                try writer.save(UserOverride(day: date, kind: .easier, from: .number(Double(level))))
            case 9:
                _ = try StoreTests.pick(.rest, night: flip, on: date, writer, output: .number(Double(level)))
            default: if let pick { try writer.start(pick: pick.id) }
            }
        }
        if stale.count > 6 { stale.removeFirst() }
    }

    for device in devices { try device.merge(log.shuffled(using: &random)) }
    let expected = try devices[0].export()
    #expect(try devices[1].export() == expected)
    for number in 0..<4 {
        let store = try folder.store("fresh-\(number)")
        var records = (log + log.filter { _ in random.chance(0.3) }).shuffled(using: &random)
        while !records.isEmpty {
            let count = min(records.count, Int.random(in: 1...30, using: &random))
            try store.merge(Array(records.prefix(count)))
            records.removeFirst(count)
        }
        #expect(try store.export() == expected)
        for date in days {
            #expect(
                try store.read { try $0.currentPick(on: date) }
                    == devices[0].read { try $0.currentPick(on: date) })
        }
    }
}

/// The server's tests read the same cases, so it refuses and merges like the app.
private func sharedCases(_ name: String) throws -> [[String: JSON]] {
    let file = try JSON(parsing: Data(contentsOf: repo.appending(path: "vectors/records.json")))
    guard case .object(let lists) = file, case .array(let cases)? = lists[name] else { return [] }
    return cases.compactMap { if case .object(let fields) = $0 { fields } else { nil } }
}

@Test func refusesTheSameRecordsAsTheServer() throws {
    let cases = try sharedCases("refused")
    #expect(cases.count > 20)
    for fields in cases {
        let title = String(json: fields["title"]!)!
        let record = fields["record"]!
        // It fits its schema, so only the rules beyond that refuse it.
        #expect(try SchemaChecker().accepts(record, "record.json"), "\(title)")
        #expect(throws: StoreError.self, "\(title)") { try Record(json: record) }
    }
}

@Test func mergesTheSameAsTheServer() throws {
    let cases = try sharedCases("merged")
    #expect(cases.count > 10)
    for fields in cases {
        let title = String(json: fields["title"]!)!
        let (a, b) = (try Record(json: fields["a"]!), try Record(json: fields["b"]!))
        let both = try Record(json: fields["merged"]!)
        #expect(try a.merged(with: b).isIdentical(to: both), "\(title)")
        #expect(try b.merged(with: a).isIdentical(to: both), "\(title)")
    }
}

@Test func keepsWhatWasAddedLikeTheServer() throws {
    let cases = try sharedCases("added")
    #expect(cases.count > 15)
    let folder = try TestFolder()
    let peer = RecordID.new()
    var number = 0
    /// A device that has `saved` on its list for `peer`, and then gets the other version.
    func meet(_ saved: Record, _ other: Record, stays: Record, _ title: String) throws {
        number += 1
        let store = try folder.store("store-\(number)")
        try store.merge([saved])
        try store.write(now: at("31T13:00")) { try $0.connect(to: peer, sending: Set(Kind.allCases)) }
        func record() throws -> Record? { try store.read { try $0.record(saved.kind, saved.id) } }

        let result = try store.merge([other], from: peer)
        #expect(result.updated == (stays == saved ? 0 : 1), "\(title)")
        #expect(try record() == stays, "\(title)")
        // Nothing goes back over a record that both keep, so the sending comes to an end.
        let unsent = try store.read { try $0.unsent(to: peer) }
        #expect(unsent == (stays == other || saved.isFixed ? [] : [saved]), "\(title)")

        // From a file it is the same, and the rest of the file comes in.
        let new = Record(
            kind: .availability, id: Samples.device, editedAt: saved.editedAt, deviceID: peer, body: nil)
        #expect(try store.importFile(ExportFile.write([other, new])).added == 1, "\(title)")
        #expect(try record() == stays, "\(title)")
    }
    for fields in cases {
        let title = String(json: fields["title"]!)!
        let (saved, other) = (try Record(json: fields["saved"]!), try Record(json: fields["other"]!))
        let staysSaved = String(json: fields["stays"]!) == "saved"
        try meet(saved, other, stays: staysSaved ? saved : other, title)
        // Whoever has the other version keeps that one, unless the first counts for both.
        try meet(other, saved, stays: saved.isFixed || !staysSaved ? other : saved, title)
    }
}
