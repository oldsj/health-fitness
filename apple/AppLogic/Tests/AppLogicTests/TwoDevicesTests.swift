import Core
import Foundation
import Invented
import Testing

@testable import AppLogic
@testable import Store

// A lift on the phone and the watch at once. No set may be lost, and one set may never count twice.

/// The same numbers for the same seed.
struct Dice: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 1 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// True so many times out of a hundred.
    mutating func rolls(_ percent: Int) -> Bool { Int.random(in: 0..<100, using: &self) < percent }
}

/// A phone or a watch, with what its app does around `LiftFlow`: a store on disk, a clock of its own, and what it has sent.
final class LiftDevice {
    private let url: URL
    private let role: Store.Role
    let known: Known
    let pick: Recommendation
    private(set) var store: Store
    private(set) var file: LocalStateFile
    private(set) var flow: LiftFlow
    /// So much its clock is ahead.
    var offset = 0.0
    /// Off for the moment in which something has arrived and the screen doesn't show it yet.
    var isDrawn = true
    /// Sent at once. Lost if it doesn't arrive now.
    var quick: [Data] = []
    /// In the system's queue, which always arrives, in this order. It outlives the app.
    var records: [Data] = []
    var receipts: [Data] = []

    /// A copy of `phone`, so that a test can do with it what it likes.
    init(copying phone: Phone, _ role: Store.Role, _ known: Known, _ pick: Recommendation) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "two-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: phone.url.deletingLastPathComponent(), to: folder)
        (url, self.role) = (folder.appending(path: phone.url.lastPathComponent), role)
        (self.known, self.pick) = (known, pick)
        store = try Store(url: url, as: role)
        file = LocalStateFile(beside: url, of: store, now: now)
        flow = LiftFlow(store, file, in: zone)
    }

    var side: Exchange { Exchange(store, file: file) }
    var lift: LiftSession? { flow.lift }
    func saved(_ lift: RecordID) throws -> LiftSession? { try store.read { try $0.lift(lift) } }

    /// The app was killed and opened again. What it had in memory is gone.
    func restart(at clock: Date) throws {
        store = try Store(url: url, as: role)
        file = LocalStateFile(beside: url, of: store, now: now)
        flow = LiftFlow(store, file, in: zone)
        quick = []
        try load(at: clock)
    }

    /// As the apps do after a launch and after each message with something new.
    func load(at clock: Date) throws {
        try flow.look(known, pick, nil, isIll: false, now: clock + offset)
        records = try side.unsent()
        quick += records
    }

    /// - Parameter isCutOff: The app is killed after the tap is on disk and before it is sent.
    /// - Returns: Whether the tap did something.
    @discardableResult
    func tap(
        at clock: Date, isCutOff: Bool = false,
        _ change: (inout LiftFlow, Date) throws -> LiftFlow.Outcome?
    ) throws -> Bool {
        guard let outcome = try change(&flow, clock + offset) else { return false }
        if isCutOff {
            try restart(at: clock)
            return true
        }
        let messages = try side.messages(with: outcome.records)
        records += messages
        quick += messages
        if outcome.ended != nil || outcome.isOver { try load(at: clock) }
        return true
    }

    /// What goes on by itself when its time is over.
    func wait(until clock: Date) throws {
        while let next = flow.nextChange, !next.isLongBreak, next.at <= clock + offset {
            try tap(at: clock) { try $0.moveOn($1, isByItself: true) }
        }
    }

    /// - Parameter isCutOff: The app is killed before it answers.
    func receive(_ message: Data, at clock: Date, isCutOff: Bool = false) throws {
        let received = try side.receive(message, now: clock + offset)
        if isCutOff { return try restart(at: clock) }
        if let reply = received.reply {
            receipts.append(reply)
            quick.append(reply)
        }
        if isDrawn, received.hasChanges || received.isNewDevice { try load(at: clock) }
    }
}

/// Both devices, and all that a link between them can do.
final class TwoDevices {
    let phone: LiftDevice
    let watch: LiftDevice
    var dice: Dice
    var clock = now + 60
    var isConnected = true
    /// For the message of a test that fails.
    var story: [String] = []

