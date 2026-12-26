import Core
import Foundation
import Testing

@testable import Store

// Lifts from another app's file. All of them are invented.

private let source = "example"
private let batch = id(701)

private func imported(
    _ number: Int, _ date: String, _ workout: String = "Lift A", squat: Double, sets: Int = 3,
    replaces: RecordID? = nil
) -> ImportedLift {
    let start = moment("\(date.suffix(2))T18:00")
    return ImportedLift(
        key: "\(date) \(number)", content: "\(squat) \(sets)", workoutName: workout, day: day(date),
        start: start, end: Moment(start.date.addingTimeInterval(2_700)), isTimed: true, note: nil,
        exercises: [
            .init(
                name: "Squat", id: Samples.squat, isSeconds: false,
                sets: Array(repeating: .init(reps: 5, weight: .kg(squat)), count: sets))
        ], replaces: replaces)
}

private struct Log {
    let store: Store
    init(as role: Store.Role = .phone) throws {
        store = try TestFolder().store(as: role)
        try store.write(now: at("01T06:00")) {
            try $0.save(
                SavedExercise(
                    name: "Squat",
                    LiftExercise(id: "", equipment: .barbell, mainMuscles: [.quads], areas: [.knee: .high])),
                id: Samples.squat)
        }
    }
    func add(_ lifts: [ImportedLift], batch: RecordID = batch, _ time: String = "20T06:00") throws {
        try store.write(now: at(time)) { try $0.importLifts(lifts, from: source, batch: batch, tz: "UTC") }
    }
    var lifts: [LiftSession] {
        get throws { try store.read { reader in try reader.lifts().compactMap { try reader.lift($0.id) } } }
    }
    var track: LiftTrack? {
        get throws {
            try store.read { reader in
                try reader.lastTrack(of: Samples.squat).flatMap { try reader.track($0) }
            }
        }
    }
}

private let three = [
    imported(1, "2026-03-02", squat: 80), imported(2, "2026-03-05", squat: 85),
    imported(3, "2026-03-09", "Lift B", squat: 82.5),
]

@Test func importingAFileTwiceMakesNoDoubles() throws {
    let log = try Log()
    try log.add(three)
    let export = try log.store.export()
    #expect(try log.lifts.map(\.day.text) == ["2026-03-02", "2026-03-05", "2026-03-09"])
    #expect(try log.lifts.allSatisfy { $0.state == .finished && $0.doneSets == 3 && $0.imported != nil })
    try log.add(three, batch: id(702), "21T06:00")
    #expect(try log.store.export() == export)

    // The same file on another phone makes the same lifts, so a copy from there doubles nothing.
    let other = try Log()
    try other.add(three, batch: id(703), "22T06:00")
    _ = try log.store.importFile(other.store.export())
    #expect(try log.lifts.count == 3 && log.lifts.map(\.doneSets) == [3, 3, 3])
}

@Test func theNextWeightIsWhatWasLiftedLast() throws {
    let log = try Log()
    try log.add(three)
    // Three sets of five aren't a success: the file doesn't say what was planned.
    var track = try #require(try log.track)
    #expect(track.weight == .kg(82.5) && track.misses == 0 && track.last?.sets.count == 3)
    #expect(track.lastTrained == day("2026-03-09").date && track.reason == .start)
    #expect(try log.store.read { try $0.history(of: Samples.squat) }.allSatisfy { $0.origin == .imported })

    // An older file later on changes nothing about it.
    try log.add([imported(9, "2026-03-01", squat: 120)], batch: id(702))
    track = try #require(try log.track)
    #expect(track.weight == .kg(82.5))
}

@Test func undoRemovesTheBatchAndNothingElse() throws {
    let log = try Log()
    try log.add(Array(three.prefix(2)))
    let before = try (log.lifts, log.track)
    try log.add([three[2], imported(2, "2026-03-05", squat: 90, replaces: before.0[1].id)], batch: id(702))
    #expect(try log.lifts.count == 3 && log.lifts[1].exercises[0].sets[0].weight == .kg(90))
    #expect(try log.store.read { try $0.liftImports() }.map(\.lifts) == [2, 1])

    // The one that it had replaced is back.
    try log.store.write(now: at("23T06:00")) { try $0.undoImport(id(702)) }
    #expect(try log.lifts.map(\.exercises) == before.0.map(\.exercises) && log.track == before.1)
    try log.store.write(now: at("24T06:00")) { try $0.undoImport(batch) }
    #expect(try log.lifts.isEmpty && log.track == nil && log.store.read { try $0.liftImports() }.isEmpty)
    #expect(try log.store.read { try $0.all(SavedExercise.self) }.count == 1)

    // And once more from the start. All of it is the new import now, so one undo takes it all.
    try log.add(three, batch: id(704), "25T06:00")
    #expect(try log.lifts.count == 3 && log.track?.weight == .kg(82.5))
    #expect(try log.store.read { try $0.liftImports() }.map(\.lifts) == [3])
    try log.store.write(now: at("26T06:00")) { try $0.undoImport(id(704)) }
    #expect(try log.lifts.isEmpty)
}

