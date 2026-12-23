import Foundation
import Testing

@testable import Store

private let today = day("2026-03-04")
private let issue = Samples.issue

extension Store {
    fileprivate func check(
        _ time: String, _ signs: Set<String>?, shown: Saved<PainCheck>? = nil, morning: Int? = nil
    ) throws {
        try write(now: at(time)) {
            try $0.savePainCheck(
                issue: issue, day: today, moment: .morning, thisMorning: morning, signs: signs, shown: shown,
                today: today)
        }
    }
    fileprivate var check: Saved<PainCheck> {
        get throws { try read { try $0.painChecks(issue: issue) }[0] }
    }
    fileprivate var reports: [OpenReport] { get throws { try read { try $0.openReports() } } }
}

@Test func aCorrectedMisTapLeavesTheOtherDevicesSignOn() throws {
    let pair = try Pair()
    try pair.watch.check("04T07:00", ["limp_walking"])
    try pair.phone.check("04T07:10", ["limp_walking"])
    try pair.phone.check("04T07:11", [], shown: pair.phone.check)
    #expect(try pair.phone.check.body.signs?.on == [])
    try pair.sync()
    #expect(try pair.phone.check.body.signs?.on == ["limp_walking"])

    // Now both reports are shown, so this takes back both.
    try pair.phone.check("04T07:20", [], shown: pair.phone.check)
    try pair.sync()
    #expect(try pair.watch.check.body.signs?.on == [])
}

/// The watch's report is from before the correction, or its clock is slow and only says so.
@Test(arguments: ["04T07:00", "04T07:10", "04T07:30"])
func aCorrectedMisTapLeavesTheOtherDevicesEmergencyOn(time: String) throws {
    let pair = try Pair()
    try pair.watch.write(now: at(time)) { try $0.reportEmergency("chest_pain", on: today) }
    try pair.phone.write(now: at("04T07:10")) {
        try $0.reportEmergency("chest_pain", on: today)
        try $0.saveFeel(.ill, on: today)
    }
    try pair.phone.write(now: at("04T07:11")) {
        try $0.takeBack($0.reader.openReports(), because: .mistake, today: today)
    }
    #expect(try pair.phone.reports.isEmpty)
    try pair.watch.write(now: at(time)) { try $0.saveFeel(.ill, on: today) }
    try pair.sync()
    #expect(try pair.phone.reports.map(\.what) == [.ill, .emergency("chest_pain")])
}

@Test func aMistakeNeverErasesADoctorsOK() throws {
    let pair = try Pair()
    try pair.phone.write(now: at("04T07:00")) { try $0.reportEmergency("chest_pain", on: today) }
    try pair.sync()
    let shown = try pair.watch.reports
    try pair.phone.write(now: at("04T09:00")) { try $0.takeBack(shown, because: .doctor, today: today) }
    try pair.watch.write(now: at("04T09:30")) { try $0.takeBack(shown, because: .mistake, today: today) }
    try pair.sync()

    // The other way round: a mis-tap that was corrected doesn't become a real one later.
    try pair.phone.write(now: at("04T10:00")) { try $0.reportEmergency("chest_pain", on: today) }
    try pair.phone.write(now: at("04T10:01")) {
        try $0.takeBack($0.reader.openReports(), because: .mistake, today: today)
        try $0.reportEmergency("chest_pain", on: today)
        try $0.takeBack($0.reader.openReports(), because: .doctor, today: today)
    }
    let flag = try pair.phone.read { try $0.feel(on: today)?.emergency["chest_pain"] }
    #expect(flag?.reports.map(\.cleared?.reason) == [.doctor, .mistake, .doctor])
}

@Test func aSignThatIsStillTickedIsReportedAgain() throws {
    let pair = try Pair()
    try pair.phone.check("04T07:00", ["pop"])
    try pair.sync()
    let shown = try pair.watch.check
    try pair.phone.check("04T07:10", [], shown: shown)
    try pair.watch.check("04T07:20", ["pop"], shown: shown, morning: 4)
    try pair.sync()
    #expect(try pair.phone.check.body.signs?.on == ["pop"])
}

@Test func notAskedAboutSignsIsNotNone() throws {
    let store = try TestFolder().store()
    try store.check("04T07:00", nil, morning: 1)
    #expect(try store.check.body.signs == nil)
    try store.check("04T07:01", [], shown: store.check)
    #expect(try store.check.body.signs == [:])
    try store.check("04T07:02", ["pop"], shown: store.check)
    try store.check("04T07:03", nil, shown: store.check, morning: 2)
    #expect(try store.check.body.signs?.on == ["pop"])
}

