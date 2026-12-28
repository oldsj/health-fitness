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
    func draft(_ data: Data = example, at time: Date = now) throws -> LiftImportDraft {
        let file = try StrongLiftsFile(data, today: today)
        var draft = try store.read { try LiftImportDraft(file, $0, now: time, in: zone) }
        for (index, offer) in draft.offers.enumerated() {
            for (place, slot) in offer.slots.enumerated() where slot.asksAboutTop {
                draft.offers[index].slots[place].hasTop = false
            }
        }
        return draft
    }
    func add(_ draft: LiftImportDraft, at time: Date = now) throws {
        try store.write(now: time) { try $0.save(draft, tz: zone.identifier) }
    }
    fileprivate var lifts: [LiftSession] {
        get throws { try store.read { reader in try reader.lifts().compactMap { try reader.lift($0.id) } } }
    }
    /// A lift of 20 minutes that the user logged in this app, with one set. `isAdded`: one more than planned.
    func logHere(at start: Date, isAdded: Bool = false) throws {
        try store.write(now: start) { writer in
            guard try writer.reader.workouts().isEmpty else { return }
            try writer.startWithTwoWorkouts(Lifting(writer.reader), unit: .kg)
        }
        var pick = try known(at: start).decide(choosing: Core::Choice(.lift))
        pick.limits.lift = .normal
        let next = try #require(
            try store.read { try $0.nextLift(Lifting($0), for: pick, wishes: nil, now: start) })
        var id: RecordID?
        try store.write(now: start) { writer in
            var lift = try writer.startLift(
                next.plan, from: next.book, gym: next.gymID, day: Day(LocalMoment(start, in: zone)!.day),
                tz: zone.identifier)
            if isAdded { lift = try writer.addSet(to: lift.exercises[0].id, in: lift.id) }
            let sets = lift.exercises[0].sets
            lift = try writer.logSet(
                sets[isAdded ? sets.count - 1 : 0].id, in: lift.id, reps: 5, weight: .kg(60))
            #expect(lift.doneSets == (isAdded ? 0 : 1))
            id = try writer.finishLift(lift.id).id
        }
        let end = start.addingTimeInterval(1_200)
        try store.write(now: end) { try $0.editLift(#require(id), endedAt: end) }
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

    // A bad date, a date to come, a row without a set, a set of no reps, "five", a comma too many, and a time
    // in words that three rows of one lift have.
    #expect(
        file.unread == [.date: 1, .future: 1, .noSets: 1, .zeroReps: 1, .set: 1, .row: 1, .time: 1])
    #expect(file.unreadLines == [5, 8, 10, 13, 14] && file.unknownColumns == ["Mood"])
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
    // The rest of the file would be one long name.
    #expect(throws: StrongLiftsFile.Refusal.openQuote(line: 3)) {
        try file("Date,Exercise,Set 1 (Reps),Set 1 (KG)\n2026/03/02,Squat,5,60\n2026/03/04,\"Squat,5,60\n")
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
    #expect(try phone.lifts.allSatisfy { $0.rests.isEmpty }, "The file has no rest times")

    let export = try phone.store.export()
    let again = try phone.draft(at: now.addingTimeInterval(60))
    #expect(again.count(.here) == 3 && again.lifts.isEmpty && again.names.isEmpty && again.offers.isEmpty)
    let inPounds = Data(String(decoding: example, as: UTF8.self).replacing("KG)", with: "LB)").utf8)
    #expect(try phone.draft(inPounds, at: now.addingTimeInterval(60)).count(.changed) == 3)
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

@Test(arguments: [false, true])
func aLiftThatTheUserLoggedHereIsLeftOut(isAdded: Bool) throws {
    let phone = try Phone()
    let start = at(2, 18, 5)
    try phone.logHere(at: start, isAdded: isAdded)
    let draft = try phone.draft()
    #expect(draft.count(.logged) == 1 && draft.count(.new) == 2 && draft.twins.isEmpty)
    // At another time that day nothing is chosen for the user, and it waits for them.
    let away = TimeZone(secondsFromGMT: zone.secondsFromGMT(for: start) + 9 * 3_600)!
    var other = try phone.store.read { try LiftImportDraft(draft.file, $0, now: now, in: away) }
    #expect(other.twins.map(\.answer) == [nil])
    other.answer(.same(other.twins[0].others[0].id), for: other.twins[0].id)
    #expect(other.count(.logged) == 1)
    other.answer(.another, for: other.twins[0].id)
    #expect(other.count(.new) == 3)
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

// MARK: The same lift again

/// A file with one squat in each lift.
private func log(_ lifts: [(day: Int, number: Int, start: String, sets: String)]) -> Data {
    let rows = lifts.map { "2026/03/0\($0.day),\($0.number),A,Squat,\($0.start),\($0.sets)" }
    let head = "Date,Workout,Workout Name,Exercise,Start Time,End Time,Set 1 (Reps),Set 1 (KG)"
    return Data(([head] + rows).joined(separator: "\n").utf8)
}

/// Two of our own at the same distance in time look like a clock that is off. They can still be other lifts.
@Test func aClockThatIsOffLeavesNothingOutWithoutAWord() throws {
    let phone = try Phone()
    for day in [2, 4] { try phone.logHere(at: at(day, 18)) }
    let mornings = log([2, 4, 6, 8].map { (day: $0, number: $0, start: "08:00,08:40", sets: "5,60") })
    var draft = try phone.draft(mornings)
    #expect(draft.count(.new) == 4 && !draft.isReady)
    #expect(draft.twins.map(\.day.day) == [2, 4] && draft.twins.allSatisfy { $0.answer == nil })
    for twin in draft.twins { draft.answer(.another, for: twin.id) }
    #expect(draft.lifts.count == 4)

    // Also if midnight was in between.
    let nights = log([3, 5, 7].map { (day: $0, number: $0, start: "02:00,02:40", sets: "5,60") })
    draft = try phone.draft(nights)
    #expect(draft.count(.new) == 3 && draft.twins.map(\.day.day) == [3, 5])
    for twin in draft.twins { draft.answer(.same(twin.others[0].id), for: twin.id) }
    #expect(draft.count(.logged) == 2 && draft.lifts.map(\.day.date.day) == [7])
}

@Test func aLiftWithAnotherNumberOrDayComesInOnce() throws {
    let first = [
        (2, 1, "18:00,18:40", "5,60"), (4, 2, "18:00,18:40", "5,62.5"), (6, 3, "18:00,18:40", "5,65"),
    ]
    func check(
        _ later: [(day: Int, number: Int, start: String, sets: String)], _ fates: [LiftImportDraft.Fate],
        missing: Int = 0, days: [Int], _ place: SourceLocation = #_sourceLocation
    ) throws {
        let phone = try Phone()
        try phone.add(phone.draft(log(first)))
        let draft = try phone.draft(log(later), at: now.addingTimeInterval(60))
        #expect(draft.fates == fates && draft.missing == missing, sourceLocation: place)
        try phone.add(draft, at: now.addingTimeInterval(60))
        #expect(try phone.lifts.map(\.day.date.day) == days, sourceLocation: place)
    }
    // The first one was deleted, so the others moved up.
    try check(
        [(4, 1, first[1].2, first[1].3), (6, 2, first[2].2, first[2].3), (9, 3, "18:00,18:40", "5,67.5")],
        [.here, .here, .new], missing: 1, days: [2, 4, 6, 9])
    // One is on another day now, and one has another number and other reps.
    try check(
        [first[0], first[1], (7, 3, first[2].2, first[2].3)], [.here, .here, .changed], days: [2, 4, 7])
    try check(
        [first[0], first[1], (6, 9, "18:05,18:40", "4,65")], [.here, .here, .changed], days: [2, 4, 6])
    // With only one here, the same number and sets on another day say nothing.
    let one = try Phone()
    try one.add(one.draft(log([first[0]])))
    let again = try one.draft(log([(3, 1, first[0].2, first[0].3)]), at: now.addingTimeInterval(60))
    #expect(again.fates == [.new] && again.missing == 1)
    // A fresh start in the other app has the same numbers again, for other lifts.
    try check(
        [(8, 1, first[0].2, first[0].3), (9, 2, first[1].2, first[1].3)], [.new, .new], missing: 3,
        days: [2, 4, 6, 8, 9])

    // Two that are the same in one file are two.
    let phone = try Phone()
    let twice = log([first[0], (2, 2, first[0].2, first[0].3)])
    try phone.add(phone.draft(twice))
    #expect(try phone.lifts.count == 2)
    #expect(try phone.draft(twice, at: now.addingTimeInterval(60)).fates == [.here, .here])
    // Without the first of two on a day, the other one has its number.
    let both = try Phone()
    try both.add(both.draft(log([(2, 1, "08:00,08:40", "5,60"), (2, 2, "18:00,18:40", "5,65")])))
    let rest = try both.draft(log([(2, 1, "18:00,18:40", "5,65")]), at: now.addingTimeInterval(60))
    #expect(rest.fates == [.here] && rest.missing == 1)
    // A new one gets the number that the other one had here. It comes in, and only once.
    let next = log([(2, 1, "18:00,18:40", "5,65"), (2, 2, "20:00,20:40", "5,70")])
    for fates in [[LiftImportDraft.Fate.here, .new], [.here, .here]] {
        let draft = try both.draft(next, at: now.addingTimeInterval(60))
        #expect(draft.fates == fates && draft.missing == 1)
        try both.add(draft, at: now.addingTimeInterval(60))
        #expect(try both.lifts.count == 3)
    }
}

@Test func aLiftIsFoundInHealthWithoutTheSameTime() async throws {
    func health(_ day: Int, _ hour: Int, _ minute: Int = 0) -> HealthWorkout {
        HealthWorkout(
            id: UUID(), kind: .lift, start: at(day, hour, minute), end: at(day, hour, minute + 40),
            timeZone: zone, source: "com.example.other", km: nil)
    }
    func links(_ phone: Phone) throws -> [UUID?] {
        try phone.store.read { reader in
            let lifts = try reader.lifts().map(\.id)
            let workouts = try reader.all(Store::Workout.self)
            return lifts.map { id in
                workouts.first { $0.body.liftSessionID == id }.flatMap { UUID(uuidString: $0.id.text) }
            }
        }
    }
    // On the second there is one at another time, on the fourth there are two, and on the sixth the file has no end.
    let all = [health(2, 7), health(4, 9), health(4, 12), health(6, 18, 3), health(6, 7)]
    let file = log([(2, 1, "18:00,18:40", "5,60"), (4, 2, "18:00,18:40", "5,60"), (6, 3, "18:00,", "5,60")])
    // Nobody is asked, whichever comes first: the nearest one of the day is it, and the others count too.
    for isFirst in [true, false] {
        let phone = try Phone()
        if isFirst { try await phone.read(FakeHealth(all)) }
        let draft = try phone.draft(file)
        #expect(draft.isReady && draft.twins.isEmpty)
        try phone.add(draft)
        if !isFirst { try await phone.read(FakeHealth(all)) }
        #expect(try links(phone) == [all[0].id, all[2].id, all[3].id])
        #expect(try phone.known().history.lifts.count == 5)

        // A lift that takes the place of another one has its workout too.
        let changed = String(decoding: file, as: UTF8.self).replacing("5,60", with: "5,62.5")
        let later = try phone.draft(Data(changed.utf8), at: now.addingTimeInterval(60))
        #expect(later.count(.changed) == 3 && later.isReady)
        try phone.add(later, at: now.addingTimeInterval(60))
        #expect(try links(phone) == [all[0].id, all[2].id, all[3].id])
        #expect(try phone.known().history.lifts.count == 5)
    }

    // The one at the right time comes to Health last. It takes the place of the other one, which counts by itself.
    let late = try Phone()
    let evening = health(2, 18)
    let source = FakeHealth([all[0]])
    try await late.read(source)
    try late.add(late.draft(log([(2, 1, "18:00,18:40", "5,60")])))
    #expect(try links(late) == [all[0].id])
    await source.add(evening)
    // So that all of it is read again.
    await source.loseBookmark()
    try? await late.read(source)
    try await late.read(source)
    #expect(try links(late) == [evening.id])
    #expect(try late.known().history.lifts.count == 2)

    // A file from a time zone 9 hours away, with an hour less while only one of the two has summer time. On the last
    // day there are two, and the one at its time on the other clock is it.
    let far = [health(2, 9), health(4, 9), health(6, 9), health(9, 10), health(11, 9), health(11, 17)]
    let abroad = log(
        [2, 4, 6, 9, 11].enumerated().map { (day: $1, number: $0 + 1, start: "18:00,18:40", sets: "5,60") })
    for isFirst in [true, false] {
        let phone = try Phone()
        if isFirst { try await phone.read(FakeHealth(far)) }
        try phone.add(phone.draft(abroad))
        if !isFirst { try await phone.read(FakeHealth(far)) }
        #expect(try links(phone) == far.prefix(5).map(\.id))
        #expect(try phone.known().history.lifts.count == 6)
    }
}

/// Names as another app writes them.
@Test func aNameFromTheFileNeverStopsTheImport() throws {
    func names(_ rows: [String]) throws -> LiftImportDraft {
        let head = "Date,Workout,Workout Name,Exercise,Set 1 (Reps),Set 1 (KG),Set 2 (Reps),Set 2 (KG)"
        let lines = rows.enumerated().map { "2026/03/02,\($0.offset),A,\($0.element)" }
        return try Phone().draft(Data(([head] + lines).joined(separator: "\n").utf8))
    }
    let known = [
        "Power Clean", "Sumo Deadlift", "Pause Bench Press", "Wide Grip Bench Press", "Hang Power Clean",
        "Vertical Jump", "Broad Jump", "Dumbbell Bench Press", "Bench Press (Dumbbell)", "Pullups", "Dips",
    ]
    let draft = try names(known.map { "\($0),3,0,3,20" })
    #expect(draft.isReady && !draft.names.contains(where: \.isMade))
    func rules(_ name: String) throws -> LiftExercise {
        let id = try #require(KnownExercise.named(name))
        return try #require(draft.exercises[id]).rules
    }
    #expect(
        try !rules("Vertical Jump").hasWeight && !rules("Broad Jump").hasWeight && rules("Dips").hasWeight)
    for name in ["Power Clean", "Sumo Deadlift", "Hang Power Clean", "Vertical Jump", "Broad Jump"] {
        #expect(try rules(name).isLegs, "\(name)")
    }
    #expect(try !rules("Pause Bench Press").isLegs)

    // What nobody knows comes in under its own name, with every set, and the same on every phone.
    let unknown = try names(["Moon Walk Press,3,0,3,20", "Mystery Pull,3,20,3,20"])
    #expect(unknown.isReady && unknown.lifts.count == 2 && unknown.names.allSatisfy(\.isMade))
    #expect(unknown.lifts.flatMap(\.exercises).map(\.sets.count) == [2, 2])
    #expect(unknown.unread.isEmpty)
    // Nobody knows what it trains, so it counts for the legs too.
    #expect(unknown.lifts.flatMap(\.exercises).allSatisfy { unknown.exercises[$0.id]!.rules.isLegs })
    #expect(
        try names(["Moon Walk Press,3,0,3,20"]).lifts[0].exercises[0].id == unknown.lifts[0].exercises[0].id)
}

