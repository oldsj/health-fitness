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

    // And once more from the start.
    try log.add(three, batch: id(704), "25T06:00")
    #expect(try log.lifts.count == 3 && log.track?.weight == .kg(82.5))
}

@Test func aWatchGetsOnlyTheImportedLiftsThatItNeeds() throws {
    let phone = try Log()
    let watch = try Log(as: .watch)
    let peer = watch.store.deviceID
    try phone.store.write(now: at("01T07:00")) { try $0.connect(to: peer, sending: [.liftEvent, .exercise]) }
    func send() throws -> [Record] {
        try phone.store.write(now: at("26T07:00")) { try $0.holdBackImports(from: peer) }
        let records = try phone.store.read { try $0.unsent(to: peer, limit: .max) }
        _ = try watch.store.merge(records)
        let receipts = records.map { Receipt(for: $0) }
        try phone.store.write(now: at("26T07:00")) { try $0.confirm(receipts, from: peer) }
        return records
    }
    _ = try send()
    let many = (1...25).map { imported($0, "2026-03-\($0 < 10 ? "0" : "")\($0)", squat: 60 + Double($0)) }
    try phone.add(many, "26T06:00")
    let sent = try send()
    // One start, three sets, the end and its times.
    #expect(sent.count { $0.kind == .liftEvent } == 6)
    #expect(try watch.lifts.map(\.day) == [day("2026-03-25")])
    #expect(try watch.track == phone.track && watch.track?.weight == .kg(85))

    // What is taken back there goes here too.
    try phone.store.write(now: at("26T08:00")) { try $0.undoImport(batch) }
    _ = try send()
    #expect(try watch.lifts.isEmpty && watch.track == nil)
}