@Test func theWorkoutThatArrivesLaterBelongsToTheSameCheckIn() throws {
    let store = try TestFolder().store()
    func save(_ time: String, _ workout: RecordID?, _ during: Int, shown: Saved<PainCheck>? = nil) throws {
        try store.write(now: at(time)) {
            try $0.savePainCheck(
                issue: issue, day: today, moment: .afterSession, workout: workout, during: during, signs: [],
                shown: shown, today: today)
        }
    }
    try save("04T18:00", nil, 5)
    try save("04T18:10", Samples.other, 1, shown: store.check)
    try save("04T18:20", Samples.other, 2)
    #expect(try store.read { try $0.painChecks(issue: issue) }.count == 1)
    #expect(try store.check.body.workoutUUID == Samples.other)
    #expect(try store.check.body.during?.value == 2)

    // A second session that isn't known yet is another check-in, and keeps the first one's number.
    try save("04T20:00", nil, 0)
    try save("04T21:00", nil, 7)
    #expect(try store.read { try $0.painChecks(issue: issue) }.map(\.body.during?.value) == [2, 0, 7])
}

@Test func aSoreSpotWithASignOnIsNotAMistake() throws {
    let pair = try Pair("old phone", as: .phone)
    let knee = PainIssue(area: "knee", tissue: .joint, openedOn: today)
    let id = try pair.phone.make("04T07:00") { try $0.openIssue(knee, signs: ["pop"]) }
    try pair.watch.write(now: at("04T07:01")) { try $0.openIssue(knee, signs: ["gave_way"]) }
    let shown = try pair.phone.read { try $0.issue(id)! }
    try pair.phone.write(now: at("04T07:05")) {
        try $0.closeIssue(id, as: .mistake, shown: shown.body, today: today)
    }
    #expect(try pair.phone.read { try $0.issue(id)?.body.closed?.reason } == .mistake)

    // The other phone's sign wasn't shown.
    try pair.sync()
    #expect(try pair.phone.read { try $0.issue(id)?.body.closed } == nil)
    #expect(try pair.phone.read { try $0.issue(id)?.body.signs.on } == ["gave_way"])
    #expect(throws: StoreError.self) {
        try pair.phone.write(now: at("04T07:10")) {
            try $0.closeIssue(id, as: .mistake, shown: shown.body, today: today)
        }
    }

    // A sign in a check-in counts too.
    let now = try pair.phone.read { try $0.issue(id)! }
    try pair.phone.write(now: at("04T07:20")) {
        try $0.closeIssue(id, as: .mistake, shown: now.body, today: today)
        #expect(try $0.reader.issue(id)?.body.closed != nil)
        try $0.savePainCheck(issue: id, day: today, moment: .morning, signs: ["pop"], today: today)
        #expect(try $0.reader.issues().map(\.body.closed) == [nil])
        let checks = try $0.reader.painChecks(issue: id)
        try $0.closeIssue(id, as: .mistake, shown: now.body, checks: checks, today: today)
        #expect(try $0.reader.issues().map(\.body.closed?.reason) == [.mistake])
        try $0.reopenIssue(id)
        #expect(try $0.reader.issues().map(\.body.closed) == [nil])
    }
}

@Test func onlyThePhoneChangesASoreSpot() throws {
    let pair = try Pair()
    let id = try pair.phone.make("04T07:00") {
        try $0.openIssue(PainIssue(area: "shin", tissue: .muscle, openedOn: today), signs: [])
    }
    try pair.sync()
    try pair.phone.write(now: at("04T08:00")) {
        try $0.editIssue(id, today: today) { $0.tissue = .boneStress }
    }
    #expect(throws: StoreError.self) {
        try pair.watch.write(now: at("04T08:05")) {
            try $0.editIssue(id, today: today) { $0.note = "after stairs" }
        }
    }
    #expect(throws: StoreError.self) {
        try pair.watch.write(now: at("04T08:05")) {
            try $0.openIssue(PainIssue(area: "knee", tissue: .joint, openedOn: today), signs: [])
        }
    }
    try pair.sync()
    #expect(try pair.phone.read { try $0.issue(id)?.body.tissue } == .boneStress)
}

@Test func aNewerSignStaysDue() throws {
    let pair = try Pair()
    try pair.phone.check("04T07:00", [], morning: 1)
    let due = try pair.phone.read { try $0.painStatesDue() }
    #expect(due.map(\.issueID) == [issue])
    func save(_ due: PainStatesDue) throws {
        try pair.phone.write(now: at("04T07:02")) {
            let state = PainStateChange(fromDay: today, state: .managed, rule: "ok", engineVersion: "1")
            try $0.savePainStates([state], issue: issue, due: due)
        }
    }
    try pair.watch.check("04T07:01", ["pop"])
    try pair.sync()
    try save(due[0])
    let left = try pair.phone.read { try $0.painStatesDue() }
    #expect(left.map(\.issueID) == [issue])
    try save(left[0])
    #expect(try pair.phone.read { try $0.painStatesDue() }.isEmpty)
}

