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
        try $0.takeBack($0.reader.openReports(), because: .mistake, undoMinutes: 10, today: today)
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
    try pair.phone.write(now: at("04T09:00")) {
        try $0.takeBack(shown, because: .doctor, undoMinutes: 10, today: today)
    }
    try pair.watch.write(now: at("04T07:05")) {
        try $0.takeBack(shown, because: .mistake, undoMinutes: 10, today: today)
    }
    try pair.sync()

    // The other way round: a mis-tap that was corrected doesn't become a real one later.
    try pair.phone.write(now: at("04T10:00")) { try $0.reportEmergency("chest_pain", on: today) }
    try pair.phone.write(now: at("04T10:01")) {
        try $0.takeBack($0.reader.openReports(), because: .mistake, undoMinutes: 10, today: today)
        try $0.reportEmergency("chest_pain", on: today)
        try $0.takeBack($0.reader.openReports(), because: .doctor, undoMinutes: 10, today: today)
    }
    let flag = try pair.phone.read { try $0.feel(on: today)?.emergency["chest_pain"] }
    #expect(flag?.reports.map(\.cleared?.reason) == [.doctor, .mistake, .doctor])
}

/// The signs stay on, so a version of the app that doesn't know the answer allows no training.
@Test func onlyEasyForNowCoversWhatWasShownAndStaysInSyncAndExport() throws {
    let pair = try Pair()
    try pair.phone.write(now: at("04T07:00")) { try $0.reportEmergency("chest_pain", on: today) }
    try pair.phone.write(now: at("04T09:00")) {
        try $0.allowOnlyEasy(after: $0.reader.openReports(), today: today)
    }
    try pair.sync()
    let covered = try #require(try pair.phone.reports.first?.flag.reports.first?.key)
    let copy = try pair.folder.store("copy")
    _ = try copy.importFile(pair.phone.export())
    for store in [pair.phone, pair.watch, copy] {
        #expect(try store.read { try $0.easyOnlyDays() } == [covered: today])
        #expect(try store.reports.map(\.what) == [.emergency("chest_pain")])
    }

    // One that comes later isn't covered, whoever reports it.
    try pair.watch.write(now: at("04T10:00")) { try $0.reportEmergency("chest_pain", on: today) }
    try pair.sync()
    #expect(try pair.phone.reports[0].flag.open.count == 2)
    #expect(try pair.phone.read { try $0.easyOnlyDays() }.count == 1)
    // A doctor who allows everything ends both.
    try pair.phone.write(now: at("04T11:00")) {
        try $0.takeBack($0.reader.openReports(), because: .doctor, undoMinutes: 0, today: today)
    }
    #expect(try pair.phone.reports.isEmpty)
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

extension Store {
    fileprivate func knee(_ time: String = "04T06:00", signs: Set<String> = []) throws -> RecordID {
        try make(time) {
            try $0.openIssue(PainIssue(area: "knee", tissue: .joint, openedOn: today), signs: signs)
        }
    }
    fileprivate func morning(
        _ time: String, _ issue: RecordID, _ signs: Set<String>?, level: Int? = nil
    ) throws {
        try write(now: at(time)) {
            try $0.savePainCheck(
                issue: issue, day: today, moment: .morning, thisMorning: level, signs: signs, today: today)
        }
    }
    fileprivate func spot(_ id: RecordID) throws -> PainIssue? {
        try read { try $0.issue(id)?.body }
    }
    /// Closes it from a screen that shows all there is here.
    fileprivate func close(_ time: String, _ id: RecordID) throws {
        try close(time, id, spot(id)!, read { try $0.painChecks(issue: id) })
    }
    fileprivate func close(
        _ time: String, _ id: RecordID, _ shown: PainIssue, _ checks: [Saved<PainCheck>]
    ) throws {
        try write(now: at(time)) {
            try $0.closeIssue(id, shown: shown, checks: checks, today: today)
        }
    }
}

@Test func aSoreSpotWithASignOnIsNotAMistake() throws {
    let pair = try Pair("old phone", as: .phone)
    let id = try pair.phone.knee(signs: ["pop"])
    _ = try pair.watch.knee(signs: ["gave_way"])
    let shown = try pair.phone.spot(id)!
    try pair.phone.close("04T07:05", id)
    #expect(try pair.phone.spot(id)?.closedOn == today)

    // The other phone's sign wasn't shown.
    try pair.sync()
    #expect(try pair.phone.spot(id)?.closedOn == nil)
    #expect(try pair.phone.spot(id)?.signs.on == ["gave_way"])
    #expect(throws: StoreError.self) { try pair.phone.close("04T07:10", id, shown, []) }

    // A sign in a check-in counts too.
    try pair.phone.morning("04T07:20", id, ["pop"])
    let now = try pair.phone.spot(id)!
    #expect(throws: StoreError.self) { try pair.phone.close("04T07:21", id, now, []) }
    try pair.phone.close("04T07:22", id)
    #expect(try pair.phone.spot(id)?.closedOn == today)
    try pair.phone.morning("04T07:23", id, ["pop"])
    #expect(try pair.phone.read { try $0.issues() }.map(\.body.closedOn) == [nil])
}

@Test func painTheUserDidNotSeeKeepsASoreSpotOpen() throws {
    let pair = try Pair()
    let id = try pair.phone.knee()
    try pair.sync()
    try pair.watch.morning("04T07:00", id, [], level: 1)
    let (unseen, checks) = (try pair.phone.spot(id)!, try pair.phone.read { try $0.painChecks(issue: id) })
    try pair.phone.close("04T07:05", id)
    try pair.sync()
    #expect(try pair.phone.spot(id)?.closedOn == nil)
    #expect(throws: StoreError.self) { try pair.phone.close("04T07:10", id, unseen, checks) }

    // Now it was shown. A higher number that comes later opens it again.
    try pair.phone.close("04T07:11", id)
    try pair.sync()
    #expect(try pair.watch.spot(id)?.closedOn == today)
    try pair.watch.morning("04T07:12", id, nil, level: 9)
    #expect(try pair.watch.spot(id)?.closedOn == nil)
}

/// The watch's sign opened it again and the user went on with it. Taking that sign back is no closing.
@Test func correctingASignDoesNotCloseASpotInUse() throws {
    let pair = try Pair()
    let id = try pair.phone.knee()
    try pair.sync()
    try pair.phone.close("04T07:00", id)
    try pair.watch.morning("04T07:01", id, ["pop"], level: 2)
    try pair.sync()
    let shown = try pair.phone.read { try $0.painChecks(issue: id)[0] }
    try pair.phone.write(now: at("04T07:05")) {
        try $0.savePainCheck(
            issue: id, day: today, moment: .morning, signs: [], shown: shown, today: today)
    }
    #expect(try pair.phone.spot(id)?.closedOn == nil)
}

@Test func closingAgainNeedsEverySignToBeShown() throws {
    let phone = try TestFolder().store()
    let id = try phone.knee()
    try phone.morning("04T07:00", id, ["pop"])
    try phone.close("04T07:01", id)
    try phone.write(now: at("04T07:02")) { try $0.reopenIssue(id) }
    let shown = try phone.spot(id)!
    #expect(throws: StoreError.self) { try phone.close("04T07:03", id, shown, []) }
    #expect(try phone.spot(id)?.closedOn == nil)
}

/// One phone opens it again, and the other changes something else later without knowing that.
@Test func anotherChangeDoesNotUndoAReopening() throws {
    let pair = try Pair("old phone", as: .phone)
    let id = try pair.phone.knee(signs: ["pop"])
    try pair.phone.close("04T07:00", id)
    try pair.sync()
    try pair.phone.write(now: at("04T07:10")) { try $0.reopenIssue(id) }
    try pair.watch.write(now: at("04T07:20")) { try $0.editIssue(id, today: today) { $0.note = "stairs" } }
    try pair.sync()
    for phone in [pair.phone, pair.watch] {
        #expect(try phone.spot(id)?.signs.on == ["pop"])
        #expect(try phone.spot(id)?.note == "stairs")
    }
}

@Test func reopeningBringsBackWhatClosingTook() throws {
    let pair = try Pair()
    let id = try pair.phone.knee(signs: ["pop", "limp_walking"])
    try pair.phone.write(now: at("04T06:30")) {
        let shown = try $0.reader.issue(id)!.body
        try $0.editIssue(id, signs: (["pop"], shown), today: today) { _ in }
    }
    try pair.phone.morning("04T07:00", id, ["gave_way"])
    func check() throws -> Saved<PainCheck> { try pair.watch.read { try $0.painChecks(issue: id)[0] } }
    for time in ["04T08", "04T09"] {
        try pair.phone.close("\(time):00", id)
        try pair.sync()
        #expect(try pair.watch.spot(id)?.signs.on == [])
        #expect(try check().body.signs?.on == [])
        try pair.phone.write(now: at("\(time):10")) { try $0.reopenIssue(id) }
        try pair.sync()
        // Not the sign that the user had taken back before.
        #expect(try pair.watch.spot(id)?.signs.on == ["pop"])
        #expect(try check().body.signs?.on == ["gave_way"])
    }

    // What the user says about the sign itself stays, whatever happens to the issue.
    let shown = try check()
    try pair.watch.write(now: at("04T10:00")) {
        try $0.savePainCheck(
            issue: id, day: today, moment: .morning, signs: [], shown: shown, today: today)
    }
    try pair.phone.close("04T10:01", id)
    try pair.phone.write(now: at("04T10:02")) { try $0.reopenIssue(id) }
    try pair.sync()
    #expect(try check().body.signs?.on == [])
}

@Test func anEmergencyIsAMistakeOnlyForAFewMinutes() throws {
    let store = try TestFolder().store()
    try store.write(now: at("04T07:00")) { try $0.reportEmergency("chest_pain", on: today) }
    let shown = try store.reports
    func takeBack(_ time: String, _ reason: Report.Reason) throws {
        try store.write(now: at(time)) {
            try $0.takeBack(shown, because: reason, undoMinutes: 10, today: today)
        }
    }
    #expect(throws: StoreError.self) { try takeBack("04T07:11", .mistake) }
    #expect(try store.reports == shown)
    try takeBack("04T12:00", .doctor)
    #expect(try store.reports.isEmpty)

    try store.write(now: at("04T13:00")) { try $0.reportEmergency("chest_pain", on: today) }
    try store.write(now: at("04T13:10")) {
        try $0.takeBack($0.reader.openReports(), because: .mistake, undoMinutes: 10, today: today)
    }
    #expect(try store.reports.isEmpty)
}

/// A new phone that only has the watch's check-ins doesn't know the sore spot.
@Test func aCheckInWithoutItsSoreSpotStaysDue() throws {
    let pair = try Pair()
    let id = try pair.phone.knee()
    try pair.sync()
    try pair.watch.morning("04T07:00", id, ["pop"])
    let new = try TestFolder().store("new phone")
    let state = PainStateChange(fromDay: today, state: .managed, rule: "ok", engineVersion: "1")
    let records = try pair.watch.read { try $0.records() }
    try new.merge(records.filter { $0.kind == .painCheck })
    let due = try new.read { try $0.painStatesDue() }
    #expect(throws: StoreError.self) {
        try new.write(now: at("04T07:05")) { try $0.savePainStates([state], due: due[0]) }
    }
    #expect(try new.read { try $0.painStatesDue() } == due)
    #expect(try new.read { try $0.pickToOffer(on: today) } == nil)

    // The watch sends the sore spot too.
    try new.merge(records)
    try new.write(now: at("04T07:06")) {
        try $0.savePainStates([state], due: $0.reader.painStatesDue()[0])
        #expect(try $0.reader.painStatesDue().isEmpty)
        try $0.markPainStatesDue()
        #expect(try $0.reader.painStatesDue().map(\.issueID) == [id])
    }
}

