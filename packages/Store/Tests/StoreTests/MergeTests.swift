import Foundation
import Testing

@testable import Store

private let today = day("2026-03-04")

/// A phone and a watch that share nothing yet.
private struct Pair {
    let folder: TestFolder
    let phone: Store
    let watch: Store

    init() throws {
        folder = try TestFolder()
        phone = try folder.store("phone")
        watch = try folder.store("watch")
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
    func check() throws -> PainCheck { try pair.phone.read { try $0.painChecks(issue: issue) }[0].body }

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
    #expect(try check().during?.value == 2)  // Not asked on the phone, which is not 0.
    #expect(try check().thisMorning?.value == 1)
    #expect(try check().signs.on == ["limp_walking"])
    #expect(try pair.phone.read { try $0.painStatesDue() } == [issue])

    // The user sees the sign on the phone and takes it off. The watch reported a new one meanwhile.
    let shown = try check()
    try pair.watch.write(now: at("04T07:20")) {
        try $0.savePainCheck(
            issue: issue, day: today, moment: .morning, during: 2, thisMorning: 1,
            signs: ["limp_walking", "pop"], shown: shown, today: today)
    }
    try pair.phone.write(now: at("04T07:30")) {
        try $0.savePainCheck(
            issue: issue, day: today, moment: .morning, during: 2, thisMorning: 1, signs: [], shown: shown,
            today: today)
    }
    try pair.sync()
    #expect(try check().signs.on == ["pop"])
}

@Test func aSignReportedAgainUnseenSurvivesItsRemoval() throws {
    let pair = try Pair()
    func save(_ store: Store, _ time: String, _ signs: Set<String>, shown: PainCheck?) throws {
        try store.write(now: at(time)) {
            try $0.savePainCheck(
                issue: Samples.issue, day: today, moment: .morning, signs: signs, shown: shown, today: today)
        }
    }
    func check() throws -> PainCheck {
        try pair.phone.read { try $0.painChecks(issue: Samples.issue) }[0].body
    }
    try save(pair.phone, "04T07:00", ["numb"], shown: nil)
    let shown = try check()
    try save(pair.watch, "04T07:59", ["numb"], shown: nil)
    try save(pair.phone, "04T08:00", [], shown: shown)
    #expect(try check().signs.on.isEmpty)
    try pair.sync()
    #expect(try check().signs.on == ["numb"])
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
        try $0.takeBack(open, because: .passed, today: day("2026-03-06"))
    }
    try pair.sync()
    #expect(try pair.watch.read { try $0.openReports() }.isEmpty)
    #expect(try pair.watch.read { try $0.feel(on: today)?.ill?.cleared?.on } == day("2026-03-06"))
}

@Test func clearingAnEmergencyCoversOnlyWhatWasShown() throws {
    let pair = try Pair()
    try pair.phone.write(now: at("04T07:00")) { try $0.reportEmergency("chest_pain", on: today) }
    let shown = try pair.phone.read { try $0.openReports() }
    try pair.watch.write(now: at("04T07:50")) { try $0.reportEmergency("chest_pain", on: today) }
    #expect(throws: StoreError.self) {
        try pair.phone.write(now: at("04T08:00")) { try $0.takeBack(shown, because: .passed, today: today) }
    }
    try pair.phone.write(now: at("04T08:00")) { try $0.takeBack(shown, because: .doctor, today: today) }
    #expect(try pair.phone.read { try $0.openReports() }.isEmpty)
    try pair.sync()
    #expect(try pair.phone.read { try $0.openReports() }.map(\.what) == [.emergency("chest_pain")])
}