@Test func aWatchGetsOnlyTheImportedLiftsThatItNeeds() throws {
    let phone = try Log()
    let watch = try Log(as: .watch)
    let peer = watch.store.deviceID
    try phone.store.write(now: at("01T07:00")) { try $0.connect(to: peer, sending: [.liftEvent, .exercise]) }
    func send(losesReceipts: Bool = false) throws -> [Record] {
        try phone.store.write(now: at("26T07:00")) { try $0.holdBackImports(from: peer) }
        let records = try phone.store.read { try $0.unsent(to: peer, limit: .max) }
        _ = try watch.store.merge(records)
        if losesReceipts { return records }
        let receipts = records.map { Receipt(for: $0) }
        try phone.store.write(now: at("26T07:00")) { try $0.confirm(receipts, from: peer) }
        return records
    }
    _ = try send()
    try phone.store.write(now: at("01T08:00")) {
        try $0.save(
            SavedExercise(name: "Row", LiftExercise(id: "", equipment: .barbell, mainMuscles: [.back])),
            id: Samples.row)
    }
    var many = (1...25).map { imported($0, "2026-03-\($0 < 10 ? "0" : "")\($0)", squat: 60 + Double($0)) }
    // The last lift has no squats, so the one before it has the last ones.
    many[24].exercises = [
        .init(name: "Row", id: Samples.row, isSeconds: false, sets: [.init(reps: 5, weight: .kg(50))])
    ]
    try phone.add(many, "26T06:00")
    let sent = try send(losesReceipts: true)
    // One start, the sets, the end and its times.
    #expect(sent.count { $0.kind == .liftEvent } == 6 + 4)
    #expect(try watch.lifts.map(\.day) == [day("2026-03-24"), day("2026-03-25")])
    #expect(try watch.track == phone.track && watch.track?.weight == .kg(84))

    // Its squats don't count any more, so the ones before them do. The watch hears of it, although the phone
    // never learned that the lift had arrived.
    try phone.store.write(now: at("26T07:30")) { writer in
        let last = try writer.reader.lift(writer.reader.lifts()[23].id)!
        for set in last.exercises[0].sets { try writer.reopenSet(set, in: last.id) }
    }
    _ = try send()
    #expect(try watch.track == phone.track && watch.track?.weight == .kg(83))

    // What is taken back there goes here too.
    try phone.store.write(now: at("26T08:00")) { try $0.undoImport(batch) }
    _ = try send()
    #expect(try watch.lifts.isEmpty && watch.track == nil)
}

// MARK: Next to the user's own lifts

extension Log {
    /// The user's own workout with squats, 3 sets of 5.
    fileprivate func makeWorkout(_ weight: Weight? = nil, _ time: String = "02T06:00") throws -> RecordID {
        try store.make(time) { writer in
            let slot = LiftSlot(
                id: id(711).text, exerciseID: Samples.squat.text, trackID: id(712).text, target: RepTarget(5),
                scheme: .straight(sets: 3))
            let saved = try writer.saveRoutine([
                .init(name: "Mine", workout: LiftWorkout(id: id(713).text, slots: [slot]))
            ])
            let track = RecordID(saved[0].workout.slots[0].trackID)!
            if let weight { try writer.setWeight(weight, track: track) }
            return track
        }
    }
    /// One of the user's own lifts, by the plan that the app has for that day.
    @discardableResult
    fileprivate func lift(_ time: String, reps: Int, _ weight: Weight? = nil) throws -> LiftSession {
        try store.make(time) { writer in
            let gym = SavedGym(
                name: "Gym", gear: .init(unit: .kg, bar: 20_000, plates: [.init(1_250, pairs: 40)]))
            try writer.save(gym, id: Samples.gym)
            let book = try writer.reader.liftBook(gym: Samples.gym)!
            let day = day("2026-03-\(time.prefix(2))")
            let plan = book.plan(id(713).text, on: day.date)!
            var lift = try writer.startLift(plan, from: book, gym: Samples.gym, day: day, tz: "UTC")
            for set in lift.exercises[0].sets where set.role != .warmup {
                lift = try writer.logSet(set.id, in: lift.id, reps: reps, weight: weight)
            }
            return try writer.finishLift(lift.id)
        }
    }
}

@Test func anImportNeverMovesTheUsersOwnWeight() throws {
    let old = [imported(1, "2026-03-04", squat: 100), imported(2, "2026-03-09", squat: 110)]
    // A start that was found at 60 stays, and so does a count of misses with an import between them.
    for misses in [false, true] {
        let log = try Log()
        let track = try log.makeWorkout(misses ? .kg(60) : nil)
        func weight() throws -> LiftTrack? { try log.store.read { try $0.track(track) } }
        for day in ["03", "07", "11"] {
            try log.lift("\(day)T18:00", reps: misses ? 4 : 5, misses ? nil : .kg(60))
        }
        let before = try weight()
        try log.add(old)
        #expect(try weight() == before)

        // Nor when it was taken back and comes again after another lift, or when a lift arrives after it.
        try log.store.write(now: at("20T07:00")) { try $0.undoImport(batch) }
        try log.lift("21T18:00", reps: 5)
        let next = try weight()
        try log.add(old, batch: id(702), "22T06:00")
        #expect(try weight() == next)
        let late = try Log()
        _ = try late.store.importFile(log.store.export())
        #expect(try late.store.read { try $0.track(track) } == next)
    }
}

