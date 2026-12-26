import Core
import Foundation
import Store
import Testing

@testable import AppLogic

// A StrongLifts file. Everything in it is invented.

private let example = try! Data(
    contentsOf: URL(filePath: #filePath).appending(path: "../../../../../vectors/stronglifts.csv")
        .standardized)

private func file(_ text: String) throws -> StrongLiftsFile {
    try StrongLiftsFile(Data(text.utf8), today: today)
}

private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
}

extension Phone {
    fileprivate func draft(_ data: Data = example, at time: Date = now) throws -> LiftImportDraft {
        let file = try StrongLiftsFile(data, today: today)
        var draft = try store.read { try LiftImportDraft(file, $0, now: time, in: zone) }
        for name in draft.names where name.choice == nil {
            draft.make(
                SavedExercise(name: name.text, equipment: .machine, mainMuscles: [.quads]), for: name.id)
        }
        for (index, offer) in draft.offers.enumerated() {
            for (place, slot) in offer.slots.enumerated() where slot.asksAboutTop {
                draft.offers[index].slots[place].hasTop = false
            }
        }
        return draft
    }
    fileprivate func add(_ draft: LiftImportDraft, at time: Date = now) throws {
        try store.write(now: time) { try $0.save(draft, tz: zone.identifier) }
    }
    fileprivate var lifts: [LiftSession] {
        get throws { try store.read { reader in try reader.lifts().compactMap { try reader.lift($0.id) } } }
    }
    fileprivate func undo(at time: Date = now) throws {
        let batch = try #require(try store.read { try $0.liftImports() }.first)
        try store.write(now: time) { try $0.undo(batch) }
    }
}

@Test func everythingThatCannotBeReadIsCounted() throws {
    let file = try StrongLiftsFile(example, today: today)
    #expect(file.unit == .kg && file.lifts.map(\.name) == ["Example A", "Example B", "Example A"])
    let first = file.lifts[0]
    #expect(first.exercises.map(\.name) == ["Squat", "Bench Press", "Squat"])
    #expect(first.exercises.map(\.sets.count) == [6, 3, 1] && first.note == "Slow, and \"easy\"")
    #expect((first.start, first.end) == (1_080, 1_125) && file.lifts[1].start == nil)
    // The three reps of the third set are just that. Nothing says that it was a miss.
    #expect(first.exercises[1].sets.map(\.reps) == [5, 5, 3])
    #expect(file.lifts[1].exercises[2].isSeconds && file.lifts[1].exercises[2].sets.map(\.reps) == [45, 60])

    // A bad date, a date to come, a row without a set, a set of no reps, and "five".
    #expect(file.unread == [.date: 1, .future: 1, .noSets: 1, .zeroReps: 1, .set: 1])
    #expect(file.unreadLines == [8, 10, 13] && file.unknownColumns == ["Mood"])
    // Only the exercise says whether no weight can be right: for a dip, and not for a bench press.
    #expect(try Phone().draft().unread[.weight] == 1)
}

@Test func aFileThatIsNotClearIsRefusedWhole() throws {
    #expect(throws: StrongLiftsFile.Refusal.empty) { try file("") }
    #expect(throws: StrongLiftsFile.Refusal.missing(["the exercise", "the reps of each set"])) {
        try file("Date (yyyy/mm/dd),Workout\n2026/03/02,1")
    }
    for units in ["(LB),Set 2 (Reps),Set 2 (KG)", "(Stone)"] {
        #expect(throws: StrongLiftsFile.Refusal.unclearUnit) {
            try file("Date,Exercise,Set 1 (Reps),Set 1 \(units)\n2026/03/02,Squat,5,60,5,60")
        }
    }
    let tabs = try file("\u{FEFF}Date\tExercise\tSet 1 (Reps)\tSet 1 (LB)\r\n2026/03/02\tSquat\t5\t132,5\r\n")
    #expect(tabs.unit == .lb && tabs.lifts[0].exercises[0].sets[0].milli == 132_500)
}

@Test func importingTwiceMakesNoDoublesAndUndoTakesOnlyItsOwn() throws {
    let phone = try Phone()
    let empty = try phone.draft()
    #expect(empty.count(.new) == 3 && empty.names.map(\.text).contains("Sled Pull"))
    try phone.add(empty)
    #expect(try phone.lifts.map(\.doneSets) == [10, 6, 5])
    #expect(try phone.lifts.map(\.isTimeUnknown) == [false, true, false])
    // What the file is recognized by later on, so it can never change.
    #expect(try phone.lifts.first?.imported?.key == "2026-03-02 1")

    let export = try phone.store.export()
    let again = try phone.draft(at: now.addingTimeInterval(60))
    #expect(again.count(.here) == 3 && again.lifts.isEmpty && again.names.isEmpty && again.offers.isEmpty)
    try phone.add(again, at: now.addingTimeInterval(60))
    #expect(try phone.store.export() == export)

    // A later file has one more and a corrected one, which the user can take back.
    let before = try phone.lifts
    let text = String(decoding: example, as: UTF8.self)
        .replacing("5,30,,5,30,,0,30", with: "5,30,,5,30,,5,30").replacing(
            "2026/03/32,3", with: "2026/03/09,4")
    let later = try phone.draft(Data(text.utf8), at: now.addingTimeInterval(120))
    #expect((later.count(.here), later.count(.changed), later.count(.new)) == (2, 1, 1))
    try phone.add(later, at: now.addingTimeInterval(120))
    #expect(try phone.lifts.map(\.doneSets) == [10, 7, 5, 3])
    try phone.undo(at: now.addingTimeInterval(180))
    #expect(try phone.lifts.map(\.exercises) == before.map(\.exercises))

    // What the user has corrected here is never replaced.
    try phone.store.write(now: now.addingTimeInterval(240)) {
        try $0.logSet(before[1].exercises[0].sets[0].id, in: before[1].id, reps: 4, weight: .kg(30))
    }
    let corrected = try phone.draft(Data(text.utf8), at: now.addingTimeInterval(300))
    #expect((corrected.count(.edited), corrected.count(.changed), corrected.count(.new)) == (1, 0, 1))
}