@Test func theSameSoreSpotOpenedTwiceIsOneIssue() throws {
    let pair = try Pair()
    let knee = PainIssue(area: "knee", side: .left, tissue: .joint, openedOn: today)
    var tendon = knee
    tendon.tissue = .tendon
    let id = try pair.watch.make("04T07:00") { try $0.openIssue(knee, signs: ["gave_way"]) }
    #expect(try pair.phone.make("04T07:10") { try $0.openIssue(tendon, signs: []) } == id)
    try pair.sync()
    let issues = try pair.phone.read { try $0.all(PainIssue.self) }
    #expect(issues.count == 1)
    #expect(issues[0].body.tissue == .tendon)
    #expect(issues[0].body.signs.on == ["gave_way"])

    // Its area was wrong. A real knee issue on the same day is then another issue.
    let second = try pair.phone.make("04T08:00") { writer in
        try writer.editIssue(id, today: today) { $0.area = "calf" }
        return try writer.openIssue(knee, signs: [])
    }
    #expect(second != id)
    #expect(try pair.phone.read { try $0.all(PainIssue.self) }.count == 2)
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
    #expect(try pair.phone.read { try $0.visits(issue: Samples.issue) }.map(\.body.result) == [.okWithLimits])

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

@Test func thePickThatCounts() throws {
    let pair = try Pair()
    func pick(_ kind: SessionKind, night: Bool, input: String?) -> Pick {
        Pick(
            day: today, kind: kind, output: .null, inputs: .null, inputsHash: "", engineVersion: "1",
            configVersion: 1, madeOn: .phone, hasLastNight: night, lastInputAt: input.map(moment))
    }
    func current() throws -> SessionKind? {
        try pair.sync()
        return try pair.phone.read { try $0.currentPick(on: today)?.body.kind }
    }
    #expect(try current() == nil)

    // Last night's data beats a newer pick without it.
    let run = try pair.watch.make("04T06:30") { try $0.save(pick(.runQuality, night: true, input: nil)) }
    try pair.phone.write(now: at("04T07:00")) { try $0.save(pick(.runEasy, night: false, input: nil)) }
    #expect(try current() == .runQuality)

    // But not one that knows of a check-in the other never saw.
    let rest = try pair.phone.make("04T08:00") {
        try $0.save(pick(.rest, night: false, input: "04T07:59"))
    }
    #expect(try current() == .rest)

    // Once started, it is fixed. If both were started, the first counts.
    try pair.watch.write(now: at("04T08:10")) { try $0.start(pick: run) }
    try pair.phone.write(now: at("04T08:20")) {
        try $0.start(pick: rest)
        try $0.save(pick(.walk, night: true, input: "04T08:15"))
    }
    #expect(try current() == .runQuality)
    #expect(try pair.phone.read { try $0.wasStarted(pick: run) })
}

/// Two devices with clocks that disagree do random things and only sometimes hear from each other.
/// Whatever order the records arrive in, and however often, everyone ends with the same bytes.
@Test(arguments: 0..<25) func anyOrderGivesOneResult(seed: Int) throws {
    var random = SeededRandom(seed)
    let folder = try TestFolder()
    let devices = [try folder.store("phone"), try folder.store("watch")]
    let days = ["2026-03-02", "2026-03-03"].map(day)
    let signs = ["limp_walking", "numb", "pop"]
    var log: [Record] = []
    var stale: [PainCheck] = []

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
        let issues = try store.read { try $0.all(PainIssue.self) }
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
                    writer.reader.openReports().filter { _ in flip }, because: .mistake, today: date)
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
                let day = shown?.day ?? date
                let moment = shown?.moment ?? (flip ? .morning : .afterSession)
                let id = try writer.savePainCheck(
                    issue: Samples.issue, day: day, moment: moment, during: flip ? level : nil,
                    thisMorning: flip ? nil : level, signs: chosen, shown: shown, today: day)
                if let saved = try writer.reader.find(PainCheck.self, id) { stale.append(saved.body) }
            case 8:
                try writer.save(
                    Answer(
                        day: date, question: flip ? "trained_legs" : "was_race", value: .number(Double(level))
                    ))
                try writer.save(UserOverride(day: date, kind: .easier, from: .number(Double(level))))
            case 9:
                try writer.save(
                    Pick(
                        day: date, kind: .rest, output: .number(Double(level)), inputs: .null, inputsHash: "",
                        engineVersion: "1", configVersion: 1, madeOn: .phone, hasLastNight: flip,
                        lastInputAt: writer.reader.lastInputAt()))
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