@Test func anExerciseThatWasSkippedTakesTheWeightOfAnOlderLift() throws {
    let log = try Log()
    try log.store.write(now: at("01T06:00")) {
        try $0.save(
            SavedExercise(name: "Row", LiftExercise(id: "", equipment: .barbell, mainMuscles: [.back])),
            id: Samples.row)
    }
    let tracks = try log.store.make("02T06:00") { writer in
        let slots = [(711, Samples.squat, 712), (714, Samples.row, 715)].map { slot, exercise, track in
            LiftSlot(
                id: id(slot).text, exerciseID: exercise.text, trackID: id(track).text, target: RepTarget(5),
                scheme: .straight(sets: 3))
        }
        let saved = try writer.saveRoutine([
            .init(name: "Mine", workout: LiftWorkout(id: id(713).text, slots: slots))
        ])
        return saved[0].workout.slots.map { RecordID($0.trackID)! }
    }
    // Only the squats.
    try log.lift("11T18:00", reps: 5, .kg(60))
    var old = imported(1, "2026-03-04", squat: 100)
    old.exercises.append(
        .init(name: "Row", id: Samples.row, isSeconds: false, sets: [.init(reps: 5, weight: .kg(70))]))
    try log.add([old])
    let after = try log.store.read { reader in
        try tracks.map { (try reader.weight(of: $0), try reader.importedTrack($0)?.weight) }
    }
    #expect(after.map(\.0) == [.kg(60), .kg(70)] && after.map(\.1) == [nil, .kg(70)])
}

@Test func aLiftFromTheWatchThatArrivesAfterTheImportCountsAsItWas() throws {
    let (phone, watch) = (try Log(), try Log(as: .watch))
    let track = try phone.makeWorkout(.kg(60))
    _ = try watch.store.importFile(phone.store.export())
    try watch.lift("11T18:00", reps: 5)
    let own = try watch.store.read { try $0.track(track) }
    try phone.add([imported(1, "2026-03-09", squat: 100)], "12T06:00")
    #expect(try phone.store.read { try $0.weight(of: track) } == .kg(100))
    _ = try phone.store.importFile(watch.store.export())
    #expect(try phone.store.read { try $0.track(track) } == own)
}

@Test func undoingAnOldImportAndThenANewOneBringsNothingBack() throws {
    let log = try Log()
    try log.add(Array(three.prefix(2)))
    let old = try log.lifts[1].id
    try log.add([imported(2, "2026-03-05", squat: 90, replaces: old)], batch: id(702), "21T06:00")
    try log.store.write(now: at("22T06:00")) { try $0.undoImport(batch) }
    #expect(try log.lifts.map(\.id).count == 1)
    try log.store.write(now: at("23T06:00")) { try $0.undoImport(id(702)) }
    #expect(try log.lifts.isEmpty)
}

@Test func phonesThatMatchedDifferentlyDontMixSets() throws {
    // One knows both exercises, and the other left out the first.
    var both = imported(1, "2026-03-02", squat: 80)
    both.exercises.insert(
        .init(name: "Row", id: Samples.row, isSeconds: false, sets: [.init(reps: 12, weight: .kg(30))]), at: 0
    )
    let phones = [try Log(), try Log()]
    for phone in phones {
        try phone.store.write(now: at("01T06:00")) {
            try $0.save(
                SavedExercise(name: "Row", LiftExercise(id: "", equipment: .barbell, mainMuscles: [.back])),
                id: Samples.row)
        }
    }
    try phones[0].add([both])
    try phones[1].add([imported(1, "2026-03-02", squat: 80)], batch: id(702))
    for (phone, other) in [(0, 1), (1, 0)] {
        _ = try phones[phone].store.importFile(phones[other].store.export())
        for exercise in try phones[phone].lifts.flatMap(\.exercises) {
            let isRow = exercise.plan.exercise.id == Samples.row.text
            #expect(exercise.sets.allSatisfy { $0.weight == .kg(isRow ? 30 : 80) })
        }
    }
}

@Test func theWatchNeverTakesHalfOfAnImportedLift() throws {
    let (phone, watch) = (try Log(), try Log(as: .watch))
    try phone.add([imported(1, "2026-03-02", squat: 80)])
    let records = try phone.store.read { reader in
        try reader.fetch(LiftEvent.self, where: "1", []).map { try reader.record(.liftEvent, $0.id)! }
    }
    for count in 1..<records.count {
        for part in [records.prefix(count), records.suffix(count)] {
            let half = try Log(as: .watch)
            _ = try half.store.merge(Array(part))
            #expect(
                try half.store.read { try $0.liveLift() } == nil && half.lifts.isEmpty && half.track == nil)
        }
    }
    _ = try watch.store.merge(records.reversed())
    #expect(try watch.track == phone.track && watch.lifts == phone.lifts)
}