/// A visit saved with the wrong sore spot, moved to the right one, and then taken back.
@Test func correctingAVisitMarksEveryIssueItTouches() throws {
    let folder = try TestFolder()
    let store = try folder.store()
    let (shin, knee, hip) = (RecordID.new(), RecordID.new(), RecordID.new())
    func visit(_ issue: RecordID, _ result: Visit.Result = .ok, _ old: RecordID? = nil) -> Visit {
        Visit(issueID: issue, date: today, seenBy: .doctor, result: result, replacesID: old)
    }
    func clear(_ store: Store) throws {
        try store.write(now: at("04T12:00")) {
            for due in try $0.reader.painStatesDue() {
                try $0.savePainStates([], issue: due.issueID, due: due)
            }
        }
    }
    func due(_ store: Store) throws -> Set<RecordID> {
        Set(try store.read { try $0.painStatesDue() }.map(\.issueID))
    }
    let first = try store.make("04T07:00") { try $0.save(visit(shin)) }
    try clear(store)
    let second = try store.make("04T08:00") { try $0.save(visit(knee, .ok, first)) }
    #expect(try due(store) == [shin, knee])
    try clear(store)
    let third = try store.make("04T09:00") { try $0.save(visit(knee, .withdrawn, second)) }
    #expect(try due(store) == [shin, knee])
    #expect(try store.read { try $0.visits() }.map(\.id) == [first, second, third])

    // Two devices corrected the same visit. The issue of the one that lost is due as well, and the
    // order in which they arrive doesn't matter.
    _ = try store.make("04T10:00") { try $0.save(visit(hip, .noRunning, first)) }
    let records = try store.read { try $0.records() }
    let other = try folder.store("other")
    for record in records {
        try clear(other)
        try other.merge([record])
    }
    try clear(other)
    #expect(try due(other).isEmpty)
    try clear(store)
    _ = try store.make("04T11:00") { try $0.save(visit(hip, .withdrawn, first)) }
    #expect(try due(store) == [shin, knee, hip])

    #expect(throws: StoreError.self) {
        try store.write(now: at("04T12:00")) { try $0.save(visit(shin, .withdrawn)) }
    }
    #expect(throws: StoreError.self) {
        try store.write(now: at("04T12:00")) { try $0.save(visit(shin, .ok, .new())) }
    }
}