    /// The user has workouts and chose a lift for today, and both devices know it. Made once, then copied.
    private static let prepared = Task {
        let pair = try await Pair()
        try pair.phone.store.write(now: now) { try InventedLifts.save($0) }
        let known = try pair.phone.known()
        let pick = known.decide()
        if pick.pick.kind != .lift {
            try pair.phone.store.write(now: now) {
                try $0.choose(Core::Choice(.lift), insteadOf: pick, known)
            }
        }
        try pair.sendDay()
        try pair.send(pair.phoneSide, to: pair.watchSide, at: now)
        try pair.send(pair.watchSide, to: pair.phoneSide, at: now)
        let phone = try pair.phone.known()
        let watch = try #require(try pair.today())
        return (pair, phone, phone.decide(), watch.known, try #require(watch.pick))
    }

    init(seed: Int = 0) async throws {
        let (pair, phoneKnown, phonePick, watchKnown, watchPick) = try await Self.prepared.value
        phone = try LiftDevice(copying: pair.phone, .phone, phoneKnown, phonePick)
        watch = try LiftDevice(copying: pair.watch, .watch, watchKnown, watchPick)
        dice = Dice(seed)
        for device in both { try device.load(at: clock) }
    }

    var both: [LiftDevice] { [phone, watch] }
    func other(_ device: LiftDevice) -> LiftDevice { device === phone ? watch : phone }
    func name(_ device: LiftDevice) -> String { device === phone ? "phone" : "watch" }
    func note(_ device: LiftDevice?, _ text: String) {
        story.append("\(Int(clock.timeIntervalSince(now))) \(device.map(name) ?? "") \(text)")
    }

    func start(on device: LiftDevice) throws {
        let next = try #require(device.flow.next)
        #expect(try device.tap(at: clock) { try $0.start(next, device.pick, device.known, now: $1) })
    }

    /// The user has done the set on the screen of this device, and taps the button.
    @discardableResult
    func log(on device: LiftDevice) throws -> LiftSession.Set {
        let set = try #require(device.flow.current)
        #expect(try device.tap(at: clock) { try $0.log(set, now: $1) })
        return set
    }

    /// Time passes, and what is over by then goes on by itself.
    func wait(_ seconds: Double) throws {
        clock += seconds
        for device in both { try device.wait(until: clock) }
    }

    /// Everything arrives, and all answers to it.
    func meet() throws {
        isConnected = true
        for device in both { try device.load(at: clock) }
        for _ in 0..<50 {
            if both.allSatisfy({ $0.quick.isEmpty && $0.records.isEmpty && $0.receipts.isEmpty }) { return }
            for device in both {
                let messages = device.records + device.receipts + device.quick
                (device.records, device.receipts, device.quick) = ([], [], [])
                for message in messages { try other(device).receive(message, at: clock) }
            }
        }
        Issue.record("They never stop talking")
    }

    /// Some of what is on its way arrives: late, twice, in another order, or not at all.
    func someArrives() throws {
        for device in both {
            guard isConnected else {
                device.quick = []
                continue
            }
            let other = other(device)
            while !device.quick.isEmpty, !dice.rolls(30) {
                let message = device.quick.remove(at: .random(in: device.quick.indices, using: &dice))
                if dice.rolls(10) { continue }
                try other.receive(message, at: clock, isCutOff: dice.rolls(2))
                if dice.rolls(10) { try other.receive(message, at: clock) }
            }
            while dice.rolls(40), !device.records.isEmpty {
                try other.receive(device.records.removeFirst(), at: clock)
            }
            while dice.rolls(40), !device.receipts.isEmpty {
                try other.receive(device.receipts.removeFirst(), at: clock)
            }
        }
    }

    /// Both have the same lift and show the same.
    func expectTheSame(_ comment: Comment) throws {
        try wait(3_000)
        for device in both { try device.load(at: clock) }
        let lifts = try both.map { device in
            try device.store.read { reader in try reader.lifts().compactMap { try reader.lift($0.id) } }
        }
        #expect(lifts[0] == lifts[1], comment)
        for device in both { #expect(try device.side.unsent().isEmpty, comment) }
        guard let live = lifts[0].first(where: { $0.state == .live }) else { return }
        #expect(phone.lift == live && watch.lift == live, comment)
        #expect(phone.flow.screen == watch.flow.screen, comment)
        #expect(phone.flow.planned == watch.flow.planned && phone.flow.done == watch.flow.done, comment)
        for device in both { #expect(device.flow.inStep(at: clock + device.offset) == .together, comment) }
    }
}

// MARK: Anything can happen

/// What the user did, kept apart from the apps: for each set the logs that they didn't take back.
private struct Diary {
    var sets: [RecordID: [RecordID: (reps: Int, isCorrection: Bool)]] = [:]

    mutating func logged(
        _ set: RecordID, _ reps: Int, isCorrection: Bool, _ before: [RecordID], _ after: [RecordID]
    ) {
        for event in after where !before.contains(event) {
            sets[set, default: [:]][event] = (reps, isCorrection)
        }
    }
    mutating func tookBack(_ set: LiftSession.Set) { for event in set.logs { sets[set.id]?[event] = nil } }

    func check(_ lift: LiftSession, _ comment: Comment) {
        let all = lift.exercises.flatMap(\.sets)
        let done = Set(sets.filter { !$0.value.isEmpty }.keys)
        #expect(Set(all.filter { $0.state == .done }.map(\.id)) == done, comment)
        #expect(all.count == Set(all.map(\.id)).count, comment)
        for set in all where set.state == .done {
            let logs = Array(sets[set.id, default: [:]].values)
            let corrections = logs.filter(\.isCorrection)
            let reps = (corrections.isEmpty ? logs : corrections).map(\.reps)
            #expect(reps.contains(set.result?.reps ?? -1), comment)
            // Nobody is asked about a set that was tapped once.
            if set.secondLog != nil { #expect(logs.count { !$0.isCorrection } > 1, comment) }
        }
    }
}

/// The user taps whatever they like on either device, while the link and the apps do their worst.
@Test(arguments: 0..<10)
func noSetIsLostOrDoubled(seed: Int) async throws {
    let two = try await TwoDevices(seed: seed)
    var diary = Diary()
    two.watch.offset = [0, 2, -3, 45, -200][seed % 5]
    let first = two.dice.rolls(50) ? two.phone : two.watch
    try two.start(on: first)
    let id = try #require(first.lift?.id)
    try two.meet()
    #expect(two.phone.lift?.id == id && two.watch.lift?.id == id)

    func log(_ set: LiftSession.Set, on device: LiftDevice) throws {
        let reps = device.flow.reps(of: set)
        let before = try device.saved(id)?.exercises.flatMap(\.sets).first { $0.id == set.id }?.logs ?? []
        let isCutOff = two.dice.rolls(3)
        guard try device.tap(at: two.clock, isCutOff: isCutOff, { try $0.log(set, now: $1) }) else { return }
        let after = try device.saved(id)?.exercises.flatMap(\.sets).first { $0.id == set.id }?.logs ?? []
        // It was on the screen as a set to do, so now it is done, whoever logged it.
        #expect(!after.isEmpty)
        diary.logged(set.id, reps, isCorrection: false, before, after)
        two.note(device, "logs \(set.id.text.suffix(4)) × \(reps)\(isCutOff ? ", cut off" : "")")
    }

    for _ in 0..<70 {
        let device = two.dice.rolls(50) ? two.phone : two.watch
        let other = two.other(device)
        switch Int.random(in: 0..<100, using: &two.dice) {
        case 0..<38:
            if let set = device.flow.current { try log(set, on: device) }
        case 38..<52:
            // The same set on both, within a second or two.
            guard let set = device.flow.current, let shown = other.flow.current, set.id == shown.id else {
                break
            }
            try log(set, on: device)
            two.clock += .random(in: 0..<2, using: &two.dice)
            if two.dice.rolls(50) { try two.someArrives() }
            try log(shown, on: other)
        case 52..<58:
            // The finger is on its way while the screen changes.
            guard let shown = device.flow.current else { break }
            device.isDrawn = two.dice.rolls(50)
            try two.someArrives()
            try log(shown, on: device)
            device.isDrawn = true
            try device.load(at: two.clock)
        case 58..<64:
            guard case let last = device.flow.lift?.lastLogged, device.flow.canUndo else { break }
            let isSkip = if case .skipped = device.flow.screen { true } else { false }
            guard try device.tap(at: two.clock, { try $0.undo(last, now: $1) }) else { break }
            if let last, !isSkip { diary.tookBack(last) }
            two.note(device, "undoes \(isSkip ? "the skip" : String(last?.id.text.suffix(4) ?? ""))")
        case 64..<70:
            guard let last = device.flow.lift?.lastLogged else { break }
            let reps = Int.random(in: 1...12, using: &two.dice)
            guard try device.tap(at: two.clock, { try $0.setReps(reps, of: last, now: $1) }) else { break }
            let after = try device.saved(id)?.exercises.flatMap(\.sets).first { $0.id == last.id }?.logs ?? []
            diary.logged(last.id, reps, isCorrection: true, last.logs, after)
            two.note(device, "corrects \(last.id.text.suffix(4)) to \(reps)")
        case 70..<75:
            guard let set = device.flow.current else { break }
            let reps = Int.random(in: 1...12, using: &two.dice)
            try device.tap(at: two.clock) { $0.planReps(reps, of: set, now: $1) }
        case 75..<79:
            guard let set = device.flow.current, let old = set.weight else { break }
            let weight = Weight(milli: old.milli + 5_000, unit: old.unit)
            try device.tap(at: two.clock) { try $0.setWeight(weight, of: set, now: $1) }
        case 79..<82:
            guard let next = device.flow.others.randomElement(using: &two.dice) else { break }
            try device.tap(at: two.clock) { $0.doFirst(next, now: $1) }
        case 82..<84:
            guard let set = device.flow.current else { break }
            try device.tap(at: two.clock) { try $0.skipExercise(of: set, now: $1) }
            two.note(device, "skips")
        case 84..<87:
            guard let old = device.flow.resumable.randomElement(using: &two.dice) else { break }
            try device.tap(at: two.clock) { try $0.resume(old, now: $1) }
            two.note(device, "resumes")
        case 87..<89: try device.tap(at: two.clock) { try $0.addSet(now: $1) }
        case 89..<92: if device.flow.current != nil { try device.tap(at: two.clock) { try $0.goNow($1) } }
        case 92..<95: try device.restart(at: two.clock)
        case 95: try device.tap(at: two.clock) { try $0.finish(now: $1) }
        default: two.isConnected.toggle()
        }
        try two.someArrives()
        try two.wait([0.3, 2, 100].randomElement(using: &two.dice)!)
    }
    try two.meet()
    let story = Comment(rawValue: two.story.joined(separator: "\n"))
    let lift = try #require(try two.phone.saved(id))
    if diary.sets.values.contains(where: { !$0.isEmpty }) { diary.check(lift, story) }
    try two.expectTheSame(story)
}

/// Both start today's lift while they are apart. Each set that the user did is in the one lift that is left of it.
@Test(arguments: 0..<8)
func twoStartsBecomeOneLift(seed: Int) async throws {
    let two = try await TwoDevices(seed: seed)
    two.watch.offset = [0, 5, -20][seed % 3]
    two.isConnected = false
    try two.start(on: two.phone)
    two.clock += .random(in: 1..<300, using: &two.dice)
    try two.start(on: two.watch)
    let meets = Int.random(in: 1..<10, using: &two.dice)
    var done: [String: Int] = [:]
    func slot(_ set: LiftSession.Set, _ device: LiftDevice) throws -> String {
        try #require(device.flow.exercise(of: set)).plan.slot.id
    }
    for step in 0..<14 {
        try two.wait(.random(in: 90..<200, using: &two.dice))
        if step >= meets { two.isConnected = true }
        try two.someArrives()
        let device = two.dice.rolls(50) ? two.phone : two.watch
        let other = two.other(device)
        two.clock += 2
        guard let set = device.flow.current, let place = Optional(try slot(set, device)),
            try device.tap(at: two.clock, { try $0.log(set, now: $1) })
        else { continue }
        done[place, default: 0] += 1
        two.note(device, "logs \(set.role) of \(place.suffix(2))")
        // The same set, on the other one as well.
        if two.dice.rolls(30), let shown = other.flow.current, shown.role == set.role,
            try slot(shown, other) == place
        {
            two.clock += 1
            try other.tap(at: two.clock) { try $0.log(shown, now: $1) }
            two.note(other, "logs it too")
        }
    }
    try two.meet()
    let story = Comment(rawValue: two.story.joined(separator: "\n"))
    let lifts = try two.phone.store.read { try $0.lifts() }
    #expect(lifts.count == 1, story)
    let id = try #require(lifts.first?.id)
    // Two sets that were logged as the same one, because the first log hadn't arrived yet. The app asks about each, and
    // here the user says what is true: that was another set.
    var questions = 0
    while let twice = try two.phone.saved(id)?.exercises.flatMap(\.sets).first(where: { $0.secondLog != nil })
    {
        questions += 1
        try #require(questions < 14, story)
        two.clock += 2
        #expect(
            try two.phone.tap(at: two.clock) { try $0.settle(twice, wasAnotherSet: true, now: $1) }, story)
    }
    try two.meet()
    let lift = try #require(try two.phone.saved(id))
    let there = Dictionary(
        uniqueKeysWithValues: lift.exercises.map { ($0.plan.slot.id, $0.sets.count { $0.state == .done }) })
    #expect(there.filter { $0.value > 0 } == done, story)
    try two.expectTheSame(story)
}