/// What a name doesn't say counts on the careful side, and no set is lost for want of a weight.
@Test func aGuessNeverDropsTheLegsOrASet() throws {
    for name in [
        "Donkey calf raise", "Jump rope", "Nordic ham curl", "Lateral bound", "Overhead carries",
        "Shoulder bridge", "Tibialis raise", "Something else",
    ] {
        let rules = SavedExercise(named: name, lightest: nil).rules
        #expect(rules.isLegs && rules.areas[.calf] == .high && rules.areas[.shin] != nil, "\(name)")
    }
    #expect(SavedExercise(named: "Jump rope", lightest: nil).rules.areas[.shin] == .high)
    // A sore shoulder or wrist counts too, also for one that counts as legs.
    for name in ["Landmine press", "Muscle-up", "Dumbbell snatch", "Dumbbell thruster", "Something else"] {
        let areas = SavedExercise(named: name, lightest: .kg(10)).rules.areas
        #expect(areas[.shoulder] == .high && areas[.wrist] == .high && areas[.upperBack] == .high, "\(name)")
    }
    #expect(SavedExercise(named: "Dumbbell wrist curl", lightest: .kg(5)).rules.areas[.wrist] == .high)
    #expect(SavedExercise(named: "Band assisted pull-up", lightest: .kg(20)).rules.equipment == .added)
    #expect(SavedExercise(named: "Zottman press", lightest: .kg(7)).rules.equipment == .dumbbells)

    let head = "Date,Workout,Workout Name,Exercise,Set 1 (Reps),Set 1 (LB),Set 2 (Reps),Set 2 (LB)"
    let rows = ["Walking Lunges,8,0,8,", "Assisted Pullups,5,50,5,-40"].enumerated().map {
        "2026/03/02,\($0.offset),A,\($0.element)"
    }
    let phone = try Phone()
    let draft = try phone.draft(Data(([head] + rows).joined(separator: "\n").utf8))
    #expect(draft.lifts.count == 2 && draft.unread.isEmpty)
    let lunge = try #require(draft.exercises[draft.lifts[0].exercises[0].id])
    #expect(lunge.name == "Walking Lunges (body weight)" && lunge.rules.isLegs)
    #expect(lunge.rules.areas == KnownExercise.number(8).saved.rules.areas)
    #expect(draft.lifts[1].exercises[0].sets.map(\.weight.milli) == [-50_000, -40_000])
    // A second time it is all here, and nothing is made again.
    try phone.add(draft)
    let again = try phone.draft(Data(([head] + rows).joined(separator: "\n").utf8))
    #expect(again.count(.here) == 2 && again.lifts.isEmpty)
    // On another day in the file now. It is the same lift, though help is saved the other way around.
    let moved = ([head] + rows).joined(separator: "\n").replacing("2026/03/02,1", with: "2026/03/05,1")
    #expect(try phone.draft(Data(moved.utf8)).fates == [.here, .changed])
}

