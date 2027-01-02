import Foundation
import Invented
import Testing

@testable import AppLogic
@testable import Store

// The motion of the wrist during a lift: what is kept of it, what goes, and that no set depends on it.

private func newFolder() -> (url: URL, motion: MotionFolder) {
    let url = FileManager.default.temporaryDirectory.appending(path: "motion-\(UUID().uuidString)")
    return (url, MotionFolder(in: url))
}

/// 10 samples a second are enough here.
private func record(_ lift: RecordID, _ from: Date, _ to: Date, in folder: MotionFolder) throws {
    let writer = MotionWriter(folder, lift)
    for index in 0...Int(to.timeIntervalSince(from) * 10) {
        try writer.add(at: from + Double(index) / 10, SIMD3(0, 0.5, -20), SIMD3(0, 0, -1))
    }
    try writer.close()
}

private func times(_ set: RecordID, in folder: MotionFolder) throws -> [Int64] {
    var times: [Int64] = []
    MotionFile.forEachSample(in: try Data(contentsOf: folder.file(of: set))) { time, _ in times.append(time) }
    return times
}

/// One set file of a minute.
private func makeSet(at date: Date, in folder: MotionFolder) throws -> RecordID {
    let (lift, set) = (RecordID.new(), RecordID.new())
    try record(lift, date, date + 60, in: folder)
    try folder.cut(MotionDue(lifts: [lift], windows: [MotionWindow(set: set, from: date, to: date + 60)]))
    return set
}

@Test func theFileIsAsAgreed() throws {
    let header = MotionFile.header(at: 1_000_000)
    #expect(Array(header) == [0x4C, 0x4D, 0x4F, 0x31, 100, 0, 0, 0, 0x40, 0x42, 0x0F, 0, 0, 0, 0, 0])
    let sample = MotionFile.sample(after: 258, SIMD3(0.5, -0.5, 99), SIMD3(1, -1, 0))
    #expect(
        Array(sample) == [2, 1, 0, 0, 0, 4, 0, 0xFC, 0xFF, 0x7F, 0, 0x40, 0, 0xC0, 0, 0],
        "What is too large is the largest there is")
}

@Test func setsFromBothDevicesAreCutOutByTheirTime() async throws {
    let two = try await TwoDevices()
    try two.start(on: two.watch)
    try two.meet()
    let (_, folder) = newFolder()
    let lift = try #require(two.watch.lift?.id)
    let begin = two.clock
    var logged: [(id: RecordID, at: Date)] = []
    while let current = two.watch.flow.current, logged.count < 60 {
        // The rests are longer than what belongs to a set, but for every third.
        try two.wait(logged.count % 3 == 2 ? 60 : 200)
        // The screen may have just changed by itself.
        try two.wait(2)
        let device = logged.count.isMultiple(of: 2) ? two.phone : two.watch
        #expect(device.flow.current?.id == current.id)
        logged.append((try two.log(on: device).id, two.clock))
        try two.meet()
    }
    try record(lift, begin, two.clock + 30, in: folder)
    try two.wait(2)
    try two.watch.tap(at: two.clock) { try $0.finish(now: $1) }
    #expect(two.watch.lift?.state == .finished)
    #expect(
        try folder.due(in: two.watch.store, two.watch.file, now: two.clock).isEmpty,
        "The phone may have sets that aren't here yet")
    try two.meet()

    let due = try folder.due(in: two.watch.store, two.watch.file, now: two.clock)
    #expect(due.count == 1)
    try folder.cut(due[0])
    #expect(folder.liftsHere().isEmpty)

    let done = try #require(try two.watch.saved(lift))
    let measured = Set(done.exercises.filter { WristLift($0.plan) != nil }.flatMap(\.sets).map(\.id))
    #expect(Set(folder.setsHere()) == measured.intersection(logged.map(\.id)))
    #expect(logged.indices.contains { !$0.isMultiple(of: 2) && measured.contains(logged[$0].id) })
    #expect(logged.indices.contains { $0.isMultiple(of: 2) && measured.contains(logged[$0].id) })
    for (index, set) in logged.enumerated() where measured.contains(set.id) {
        let times = try times(set.id, in: folder)
        let before = index == 0 ? begin : logged[index - 1].at
        let from = max(before, set.at - 120)
        // To a tenth of a second, which is the distance between two samples.
        #expect(abs(Double(times[0] - from.microseconds)) <= 110_000)
        #expect(abs(Double(times.last! - (set.at + 3).microseconds)) <= 110_000)
        #expect(zip(times, times.dropFirst()).allSatisfy { $0 < $1 })
    }
}