/// The user does random things on two or three devices. Their clocks are wrong, messages get lost,
/// arrive late or twice, and apps are killed. The test keeps its own list of what the user reported
/// and what they were shown when they took it back. In the end, a sign is on exactly if there is a
/// report of it that they never took back.
@Test(arguments: 0..<60) func aSignTheUserNeverTookBackIsOn(seed: Int) throws {
    struct Place: Hashable {
        let record: RecordID
        let sign: String
    }
    typealias Known = [Place: Set<Int>]
    struct Message {
        let from: Int
        let to: Int
        let record: Record
        let known: Known
    }
    var random = SeededRandom(seed)
    let folder = try TestFolder()
    let count = 2 + seed % 2
    let roles: [Store.Role] = [.phone, .watch, .phone]
    var devices = try (0..<count).map { try folder.store("device-\($0)", as: roles[$0]) }
    let skew = (0..<count).map { _ in Double.random(in: -7200...7200, using: &random) }
    // Everything goes through device 0, as with a phone.
    let links = (1..<count).flatMap { [(0, $0), ($0, 0)] }
    for (from, to) in links {
        let peer = devices[to].deviceID
        try devices[from].write(now: at("04T06:00")) { try $0.connect(to: peer, sending: Set(Kind.allCases)) }
    }

    var known = [Known](repeating: [:], count: count)
    var takenBack: Set<Int> = []
    var reported: Known = [:]
    var number = 0
    var late: [Message] = []
    let names = ["limp_walking", "pop"]
    let days = [today, day("2026-03-05")]

    func report(_ device: Int, _ record: RecordID, _ sign: String) {
        number += 1
        known[device][Place(record: record, sign: sign), default: []].insert(number)
        reported[Place(record: record, sign: sign), default: []].insert(number)
    }
    func deliver(_ message: Message, now: Date, confirmed: Bool) throws {
        let (from, to) = (devices[message.from].deviceID, devices[message.to].deviceID)
        try devices[message.to].merge([message.record], from: from, now: now)
        known[message.to].merge(message.known) { $0.union($1) }
        if confirmed {
            try devices[message.from].write(now: now) {
                try $0.confirm([Receipt(for: message.record)], from: to)
            }
        }
    }
    func messages(_ from: Int, _ to: Int) throws -> [Message] {
        let peer = devices[to].deviceID
        return try devices[from].read { try $0.unsent(to: peer) }.map { record in
            Message(
                from: from, to: to, record: record, known: known[from].filter { $0.key.record == record.id })
        }
    }
    /// Screens that are open: what they showed, and the reports behind it.
    var checks: [(shown: Saved<PainCheck>, known: Known)] = []
    var feels: [(shown: OpenReport, known: Set<Int>)] = []

    for step in 0..<100 {
        let device = Int.random(in: 0..<count, using: &random)
        let store = devices[device]
        let now = at("04T07:00").addingTimeInterval(Double(step * 60) + skew[device])
        let date = days.randomElement(using: &random)!
        let feelID = DayFeel.id(day: date)
        switch Int.random(in: 0..<10, using: &random) {
        case 0, 1, 2:
            let screen = random.chance(0.6) ? checks.randomElement(using: &random) : nil
            let ticked = Set(names.filter { _ in random.chance(0.4) })
            let date = screen?.shown.body.day ?? date
            var id: RecordID?
            try store.write(now: now) {
                id = try $0.savePainCheck(
                    issue: issue, day: date, moment: .morning, signs: ticked, shown: screen?.shown,
                    today: date)
            }
            if let screen {
                for (place, reports) in screen.known where !ticked.contains(place.sign) {
                    // Only what this device holds can be taken back on it.
                    takenBack.formUnion(reports.intersection(known[device][place] ?? []))
                }
            }
            for sign in ticked { report(device, id!, sign) }
        case 3:
            for check in try store.read({ try $0.painChecks(issue: issue) }) {
                checks.append((check, known[device].filter { $0.key.record == check.id }))
            }
            for open in try store.read({ try $0.openReports() }) {
                let sign = if case .emergency(let name) = open.what { name } else { "ill" }
                let place = Place(record: DayFeel.id(day: open.day), sign: sign)
                feels.append((open, known[device][place] ?? []))
            }
        case 4:
            try store.write(now: now) { try $0.reportEmergency("chest_pain", on: date) }
            report(device, feelID, "chest_pain")
        case 5:
            let feel = [DayFeel.Feel.fine, .ill].randomElement(using: &random)!
            try store.write(now: now) { try $0.saveFeel(feel, on: date) }
            if feel == .ill { report(device, feelID, "ill") }
        case 6:
            guard let screen = feels.randomElement(using: &random) else { continue }
            let sign = if case .emergency(let name) = screen.shown.what { name } else { "ill" }
            let place = Place(record: DayFeel.id(day: screen.shown.day), sign: sign)
            guard let here = known[device][place] else { continue }
            let reason: Report.Reason =
                random.chance(0.5) ? .mistake : screen.shown.what == .ill ? .passed : .doctor
            try store.write(now: now) { try $0.takeBack([screen.shown], because: reason, today: date) }
            takenBack.formUnion(screen.known.intersection(here))
        case 7, 8:
            let (from, to) = links.randomElement(using: &random)!
            for message in try messages(from, to) where random.chance(0.5) {
                if random.chance(0.3) { late.append(message) }
                if random.chance(0.7) { try deliver(message, now: now, confirmed: random.chance(0.6)) }
            }
            if let old = late.randomElement(using: &random) { try deliver(old, now: now, confirmed: false) }
        default:
            // The app was killed.
            devices[device] = try folder.store("device-\(device)", as: roles[device])
        }
    }

    for _ in 0..<6 {
        for (from, to) in links {
            for message in try messages(from, to) {
                try deliver(message, now: at("04T12:00"), confirmed: true)
            }
        }
    }
    for (from, to) in links { #expect(try messages(from, to).isEmpty) }

    let expected = Set(reported.filter { !$0.value.subtracting(takenBack).isEmpty }.keys)
    #expect(number > 10)
    for device in devices {
        #expect(try device.export() == devices[0].export())
        var on: Set<Place> = []
        for check in try device.read({ try $0.painChecks(issue: issue) }) {
            for sign in check.body.signs?.on ?? [] { on.insert(Place(record: check.id, sign: sign)) }
        }
        for open in try device.read({ try $0.openReports() }) {
            let sign = if case .emergency(let name) = open.what { name } else { "ill" }
            on.insert(Place(record: DayFeel.id(day: open.day), sign: sign))
        }
        #expect(on == expected)
    }
}
