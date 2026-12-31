import Core
import Foundation
import Testing

@testable import Store

// How plates look is an answer beside the gym, because a phone, a watch and a server can be of different versions.

private let gymID = id(31)
private let today = day("2026-03-02")

private let plain = Gym(
    unit: .lb, bar: 45_000,
    plates: [.init(45_000, pairs: 2), .init(45_000, pairs: 1), .init(5_000, pairs: 1), .init(500, pairs: 1)])

private let colored = {
    var gym = plain
    gym.plates = [
        .init(45_000, pairs: 2, .blue, .bumper, diameter: 450), .init(45_000, pairs: 1, .gray, .iron),
        .init(5_000, pairs: 1), .init(500, pairs: 1, .yellow, .small, diameter: 120),
    ]
    gym.plateOrder = [.iron, .bumper, .small]
    return gym
}()

extension Store {
    fileprivate func save(_ gear: Gym, _ time: String) throws {
        try write(now: at(time)) {
            try $0.saveGym(SavedGym(name: "Garage", gear: gear), id: gymID, on: today)
        }
    }
    fileprivate var gear: Gym? { get throws { try read { try $0.gym(gymID)?.body.gear } } }
    fileprivate var answers: [Record] {
        get throws { try read { try $0.records().filter { $0.kind == .answer } } }
    }
}

@Test func theLooksOfPlatesReachTheOtherDeviceAndARunningLift() throws {
    let folder = try TestFolder()
    let (phone, watch) = (try folder.store("phone"), try folder.store("watch", as: .watch))
    func sync() throws {
        try watch.merge(phone.read { try $0.records() })
        try phone.merge(watch.read { try $0.records() })
    }
    try phone.save(plain, "01T08:00")
    #expect(try phone.answers.isEmpty, "Nothing to say about plates that nobody described")
    let row = id(2)
    try phone.write(now: at("01T08:01")) { writer in
        try writer.save(
            SavedExercise(name: "Row", LiftExercise(id: "", equipment: .barbell, mainMuscles: [.back])),
            id: row)
        let slot = LiftSlot(
            id: id(51).text, exerciseID: row.text, trackID: "", target: RepTarget(5),
            scheme: .straight(sets: 3))
        try writer.saveRoutine([
            NamedWorkout(name: "A", workout: LiftWorkout(id: id(21).text, slots: [slot]))
        ])
    }
    try sync()
    let lift = try watch.make("02T07:00") { writer in
        let book = try #require(try writer.reader.liftBook(gym: gymID))
        let plan = try #require(book.plan(id(21).text, on: today.date))
        return try writer.startLift(plan, from: book, gym: gymID, plannedSession: nil, day: today, tz: "UTC")
    }
    let counter = try watch.read { try $0.inputCounter() }
    let gym = try #require(try phone.read { try $0.records().first { $0.kind == .gym } })

    // Said on the phone while the watch lifts. The gym and the lift stay as an older version knows them.
    try phone.save(colored, "02T07:05")
    try sync()
    for store in [phone, watch] {
        #expect(try store.gear == colored)
        #expect(try store.read { try $0.liftBook(gym: gymID)?.gym } == colored)
        #expect(try store.read { try $0.lift(lift.id)?.start.gym } == colored)
        #expect(try store.read { try $0.records().first { $0.kind == .gym } } == gym)
    }
    #expect(try watch.read { try $0.inputCounter() } == counter, "No pick is made anew for it")
    #expect(try watch.answers.map(\.json.text) == phone.answers.map(\.json.text))

    // The same again says nothing, and the later one counts, also if the other device's clock is ahead.
    try phone.save(colored, "02T07:06")
    #expect(try phone.answers.count == 1)
    var other = colored
    other.plates[0].color = .red
    try watch.save(other, "02T09:00")
    try sync()
    try phone.save(plain, "02T07:07")
    try sync()
    for store in [phone, watch] { #expect(try store.gear == plain) }
}

@Test func whatAnOlderAppEditedKeepsTheLooksThatStillFit() throws {
    let store = try TestFolder().store()
    try store.save(colored, "01T08:00")
    func colors(_ change: (inout Gym) -> Void) throws -> [Gym.Plate.Color?] {
        var gym = plain
        change(&gym)
        return try store.read { try $0.withLooks(gym, of: gymID) }.plates.map(\.color)
    }
    #expect(try colors { $0.plates[2].pairs = 3 } == [.blue, .gray, nil, .yellow])
    #expect(try colors { $0.plates[3].pairs = 3 } == [.blue, .gray, nil, .yellow])
    // One of the two 45s is gone. The pairs say which, or nobody knows.
    #expect(try colors { $0.plates.remove(at: 0) } == [.gray, nil, .yellow])
    #expect(
        try colors { $0.plates.replaceSubrange(0...1, with: [.init(45_000, pairs: 3)]) } == [
            nil, nil, .yellow,
        ])
    #expect(try colors { $0.unit = .kg } == [nil, nil, nil, nil], "Those are other plates")
}