/// Every rep done, again and again: a jump never gets a weight.
@Test func aJumpNeverGoesUpInWeight() throws {
    let jump = KnownExercise.number(140)
    let loads = LoadableWeights(for: jump.saved.rules, in: .usual(.lb))
    let slot = LiftSlot(
        id: "s", exerciseID: jump.id.text, trackID: "t", target: RepTarget(3), scheme: .straight(sets: 3))
    var track = LiftTrack(weight: Weight(milli: 0, unit: .lb))
    for day in [2, 4, 6, 30] {
        let set = LiftSetResult(weight: Weight(milli: 0, unit: .lb), reps: 3)
        track =
            try track.recording(
                LiftExerciseResult(sets: [set, set, set], effort: 5),
                on: #require(LocalDate(year: 2026, month: 3, day: day)), slot: slot,
                exercise: jump.saved.rules, loads: loads
            ).track
        #expect(track.weight?.milli == 0)
    }
}

/// "Did you train legs?" is for a lift that nobody knows the sets of. Whichever comes first, the file or Health.
@Test func legsAreNotAskedAboutOnceTheSetsAreHere() async throws {
    let lifted = HealthWorkout(
        id: UUID(), kind: .lift, start: at(18, 7), end: at(18, 9, 24), timeZone: zone,
        source: "com.example.other", km: nil)
    let file = Data(
        """
        Date,Workout,Workout Name,Exercise,Start Time,End Time,Set 1 (Reps),Set 1 (KG),Set 2 (Reps),Set 2 (KG)
        2026/03/18,1,A,Bench Press,07:05,09:20,5,40,5,40
        """.utf8)
    func check(_ phone: Phone) throws {
        let known = try phone.known()
        #expect(known.liftsToAskAbout.isEmpty)
        #expect(known.history.lifts.map(\.sets) == [2] && known.history.lifts.map(\.legs) == [.hardSets(0)])
    }

    let phone = try Phone()
    try await phone.read(FakeHealth([lifted]))
    // Legs may have been trained, until somebody says something else.
    #expect(try phone.known().liftsToAskAbout.count == 1)
    #expect(try phone.known().history.lifts.map(\.legs) == [.unknown])
    try phone.add(phone.draft(file))
    try check(phone)

    let other = try Phone()
    try other.add(other.draft(file))
    try await other.read(FakeHealth([lifted]))
    try check(other)

    // Two that day, and the file doesn't say when: one of them is it, and the other one is asked about.
    let second = HealthWorkout(
        id: UUID(), kind: .lift, start: at(18, 10), end: at(18, 10, 40), timeZone: zone,
        source: "com.example.other", km: nil)
    let open = try Phone()
    try open.add(
        open.draft(Data(String(decoding: file, as: UTF8.self).replacing("07:05,09:20", with: ",").utf8)))
    try await open.read(FakeHealth([lifted, second]))
    let both = try open.known()
    // In the order of their IDs, and those are random here.
    #expect(both.liftsToAskAbout.count == 1)
    #expect(both.history.lifts.count == 2 && both.history.lifts.compactMap(\.sets) == [2])
}