@Test func anImportThatFailsHalfwayLeavesNothing() throws {
    let phone = try Phone()
    let export = try phone.store.export()
    let draft = try phone.draft()
    #expect(throws: CocoaError.self) {
        try phone.store.write(now: now) {
            try $0.save(draft, tz: zone.identifier)
            throw CocoaError(.userCancelled)
        }
    }
    #expect(try phone.store.export() == export)
    // Nor does looking at the weights that it would start with.
    #expect(try !phone.store.starts(after: draft, now: now, tz: zone.identifier).isEmpty)
    #expect(try phone.store.export() == export)
}

@Test func aLiftInHealthAndInTheFileCountsOnce() async throws {
    func health(_ day: Int, _ hour: Int) -> HealthWorkout {
        HealthWorkout(
            id: UUID(), kind: .lift, start: at(day, hour, 1), end: at(day, hour, 44), timeZone: zone,
            source: "com.example.other", km: nil)
    }
    // One by its time, one by its day, and one of the same day as the first that isn't in the file.
    let all = [health(2, 18), health(2, 7), health(4, 6)]
    func check(_ phone: Phone, _ order: String) throws {
        let lifts = try phone.known().history.lifts
        #expect(lifts.count == 4, "\(order)")
        let links = try phone.store.read { try $0.all(Store::Workout.self) }
            .filter { $0.body.liftSessionID != nil }.map { UUID(uuidString: $0.id.text) }
        #expect(Set(links) == [all[0].id, all[2].id], "\(order)")
    }
    let (first, second) = (try Phone(), try Phone())
    try await first.read(FakeHealth(all))
    try first.add(first.draft())
    try check(first, "Health first")
    try second.add(second.draft())
    try await second.read(FakeHealth(all))
    try check(second, "the file first")

    try second.undo()
    #expect(try second.known().history.lifts.count == 3)
    #expect(
        try second.store.read { try $0.all(Store::Workout.self) }.allSatisfy { $0.body.liftSessionID == nil })
}

@Test func aLiftThatTheUserLoggedHereIsLeftOut() throws {
    let phone = try Phone()
    let start = at(2, 18, 5)
    try phone.store.write(now: start) { writer in
        try writer.startWithTwoWorkouts(Lifting(writer.reader), unit: .kg)
    }
    var pick = try phone.known(at: start).decide(choosing: Core::Choice(.lift))
    pick.limits.lift = .normal
    let next = try #require(
        try phone.store.read { try $0.nextLift(Lifting($0), for: pick, wishes: nil, now: start) })
    try phone.store.write(now: start) { writer in
        var lift = try writer.startLift(
            next.plan, from: next.book, gym: next.gymID, day: Day(LocalDate("2026-03-02")!),
            tz: zone.identifier)
        lift = try writer.logSet(lift.exercises[0].sets[0].id, in: lift.id, reps: 5, weight: .kg(60))
        _ = try writer.finishLift(lift.id)
    }
    try phone.store.write(now: start.addingTimeInterval(1_200)) { writer in
        let lift = try #require(try writer.reader.lifts().first)
        try writer.editLift(lift.id, endedAt: start.addingTimeInterval(1_200))
    }
    let draft = try phone.draft()
    #expect(draft.count(.logged) == 1 && draft.count(.new) == 2)
    try phone.add(draft)
    #expect(try phone.lifts.count == 3)
}

@Test func theNextWeightsAreTheLastOnesUntilTheUserSaysOtherwise() throws {
    let phone = try Phone()
    var draft = try phone.draft()
    #expect(draft.offers.map(\.name) == ["Example A", "Example B"])
    let top = try #require(draft.offers[0].slots.first)
    #expect(top.asksAboutTop)
    draft.offers[0].slots[0].hasTop = true
    #expect(draft.slot(draft.offers[0].slots[0]).scheme == .topAndBackoff(backoffs: 2, reps: RepTarget(5)))

    let starts = try phone.store.starts(after: draft, now: now, tz: zone.identifier)
    let bench = try #require(starts.first { $0.exerciseID == KnownExercise.number(20).id })
    #expect(starts.first?.weight == .kg(70) && bench.weight == .kg(42.5))
    draft.weights[bench.id] = .kg(45)
    try phone.add(draft)
    let lifting = try phone.store.read { try Lifting($0) }
    #expect(lifting.workouts.map(\.name) == ["Example A", "Example B"])
    let weights = try lifting.workouts[0].workout.slots.prefix(2).map { slot in
        try phone.store.read { try $0.weight(of: #require(RecordID(slot.trackID))) }
    }
    #expect(weights == [Weight.kg(70), .kg(45)])
}
