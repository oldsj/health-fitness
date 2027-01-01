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
        records = try side.unsent(now: clock + offset)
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
        let messages = try side.messages(with: outcome.records, now: clock + offset)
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

    /// One device has another plan for each workout: one exercise more at the start, and one fewer at the end.
    func changePlan(on device: LiftDevice) throws {
        try device.store.write(now: clock + device.offset) { writer in
            var workouts = try writer.reader.workouts()
            for index in workouts.indices {
                let there = workouts[index].workout.slots.map(\.exerciseID)
                let new = [InventedLifts.legPress, InventedLifts.plank].first { !there.contains($0.text) }
                workouts[index].workout.slots.removeLast()
                workouts[index].workout.slots.insert(
                    LiftSlot(
                        id: RecordID.new().text, exerciseID: try #require(new).text, trackID: "",
                        target: RepTarget(10), scheme: .straight(sets: 2)), at: 0)
            }
            try writer.saveRoutine(workouts)
        }
        try device.load(at: clock)
    }

    /// What the app asks about.
    func questions(on device: LiftDevice, _ lift: RecordID) throws -> [LoggedTwice] {
        let clocks = device.file.state.lifting?.clocks
        return try device.saved(lift)?.loggedTwice(clocks, on: device.store.deviceID).toAsk ?? []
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
        for device in both { #expect(try device.side.unsent(now: clock + device.offset).isEmpty, comment) }
        guard let live = lifts[0].first(where: { $0.state == .live }) else { return }
        #expect(phone.lift == live && watch.lift == live, comment)
        #expect(phone.flow.screen == watch.flow.screen, comment)
        #expect(phone.flow.planned == watch.flow.planned && phone.flow.done == watch.flow.done, comment)
        for device in both { #expect(device.flow.inStep(at: clock + device.offset) == .together, comment) }
    }
}

// MARK: Anything can happen

/// What the user did, kept apart from the apps: for each set the logs that they didn't take back, and the corrections with
/// the log that they are about.
private struct Diary {
    var logs: Set<RecordID> = []
    var corrections: [RecordID: (log: LiftSession.Log, tapped: RecordID?, reps: Int)] = [:]
    /// The set that each log was for, also if it was taken back.
    var tapped: [RecordID: RecordID] = [:]

    /// While nobody knows whether two taps are one set, only the later one goes, with what corrected that.
    mutating func tookBack(_ set: LiftSession.Set, _ unsure: [LiftSession.Unsure]) {
        let pairs = unsure.map { [$0.first.id, $0.second.id] }.filter(Set(set.logs).isSuperset)
        if let last = set.logs.last(where: pairs.joined().contains) {
            logs.remove(last)
            for event in set.logs where corrections[event]?.log.id == last { corrections[event] = nil }
            return
        }
        logs.subtract(set.logs)
        for event in set.logs { corrections[event] = nil }
    }

    func check(_ lift: LiftSession, _ comment: Comment) {
        let all = lift.exercises.flatMap(\.sets)
        #expect(all.count == Set(all.map(\.id)).count, comment)
        // Each log is there, in one place. And what one device logged are that many sets.
        #expect(Set(lift.logged.map(\.id)) == logs && lift.logged.count == logs.count, comment)
        for (_, own) in Dictionary(grouping: lift.logged, by: \.device) {
            #expect(Set(own.map(\.set)).count == own.count, comment)
        }
        // A correction goes with its log. If that was taken back, it is all there is of the set.
        let corrected = corrections.values.map { (log, tapped, reps) in
            let home = lift.logged.first { $0.id == log.id }?.set
            let set = home ?? (lift.exercise(of: log.set) == nil ? tapped : log.set)
            return (isLogged: home != nil, set: set, reps: reps)
        }
        for set in all {
            let own = lift.logged.filter { $0.set == set.id }
            let about = corrected.filter { $0.set == set.id }
            #expect((set.state == .done) == (!own.isEmpty || !about.isEmpty), comment)
            guard let reps = set.result?.reps else { continue }
            let valid = about.filter { $0.isLogged || own.isEmpty }.map(\.reps)
            #expect((valid.isEmpty ? own.map(\.result.reps) : valid).contains(reps), comment)
        }
        // Nobody is asked about a set that was tapped once.
        for pair in lift.unsure { #expect(pair.first.device != pair.second.device, comment) }
    }
}

/// The user taps whatever they like on either device, while the link and the apps do their worst.
@Test(arguments: 0..<5)
func noSetIsLostOrDoubled(seed: Int) async throws {
    let two = try await TwoDevices(seed: seed)
    var diary = Diary()
    two.watch.offset = [0, 2, -3, 45, -200][seed % 5]
    let first = two.dice.rolls(50) ? two.phone : two.watch
    try two.start(on: first)
    let id = try #require(first.lift?.id)
    try two.meet()
    #expect(two.phone.lift?.id == id && two.watch.lift?.id == id)

    /// The events of this device that aren't in the diary yet.
    func new(on device: LiftDevice) throws -> [Saved<LiftEvent>] {
        try device.store.read { try $0.saved(LiftEvent.self) }.filter {
            $0.deviceID == device.store.deviceID && !diary.logs.contains($0.id)
                && diary.corrections[$0.id] == nil
        }
    }
    func log(_ set: LiftSession.Set, on device: LiftDevice) throws {
        let reps = device.flow.reps(of: set)
        let before = Set(try new(on: device).map(\.id))
        let isCutOff = two.dice.rolls(3)
        guard try device.tap(at: two.clock, isCutOff: isCutOff, { try $0.log(set, now: $1) }) else { return }
        // It was on the screen as a set to do, so now it is done, whoever logged it.
        #expect(try device.saved(id)?.logged.contains { $0.set == set.id } == true)
        for event in try new(on: device) where !before.contains(event.id) {
            if case .setLogged(let result) = event.body.what {
                #expect(result.reps == reps)
                diary.logs.insert(event.id)
                diary.tapped[event.id] = set.id
            }
        }
        two.note(device, "logs \(set.id.text.suffix(4)) × \(reps)\(isCutOff ? ", cut off" : "")")
    }

    for _ in 0..<45 {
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
            let unsure = device.flow.lift?.unsure ?? []
            guard try device.tap(at: two.clock, { try $0.undo(last, now: $1) }) else { break }
            if let last, !isSkip { diary.tookBack(last, unsure) }
            two.note(device, "undoes \(isSkip ? "the skip" : String(last?.id.text.suffix(4) ?? ""))")
        case 64..<70:
            guard let last = device.flow.lift?.lastLogged,
                let log = device.flow.lift?.logged.last(where: { $0.set == last.id && $0.at == last.loggedAt }
                )
            else { break }
            let reps = Int.random(in: 1...12, using: &two.dice)
            let before = Set(try new(on: device).map(\.id))
            guard try device.tap(at: two.clock, { try $0.setReps(reps, of: last, now: $1) }) else { break }
            for event in try new(on: device) where !before.contains(event.id) {
                if case .setEdited = event.body.what {
                    diary.corrections[event.id] = (log, diary.tapped[log.id], reps)
                }
            }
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
    if !diary.logs.isEmpty { diary.check(lift, story) }
    try two.expectTheSame(story)
}

/// What one real set was, however often and wherever it was tapped.
private struct RealSet: Equatable {
    let exercise: String
    let isWarmUp: Bool
    var logs: Set<RecordID> = []
    /// As they were corrected.
    var reps: Int?
}

/// The user lifts, with a phone and a watch that hear of each other late, in another order, twice or not at all. Both may
/// have started the lift, with plans that differ, and their clocks can be off by an hour. After each set the user taps on
/// one of them or on both. In the end each set counts once, or a question is open that leads to that.
func liftApart(seed: Int) async throws -> (two: TwoDevices, lift: RecordID) {
    let two = try await TwoDevices(seed: seed)
    two.watch.offset = .random(
        in: [-1...1, -20...20, -3_600...3_600].randomElement(using: &two.dice)!, using: &two.dice)
    let first = two.dice.rolls(50) ? two.phone : two.watch
    two.isConnected = false
    if two.dice.rolls(50) { try two.changePlan(on: two.dice.rolls(50) ? two.phone : two.watch) }
    try two.start(on: first)
    if two.dice.rolls(75) {
        two.clock += .random(in: 1..<300, using: &two.dice)
        try two.start(on: two.other(first))
    } else {
        try two.meet()
    }

    var real: [RealSet] = []
    func shown(_ device: LiftDevice) -> (set: LiftSession.Set, real: RealSet)? {
        guard let set = device.flow.current, let exercise = device.flow.exercise(of: set) else { return nil }
        return (set, RealSet(exercise: exercise.plan.exercise.id, isWarmUp: set.role == .warmup))
    }
    /// Which warm-up or work set of its exercise it is. In another plan it has another ID.
    func place(_ set: LiftSession.Set, _ device: LiftDevice) -> Int? {
        let sets = device.flow.exercise(of: set)?.sets.filter {
            ($0.role == .warmup) == (set.role == .warmup)
        }
        return sets?.firstIndex { $0.id == set.id }
    }
    /// The logs of this device that belong to no real set yet.
    func new(on device: LiftDevice) throws -> [RecordID] {
        let logs = try device.lift.flatMap { try device.saved($0.id) }?.logged ?? []
        return logs.filter { log in
            log.device == device.store.deviceID && !real.contains { $0.logs.contains(log.id) }
        }.map(\.id)
    }
    func tap(_ set: LiftSession.Set, on device: LiftDevice) throws -> [RecordID] {
        _ = try device.tap(at: two.clock) { try $0.log(set, now: $1) }
        return try new(on: device)
    }
    var isOver = false
    for _ in 0..<14 {
        // The rest, and the set itself.
        try two.wait(.random(in: two.dice.rolls(40) ? 18..<45 : 60..<200, using: &two.dice))
        if two.dice.rolls(20) { two.isConnected.toggle() }
        try two.someArrives()
        two.clock += 2
        let device = two.dice.rolls(50) ? two.phone : two.watch
        let other = two.other(device)
        guard device.lift?.state == .live, let (set, done) = shown(device) else { continue }
        let logs = try tap(set, on: device)
        guard !logs.isEmpty else { continue }
        real.append(done)
        real[real.count - 1].logs.formUnion(logs)
        two.note(device, "logs \(real.count): \(set.id.text.suffix(4))")
        if two.dice.rolls(20), done.isWarmUp == false, let last = device.flow.lift?.lastLogged {
            two.clock += 2
            let reps = Int.random(in: 1...12, using: &two.dice)
            if try device.tap(at: two.clock, { try $0.setReps(reps, of: last, now: $1) }) {
                real[real.count - 1].reps = reps
                two.note(device, "corrects it to \(reps)")
            }
        }
        // The same set on the other one as well, whichever set that one shows.
        if two.dice.rolls(50) {
            two.clock += .random(in: 0.5..<8, using: &two.dice)
            if two.dice.rolls(50) { try two.someArrives() }
            if other.lift?.state == .live, let (shown, same) = shown(other), same == done {
                // So late only if both showed the same one. Otherwise nobody can tell it from the next set.
                if two.dice.rolls(20), place(shown, other) == place(set, device) { two.clock += 40 }
                real[real.count - 1].logs.formUnion(try tap(shown, on: other))
                two.note(other, "logs it too: \(shown.id.text.suffix(4))")
            }
        }
        if !isOver, real.count > 8, two.dice.rolls(15) {
            two.clock += 3
            isOver = try device.tap(at: two.clock) { try $0.finish(now: $1) }
            two.note(device, "finishes")
        }
    }
    try two.meet()

    let story = Comment(
        rawValue: "seed \(seed), offset \(two.watch.offset)\n" + two.story.joined(separator: "\n"))
    let lifts = try two.phone.store.read { try $0.lifts() }
    try #require(lifts.count == 1, story)
    let id = lifts[0].id
    for count in 0... {
        let asked = try two.questions(on: two.phone, id)
        let there = try two.questions(on: two.watch, id)
        #expect(asked.count == there.count, story)
        guard let twice = asked.first else { break }
        try #require(count < 30, story)
        // The user knows, and says it on one of them or on both.
        let areOne = real.contains { $0.logs.isSuperset(of: [twice.first.id, twice.second.id]) }
        two.note(nil, "are one: \(areOne)")
        two.clock += 2
        for device in two.dice.rolls(50) ? two.both : [two.watch] {
            _ = try device.store.write(now: two.clock + device.offset) {
                try $0.settle(twice.first, twice.second, areOne: areOne, in: $0.reader.lift(id)!)
            }
        }
        try two.meet()
    }
    let lift = try #require(try two.phone.saved(id))
    #expect(lift.state == (isOver ? .finished : .live), story)
    let logs = Dictionary(uniqueKeysWithValues: lift.logged.map { ($0.id, $0.set) })
    #expect(Set(logs.keys) == real.reduce(into: []) { $0.formUnion($1.logs) }, story)
    let homes = real.map { Set($0.logs.compactMap { logs[$0] }) }
    #expect(homes.allSatisfy { $0.count == 1 } && Set(homes).count == real.count, story)
    #expect(lift.exercises.flatMap(\.sets).count { $0.state == .done } == real.count, story)
    for (home, real) in zip(homes, real) {
        let set = home.first.flatMap { home in lift.exercise(of: home)?.sets.first { $0.id == home } }
        #expect(set.map { ($0.role == .warmup) == real.isWarmUp } == true, story)
        #expect(set.flatMap { lift.exercise(of: $0.id) }?.plan.exercise.id == real.exercise, story)
        if let reps = real.reps { #expect(set?.result?.reps == reps, story) }
    }
    try two.expectTheSame(story)
    return (two, id)
}

/// In the last two, both are tapped for the same set 40 seconds apart, each not knowing of another set of the other one.
@Test(arguments: Array(0..<5) + [91, 176])
func everySetCountsOnceWhateverTheyHadHeard(seed: Int) async throws {
    let (two, id) = try await liftApart(seed: seed)
    let lift = try two.phone.saved(id)
    // The same events in any order, and some of them again, are the same lift.
    let records = try two.phone.store.read { try $0.records() }
    let isOfALift = { (record: Record) in record.kind == .liftEvent || record.kind == .answer }
    let folder = FileManager.default.temporaryDirectory.appending(path: "again-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let again = try Store(url: folder.appending(path: "app.sqlite"), as: .phone)
    _ = try again.write(now: now) { try $0.merge(records.filter { !isOfALift($0) }) }
    var left = (records + records).filter(isOfALift).shuffled(using: &two.dice)
    while !left.isEmpty {
        let some = left.suffix(.random(in: 1...12, using: &two.dice))
        left.removeLast(some.count)
        _ = try again.write(now: now) { try $0.merge(Array(some)) }
    }
    #expect(try again.read { try $0.lift(id) } == lift)
    #expect(try again.read { try $0.lifts() } == two.watch.store.read { try $0.lifts() })
}

// MARK: The same in Rust

/// Lifts with two starts, and what they are. `lifting.rs` on the server reads the same file.
private let twoStarts = URL(filePath: #filePath).appending(path: "../../../../../vectors/two-starts.json")

/// As much as the server's tools work out.
private func words(_ lift: LiftSession) -> JSON {
    let exercises = lift.exercises.compactMap { exercise -> JSON? in
        let sets = exercise.sets.filter { $0.role != .warmup }.compactMap(\.result)
        guard !sets.isEmpty else { return nil }
        return .object([
            "exercise": .string(exercise.plan.exercise.id),
            "sets": .array(
                sets.map { set in
                    .object([
                        "reps": .number(Double(set.reps)),
                        "milli": set.weight.map { .number(Double($0.milli)) } ?? .null,
                    ])
                }),
        ])
    }
    return .object([
        "id": .string(lift.id.text), "day": .string(lift.day.text), "start": .string(lift.startedAt.text),
        "end": lift.endedAt.map { .string($0.text) } ?? .null, "exercises": .array(exercises),
    ])
}

extension Record {
    fileprivate func isAnswer(_ question: String) -> Bool {
        guard kind == .answer, case .object(let fields)? = body else { return false }
        return fields["question"] == .string(question)
    }
}

/// With NEW_FIXTURES=1, for a change that is meant to read a lift in another way.
@Test(.enabled(if: ProcessInfo.processInfo.environment["NEW_FIXTURES"] != nil))
func makeLiftsWithTwoStarts() async throws {
    var lifts: [JSON] = []
    let count = ProcessInfo.processInfo.environment["NEW_FIXTURES"].flatMap(Int.init) ?? 1
    // In the first, one set was logged as two different ones.
    for seed in [21] + Array(0..<1_000) {
        guard lifts.count < max(3, count) else { break }
        let (two, id) = try await liftApart(seed: seed)
        guard let lift = try two.phone.saved(id), lift.starts.count == 2 else { continue }
        _ = try two.phone.store.write(now: two.clock) { try $0.finishLift(id) }
        // Some of the answers are still on their way.
        let records = try two.phone.store.read { try $0.records() }.filter { record in
            record.kind == .liftEvent
                || record.lift != nil && (record.isAnswer(Answer.sameLift) || !two.dice.rolls(30))
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "made-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try Store(url: folder.appending(path: "app.sqlite"), as: .phone)
        _ = try store.write(now: now) { try $0.merge(records) }
        let read = try #require(try store.read { try $0.lift(id) })
        lifts.append(.object(["records": .array(records.map(\.json)), "lift": words(read)]))
    }
    try Data(JSON.object(["lifts": .array(lifts)]).text.utf8).write(to: twoStarts.standardized)
}

@Test func liftsWithTwoStartsAreWhatTheServerReads() async throws {
    guard case .object(let file) = try JSON(parsing: Data(contentsOf: twoStarts.standardized)),
        case .array(let lifts)? = file["lifts"]
    else { throw StoreError.damaged("two-starts.json") }
    #expect(lifts.count >= 3)
    for case .object(let lift) in lifts {
        guard case .array(let records)? = lift["records"], case .object(let words)? = lift["lift"] else {
            continue
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "read-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try Store(url: folder.appending(path: "app.sqlite"), as: .phone)
        _ = try store.write(now: now) { try $0.merge(records.map { try Record(json: $0) }) }
        let id = try #require(words["id"].flatMap(RecordID.init(json:)))
        #expect(try store.read { try $0.lift(id) }.map(AppLogicTests.words) == .object(words))
    }
}