@Test func theWeightsShownAreTheOnesPlanned() throws {
    // The last squats are 67 days ago.
    let head = "Date,Workout,Workout Name,Exercise,Start Time,End Time,Set 1 (Reps),Set 1 (KG)"
    let squats = "\(head)\n2026/01/10,1,A,Squat,18:00,18:40,5,100"
    for hasWorkouts in [true, false] {
        let phone = try Phone()
        if hasWorkouts {
            try phone.store.write(now: at(1, 8)) {
                try $0.startWithTwoWorkouts(Lifting($0.reader), unit: .kg)
            }
        }
        func weights() throws -> [Weight?] {
            try phone.store.read { reader in
                try reader.workouts().flatMap(\.workout.slots).map {
                    try reader.weight(of: RecordID($0.trackID)!)
                }
            }
        }
        let before = try weights()
        let draft = try phone.draft(
            Data((hasWorkouts ? squats + "\n2026/03/06,2,A,Bench Press,18:00,18:40,5,70" : squats).utf8))
        let starts = try phone.store.starts(after: draft, now: now, tz: zone.identifier)
        // Without workouts, the user goes on with what is shown, so it is their weight.
        #expect(starts.map(\.weight) == (hasWorkouts ? [.kg(75), .kg(70)] : [.kg(100)]))
        #expect(starts.map(\.daysAway) == (hasWorkouts ? [67, nil] : [nil]))
        try phone.add(draft)
        let book = try #require(phone.store.read { try Lifting($0).book })
        let plans = book.workouts.compactMap {
            book.plan($0.id, on: today, needs: LiftNeeds(minutes: 1_440))
        }
        for start in starts {
            let plan = plans.flatMap(\.exercises).first { $0.slotID == start.id }
            #expect(plan?.sets.first?.weight == start.weight)
        }
        #expect(starts.allSatisfy { $0.unit == .kg })
        // Nobody said anything about the weights in the user's own workouts, so they go with the lifts.
        try phone.undo(at: now.addingTimeInterval(60))
        #expect(try weights() == (hasWorkouts ? before : [.kg(100)]))
    }

    // In a gym with pounds, a file with kilograms gives pounds, and they are called that.
    let phone = try Phone()
    try phone.store.write(now: at(1, 8)) { try $0.startWithTwoWorkouts(Lifting($0.reader), unit: .lb) }
    let start = try #require(
        phone.store.starts(after: phone.draft(Data(squats.utf8)), now: now, tz: zone.identifier).first)
    #expect(start.weight == Weight(milli: 165_000, unit: .lb) && start.unit == .lb && start.daysAway == 67)
}

@Test func weightsThatTheUserSawStayAndNoOldDateCutsThem() throws {
    // The last lift in the file is months ago.
    let later = now.addingTimeInterval(120 * 86_400)
    let phone = try Phone()
    try phone.add(phone.draft(at: later), at: later)
    /// Every weight that the workouts would have on a normal day after that.
    func next() throws -> [Weight?] {
        let time = later.addingTimeInterval(3_600)
        let day = LocalMoment(time, in: zone)!.day
        let book = try #require(phone.store.read { try Lifting($0).book })
        return book.workouts.flatMap { workout in
            book.plan(workout.id, on: day, needs: LiftNeeds())!.exercises.map { $0.sets.last?.weight }
        }
    }
    let weights = try next()
    #expect(weights == [.kg(70), .kg(42.5), .kg(50), .kg(30), .kg(0), .kg(0)])
    try phone.undo(at: later.addingTimeInterval(60))
    #expect(try phone.lifts.isEmpty && next() == weights)
}