/// Two sessions on two devices, neither in Health yet.
@Test func sessionsOnTwoDevicesAreTwoCheckIns() throws {
    let pair = try Pair()
    for (store, time, level) in [(pair.watch, "04T07:00", 6), (pair.phone, "04T18:00", 1)] {
        try store.write(now: at(time)) {
            try $0.savePainCheck(
                issue: issue, day: today, moment: .afterSession, during: level, signs: [], today: today)
        }
    }
    try pair.sync()
    #expect(try pair.phone.read { try $0.painChecks(issue: issue) }.map(\.body.during?.value) == [6, 1])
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
    #expect(try pair.phone.spot(id)?.tissue == .boneStress)
}

@Test func aNewerSignStaysDue() throws {
    let pair = try Pair()
    let id = try pair.phone.knee()
    try pair.sync()
    let due = try pair.phone.read { try $0.painStatesDue() }
    #expect(due.map(\.issueID) == [id])
    func save(_ due: PainStatesDue) throws {
        try pair.phone.write(now: at("04T07:02")) {
            let state = PainStateChange(fromDay: today, state: .managed, rule: "ok", engineVersion: "1")
            try $0.savePainStates([state], due: due)
        }
    }
    try pair.watch.morning("04T07:01", id, ["pop"])
    try pair.sync()
    try save(due[0])
    let left = try pair.phone.read { try $0.painStatesDue() }
    #expect(left.map(\.issueID) == [id])
    try save(left[0])
    #expect(try pair.phone.read { try $0.painStatesDue() }.isEmpty)
}

/// A visit saved with the wrong sore spot, moved to the right one, and then taken back.
@Test func correctingAVisitMarksEveryIssueItTouches() throws {
    let folder = try TestFolder()
    let store = try folder.store()
    func open(_ area: String) throws -> RecordID {
        try store.make("04T06:00") {
            try $0.openIssue(PainIssue(area: area, tissue: .joint, openedOn: today), signs: [])
        }
    }
    let (shin, knee, hip) = (try open("shin"), try open("knee"), try open("hip"))
    func visit(_ issue: RecordID, _ result: Visit.Result = .ok, _ old: RecordID? = nil) -> Visit {
        Visit(issueID: issue, date: today, seenBy: .doctor, result: result, replacesID: old)
    }
    func clear(_ store: Store) throws {
        try store.write(now: at("04T12:00")) {
            for due in try $0.reader.painStatesDue() {
                try? $0.savePainStates([], due: due)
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
    let other = try folder.store("other")
    for record in try store.read({ try $0.records() }).reversed() { try other.merge([record]) }
    #expect(try due(other) == [shin, knee, hip])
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