@Test func aLiftLongerThanItsPartsIsWhole() throws {
    let (_, folder) = newFolder()
    let (lift, set) = (RecordID.new(), RecordID.new())
    // 90 minutes, more than the times in one file can hold. A set falls on the end of the first part.
    try record(lift, now, now + 5_400, in: folder)
    let window = MotionWindow(set: set, from: now + 550, to: now + 650)
    try folder.cut(MotionDue(lifts: [lift], windows: [window]))
    let times = try times(set, in: folder)
    #expect(times.count == 1_001 && times.last! - times[0] == 100_000_000)
}

@Test func theOldestGoFirstAndDeletingTakesAll() throws {
    let (_, folder) = newFolder()
    let new = try makeSet(at: now + 1_000, in: folder)
    let old = try makeSet(at: now, in: folder)
    let middle = try makeSet(at: now + 500, in: folder)
    folder.trim(to: folder.bytes - 1)
    #expect(Set(folder.setsHere()) == [new, middle])

    // A lift that goes on, and a file that came damaged.
    try record(.new(), now + 100, now + 200, in: folder)
    try Data("no motion".utf8).write(to: folder.file(of: old))
    try folder.removeAll(until: now + 600)
    #expect(folder.setsHere() == [new] && folder.liftsHere().isEmpty, "What came after it stays")
    try folder.removeAll(until: now + 2_000)
    #expect(folder.bytes == 0)
}

@Test func theMotionOfALiftWithoutSetsIsDeleted() async throws {
    let two = try await TwoDevices()
    try two.start(on: two.watch)
    let (_, folder) = newFolder()
    try record(try #require(two.watch.lift?.id), two.clock, two.clock + 60, in: folder)
    try two.watch.tap(at: two.clock + 60) { try $0.finish(now: $1) }
    for due in try folder.due(in: two.watch.store, two.watch.file, now: two.clock + 60) {
        try folder.cut(due)
    }
    #expect(folder.bytes == 0 && folder.setsHere().isEmpty)
}

@Test func aFailedWriteLeavesTheSetUntouched() async throws {
    let two = try await TwoDevices()
    try two.start(on: two.watch)
    let (url, folder) = newFolder()
    // Nothing can be written there.
    try Data().write(to: url)
    let writer = MotionWriter(folder, try #require(two.watch.lift?.id))
    try two.wait(60)
    #expect(throws: (any Error).self) { try writer.add(at: two.clock, .zero, .zero) }
    let set = try two.log(on: two.watch)
    #expect(throws: (any Error).self) { try writer.add(at: two.clock + 1, .zero, .zero) }
    try two.meet()
    for device in two.both {
        let saved = try device.saved(try #require(two.watch.lift?.id))
        #expect(saved?.exercise(of: set.id)?.sets.first { $0.id == set.id }?.state == .done)
    }
}

@Test func theWishGoesToTheWatchWithTheDay() async throws {
    let pair = try await Pair()
    let snapshot = try pair.phone.known().snapshot
    let plain = try #require(try pair.phoneSide.day(snapshot, again: true, now: now))
    try pair.phoneSide.sent(plain.sent)
    var wish = MotionWish()
    wish.turn(on: true, now: now)
    wish.delete(now: now)
    let day = try #require(try pair.phoneSide.day(snapshot, motion: wish, now: now), "It is news")
    #expect(try SentDay(day.data).motion == wish && SentDay(plain.data).motion == nil)
}
