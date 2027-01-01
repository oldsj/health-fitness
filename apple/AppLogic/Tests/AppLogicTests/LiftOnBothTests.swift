import Core
import Foundation
import Invented
import Testing

@testable import AppLogic
@testable import Store

// One lift on the phone and the watch: the cases with a name. `TwoDevicesTests` has everything else that can happen.

/// The lift is on both, and the first warm-up or set is on both screens.
private func bothLifting(startedOn first: KeyPath<TwoDevices, LiftDevice> = \.phone) async throws
    -> TwoDevices
{
    let two = try await TwoDevices()
    try two.start(on: two[keyPath: first])
    try two.meet()
    try two.wait(120)
    #expect(two.phone.flow.current != nil && two.phone.flow.current == two.watch.flow.current)
    return two
}

extension TwoDevices {
    fileprivate func set(_ id: RecordID, on device: LiftDevice) throws -> LiftSession.Set {
        try #require(device.lift?.exercise(of: id)?.sets.first { $0.id == id })
    }
    fileprivate var doneSets: Int {
        phone.lift?.exercises.flatMap(\.sets).count { $0.state == .done } ?? -1
    }
    /// To the first set that counts.
    fileprivate func skipWarmUps() throws {
        let set = try #require(phone.flow.current)
        try phone.tap(at: clock) { try $0.skipWarmUps(of: set, now: $1) }
        try meet()
        try wait(2)
        #expect(watch.flow.current.map { $0.role != .warmup } == true)
    }
}

// MARK: The same set on both

@Test(arguments: [true, false])
func twoTapsForOneSetAreOneSet(isApart: Bool) async throws {
    let two = try await bothLifting()
    let set = try two.log(on: two.phone)
    // Even if the other log is there already, the watch still has this set on its screen.
    two.watch.isDrawn = false
    if !isApart { try two.meet() }
    #expect(two.watch.flow.current?.id == set.id)
    two.clock += 0.5
    #expect(try two.watch.tap(at: two.clock) { try $0.log(set, now: $1) })
    two.watch.isDrawn = true
    try two.meet()
    #expect(two.doneSets == 1)
    #expect(try two.questions(on: two.watch, #require(two.watch.lift?.id)).isEmpty)
    #expect(two.phone.flow.current?.id != set.id)
    try two.expectTheSame("one set")
}

@Test func aTapForTheScreenBeforeNeverLogsTheNextSet() async throws {
    let two = try await bothLifting()
    let set = try two.log(on: two.phone)
    two.clock += 0.3
    try two.meet()
    // The set came in, so the watch shows the one after it. The finger was already on its way.
    let next = try #require(two.watch.flow.current)
    let logged = try two.set(set.id, on: two.watch)
    #expect(next.id != set.id && two.watch.flow.news?.what == .logged(logged))
    two.clock += 0.4
    #expect(try !two.watch.tap(at: two.clock) { try $0.log(next, now: $1) })
    #expect(try !two.watch.tap(at: two.clock) { try $0.goNow($1) })
    two.clock += 1.5
    #expect(try two.watch.tap(at: two.clock) { try $0.log(next, now: $1) })
    try two.meet()
    #expect(two.doneSets == 2)
}

@Test func undoOnlyTakesBackWhatTheUserSaw() async throws {
    let two = try await bothLifting()
    let first = try two.log(on: two.phone)
    try two.meet()
    try two.wait(100)
    // Apart: one takes the first set back while the other logs the second.
    let shown = try two.set(first.id, on: two.phone)
    try two.phone.tap(at: two.clock) { try $0.undo(shown, now: $1) }
    let second = try two.log(on: two.watch)
    try two.meet()
    for device in two.both {
        #expect(
            try two.set(first.id, on: device).state == .open && two.set(second.id, on: device).state == .done)
    }

    // Both log the third, and one takes back its own log before it hears of the other's. The set was done.
    try two.wait(100)
    let third = try #require(two.watch.flow.current)
    try two.log(on: two.watch)
    #expect(try two.phone.tap(at: two.clock) { try $0.log(third, now: $1) })
    two.clock += 3
    let own = try two.set(third.id, on: two.phone)
    #expect(try two.phone.tap(at: two.clock) { try $0.undo(own, now: $1) })
    try two.meet()
    #expect(try two.set(third.id, on: two.phone).state == .done)
    try two.expectTheSame("undo")
}

@Test(arguments: [true, false])
func theCorrectedRepsCountWhoeverWasLast(isPhoneLast: Bool) async throws {
    let two = try await bothLifting()
    try two.skipWarmUps()
    let set = try #require(two.watch.flow.current)
    if !isPhoneLast { try two.log(on: two.phone) }
    try two.log(on: two.watch)
    two.clock += 1
    let done = try two.set(set.id, on: two.watch)
    try two.watch.tap(at: two.clock) { try $0.setReps(3, of: done, now: $1) }
    if isPhoneLast { try two.log(on: two.phone) }
    try two.meet()
    #expect(try two.set(set.id, on: two.phone).result?.reps == 3)
    // Under the next set, it says whose reps they are.
    #expect(two.phone.flow.done?.count == 3 && two.phone.flow.done?.set.id == set.id)
    #expect(two.phone.flow.planned?.set.id != set.id && two.phone.flow.planned?.count != 3)
    try two.expectTheSame("reps")
}

@Test func aSetIsKeptWhenTheOtherSkipsItsExercise() async throws {
    let two = try await bothLifting()
    let set = try #require(two.phone.flow.current)
    try two.phone.tap(at: two.clock) { try $0.skipExercise(of: set, now: $1) }
    try two.log(on: two.watch)
    try two.meet()
    #expect(try two.set(set.id, on: two.phone).state == .done && two.doneSets == 1)
    try two.expectTheSame("skip")
}

// MARK: Before and after a set

@Test func whatIsChosenBeforeASetShowsOnBothAndLogsNothing() async throws {
    let two = try await bothLifting()
    try two.skipWarmUps()
    let set = try #require(two.phone.flow.current)
    let weight = Weight.lb(95)
    #expect(try two.phone.tap(at: two.clock) { $0.planReps(4, of: set, now: $1) })
    #expect(try two.phone.tap(at: two.clock) { try $0.setWeight(weight, of: set, now: $1) })
    try two.meet()
    #expect(two.watch.flow.planned?.count == 4 && two.watch.flow.current?.weight == weight)
    #expect(two.doneSets == 0)

    // The later one counts, also from a device whose clock is behind. It is there after a restart too.
    two.watch.offset = -600
    try two.watch.tap(at: two.clock) { $0.planReps(6, of: set, now: $1) }
    try two.watch.restart(at: two.clock)
    try two.meet()
    #expect(two.phone.flow.planned?.count == 6)
    try two.wait(10)
    let logged = try two.log(on: two.phone)
    try two.meet()
    let result = try two.set(logged.id, on: two.watch).result
    #expect(result?.reps == 6 && result?.weight == weight)
    // It was for that set only.
    #expect(two.watch.flow.planned.map { $0.count == $0.set.goal } == true)

    // The rest began with the set, on both.
    #expect(two.phone.flow.restStart(at: two.clock) == two.clock)
    if case .rest = two.watch.flow.screen {} else { Issue.record("No rest on the watch") }
    try two.wait(5)
    #expect(try two.phone.tap(at: two.clock) { try $0.goNow($1) })
    try two.meet()
    let shown = try #require(two.watch.flow.current)
    #expect(two.watch.flow.screen == .set(shown))

    let other = try #require(two.watch.flow.others.last)
    try two.watch.tap(at: two.clock) { $0.doFirst(other, now: $1) }
    try two.meet()
    #expect(two.phone.flow.exercise(of: two.phone.flow.current)?.id == other.id)
    try two.expectTheSame("chosen")
}

@Test func finishedOnOneIsFinishedOnBoth() async throws {
    let two = try await bothLifting()
    try two.skipWarmUps()
    let id = try #require(two.phone.lift?.id)
    try two.log(on: two.phone)
    try two.meet()
    try two.wait(100)
    // The watch is out of reach, and one more set is done there.
    let late = try two.log(on: two.watch)
    two.clock += 20
    #expect(try two.phone.tap(at: two.clock) { try $0.finish(now: $1) })
    #expect(two.phone.flow.screen == .summary)
    try two.meet()
    #expect(two.watch.lift == nil && two.watch.flow.news?.what == .finished)
    for device in two.both {
        let lift = try #require(try device.saved(id))
        #expect(lift.state == .finished && lift.doneSets == 2)
        #expect(lift.exercise(of: late.id)?.sets.first { $0.id == late.id }?.state == .done)
    }
}

/// Each device starts its own pick of the day. That is still one lift, whatever arrives first.
@Test(arguments: zip([true, false, false], [3_600.0, 0, -200]))
func startedOnBothItIsOneLift(isPhoneFirst: Bool, offset: Double) async throws {
    let two = try await TwoDevices()
    two.watch.offset = offset
    let device = isPhoneFirst ? two.phone : two.watch
    let other = two.other(device)
    for device in [device, other] {
        try two.start(on: device)
        try two.wait(5)
    }
    let plans = two.both.map { $0.lift?.start.plannedSessionID }
    #expect(plans.allSatisfy { $0 != nil } && plans[0] != plans[1])
    // Three sets, each tapped on both.
    for _ in 0..<3 {
        try two.wait(120)
        two.clock += 2
        for device in two.both { try two.log(on: device) }
    }
    // One by one, and each side answers only at the end.
    for (from, to) in [(device, other), (other, device)] {
        let messages = from.quick
        from.quick = []
        for message in messages { try to.receive(message, at: two.clock) }
        #expect(two.doneSets == 3)
    }
    try two.meet()
    #expect(try two.phone.store.read { try $0.lifts() }.count == 1)
    let id = try #require(two.phone.lift?.id)
    #expect(two.doneSets == 3 && two.watch.lift?.id == id)
    #expect(try two.questions(on: two.phone, id).isEmpty)
    try two.expectTheSame("one lift")
}

/// The phone was behind, and still showed the first set when the user did the second. No clock can tell, so they are asked,
/// also when the clocks are off by just that much.
@Test(arguments: zip([18.0, 40, 55, 200], [3_600.0, -40, 0, 0]))
func aSetThatMayBeAnotherIsAskedAbout(seconds: Double, offset: Double) async throws {
    let two = try await bothLifting()
    two.watch.offset = offset
    try two.skipWarmUps()
    let set = try two.log(on: two.watch)
    try two.wait(seconds)
    #expect(try two.phone.tap(at: two.clock) { try $0.log(set, now: $1) })
    try two.meet()
    let id = try #require(two.phone.lift?.id)
    #expect(try two.doneSets == 1 && two.questions(on: two.phone, id).count == 1)
    let twice = try #require(try two.questions(on: two.watch, id).first)
    #expect(twice.countAsOne)
    // Answered on both, not knowing of each other. That is the same as once.
    two.clock += 2
    for device in two.both {
        #expect(try device.tap(at: two.clock) { try $0.settle(twice, areOne: false, now: $1) })
    }
    try two.meet()
    #expect(try two.doneSets == 2 && two.questions(on: two.phone, id).isEmpty)
    try two.expectTheSame("two sets")
}

/// The phone skipped the same exercise, and its question why is still open when the stop from the watch comes in. Neither
/// the answer nor Undo takes that stop back.
@Test(arguments: [true, false])
func aStopForPainStaysWhileTheSkipIsExplained(isUndone: Bool) async throws {
    let two = try await bothLifting()
    let set = try #require(two.phone.flow.current)
    let exercise = try #require(two.phone.flow.exercise(of: set))
    #expect(try two.watch.tap(at: two.clock) { try $0.stopExercises([exercise], now: $1) })
    #expect(try two.phone.tap(at: two.clock) { try $0.skipExercise(of: set, now: $1) })
    try two.meet()
    two.clock += 2
    try two.phone.tap(at: two.clock) {
        isUndone ? try $0.undo(nil, now: $1) : try $0.explainSkip(.time, now: $1)
    }
    try two.meet()
    for device in two.both {
        #expect(device.lift?.exercises.first { $0.id == exercise.id }?.reason == .pain)
        #expect(device.flow.exercise(of: device.flow.current)?.id != exercise.id)
    }
    try two.expectTheSame("a stop for pain")
}

/// The watch still showed the first set when the second was tapped there too, some time after the phone. So the question is
/// about the second, and "two" never makes a third out of it.
@Test(arguments: [true, false])
func aLateTapOnTheOneBehindIsAboutTheNextSet(areOne: Bool) async throws {
    let two = try await bothLifting()
    try two.skipWarmUps()
    two.isConnected = false
    try two.log(on: two.phone)
    try two.wait(120)
    two.clock += 2
    let second = try two.log(on: two.phone)
    two.clock += 30
    try two.log(on: two.watch)
    try two.meet()
    let twice = try #require(two.phone.flow.loggedTwice)
    #expect(twice.first.set == second.id && twice.countAsOne && two.doneSets == 2)
    #expect(two.watch.flow.loggedTwice == twice)
    two.clock += 2
    #expect(try two.phone.tap(at: two.clock) { try $0.settle(twice, areOne: areOne, now: $1) })
    try two.meet()
    // If it wasn't the second, it may still be the first.
    #expect(two.doneSets == 2 && (two.watch.flow.loggedTwice == nil) == areOne)
    #expect((two.watch.lift?.countedOnce != nil) == areOne)
    try two.expectTheSame("the second set")
}

/// Both tapped the same set, and it may have been two. Undo takes back one tap at a time.
@Test(arguments: [true, false])
func undoOfASetThatBothLoggedTakesBackOneTap(isOnPhone: Bool) async throws {
    let two = try await bothLifting()
    try two.skipWarmUps()
    let set = try two.log(on: two.watch)
    try two.wait(40)
    #expect(try two.phone.tap(at: two.clock) { try $0.log(set, now: $1) })
    try two.meet()
    #expect(two.phone.flow.loggedTwice != nil)
    let device = isOnPhone ? two.phone : two.watch
    for left in [1, 0] {
        two.clock += 3
        let shown = device.lift?.lastLogged
        #expect(try device.tap(at: two.clock) { try $0.undo(shown, now: $1) })
        try two.meet()
        #expect(two.doneSets == left && two.phone.flow.loggedTwice == nil)
        // As long as it is done, nothing may be logged without "Start".
        for device in two.both {
            let isResting = if case .rest = device.flow.screen { true } else { false }
            #expect(isResting == (left == 1))
        }
    }
    #expect(two.watch.flow.current?.id == set.id)
    try two.expectTheSame("undo")
}

/// The watch showed the set after the one that the user had done, and they tapped there as well.
@Test func oneSetLoggedAsTwoIsAskedAbout() async throws {
    let two = try await bothLifting()
    try two.skipWarmUps()
    try two.log(on: two.phone)
    try two.meet()
    two.clock += 5
    try two.log(on: two.watch)
    try two.meet()
    let twice = try #require(two.phone.flow.loggedTwice)
    #expect(two.doneSets == 2 && !twice.countAsOne)
    // The question has just come up, so this was a tap for the screen before.
    #expect(try !two.phone.tap(at: two.clock) { try $0.settle(twice, areOne: true, now: $1) })
    two.clock += LoggedTwice.wait
    #expect(try two.phone.tap(at: two.clock) { try $0.settle(twice, areOne: true, now: $1) })
    // And this one for the answer.
    #expect(try !two.phone.tap(at: two.clock + 1) { try $0.goNow($1) })
    try two.meet()
    #expect(two.doneSets == 1 && two.watch.flow.loggedTwice == nil)
    try two.expectTheSame("one set")
}

/// Two can complete the exercise, and one can open it again. Then the device that it was answered on also goes on to the
/// next exercise, or back to the rest.
@Test(arguments: [true, false])
func theAnswerCanChangeWhatIsNext(areOne: Bool) async throws {
    let two = try await bothLifting()
    try two.skipWarmUps()
    let exercise = try #require(two.phone.flow.exercise(of: two.phone.flow.current))
    for _ in 0..<(exercise.sets.count { $0.state == .open } - 2) {
        try two.log(on: two.phone)
        try two.meet()
        try two.wait(600)
        // The next set has just come up by itself.
        two.clock += 2
    }
    let set = try two.log(on: two.phone)
    if areOne {
        try two.meet()
        two.clock += 5
        #expect(try two.watch.tap(at: two.clock) { try $0.goNow($1) })
        two.clock += 1
        try two.log(on: two.watch)
    } else {
        try two.wait(40)
        #expect(try two.watch.tap(at: two.clock) { try $0.log(set, now: $1) })
    }
    try two.meet()
    let twice = try #require(two.phone.flow.loggedTwice)
    two.clock += LoggedTwice.wait
    #expect(try two.phone.tap(at: two.clock) { try $0.settle(twice, areOne: areOne, now: $1) })
    try two.meet()
    for device in two.both {
        let isSame = device.flow.exercise(of: device.flow.current)?.id == exercise.id
        switch device.flow.screen {
        case .rest: #expect(areOne && isSame)
        // The one that hears of it may still have the page where the last reps can be corrected.
        case .set, .changeover: #expect(!areOne && !isSame)
        default: Issue.record("Not \(device.flow.screen)")
        }
    }
}

/// The phone finished the lift before the watch's sets came in. Nothing counts as one without a word then either, also once
/// the summary is gone.
@Test(arguments: [true, false])
func aSetThatComesInAfterTheEndIsAskedAboutToo(isClosed: Bool) async throws {
    let two = try await bothLifting()
    try two.skipWarmUps()
    let set = try two.log(on: two.watch)
    try two.wait(40)
    #expect(try two.phone.tap(at: two.clock) { try $0.log(set, now: $1) })
    // A second tap where the button was doesn't finish.
    #expect(try !two.phone.tap(at: two.clock + 1) { try $0.finish(now: $1) })
    two.clock += 5
    #expect(try two.phone.tap(at: two.clock) { try $0.finish(now: $1) })
    if isClosed {
        try two.phone.restart(at: two.clock)
        #expect(two.phone.lift == nil)
    }
    two.clock += 60
    try two.meet()
    #expect(two.watch.lift == nil && two.phone.flow.screen == .summary && two.doneSets == 1)
    let twice = try #require(two.phone.flow.loggedTwice)
    #expect(two.phone.flow.words(for: twice).what.hasSuffix("was logged on both, 40 seconds apart."))
    // Tomorrow it isn't in the way of the next lift.
    try two.phone.load(at: two.clock + 13 * 3_600)
    #expect(two.phone.lift == nil)
    try two.phone.load(at: two.clock)
    two.clock += 2
    #expect(try two.phone.tap(at: two.clock) { try $0.settle(twice, areOne: false, now: $1) })
    #expect(two.doneSets == 2 && two.phone.flow.loggedTwice == nil)
    // Once it is answered it doesn't come back.
    try two.phone.restart(at: two.clock)
    #expect(two.phone.lift == nil)
}

@Test func aSecondStartJoinsTheFirst() async throws {
    let two = try await TwoDevices()
    let next = try #require(two.watch.flow.next)
    try two.start(on: two.phone)
    let id = two.phone.lift?.id
    // It is in the watch's database, and its screen still has the button.
    for message in two.phone.records { _ = try two.watch.side.receive(message, now: two.clock) }
    try two.watch.tap(at: two.clock) { try $0.start(next, two.watch.pick, two.watch.known, now: $1) }
    #expect(two.watch.lift?.id == id)
    try two.meet()
    #expect(try two.phone.store.read { try $0.lifts() }.count == 1)
}

// MARK: In step

@Test func outOfStepIsWhatTheOtherHasNotConfirmed() async throws {
    let two = try await TwoDevices()
    try two.start(on: two.phone)
    #expect(two.phone.flow.inStep(at: two.clock + 60) == .alone)
    try two.meet()
    for device in two.both { #expect(device.flow.inStep(at: two.clock) == .together) }

    // Out of reach, but nothing is new: both still show the same.
    try two.wait(600)
    #expect(two.phone.flow.inStep(at: two.clock) == .together)

    let since = two.clock
    try two.log(on: two.phone)
    #expect(two.phone.flow.inStep(at: since + 2) == .catchingUp)
    #expect(two.phone.flow.inStep(at: since + 9) == .apart(since: since, behind: .other))
    // Also after the app was closed.
    try two.phone.restart(at: since + 9)
    #expect(two.phone.flow.inStep(at: since + 9) == .apart(since: since, behind: .other))

    // Of two sets only the second arrives. The watch knows that something is missing.
    two.phone.records = []
    two.phone.quick = []
    two.clock += 100
    try two.log(on: two.phone)
    for message in two.phone.quick { try two.watch.receive(message, at: two.clock) }
    #expect(two.watch.flow.inStep(at: two.clock + 9) == .apart(since: two.clock, behind: .this))
    try two.meet()
    for device in two.both { #expect(device.flow.inStep(at: two.clock + 60) == .together) }

    // The same for what is no event.
    let set = try #require(two.watch.flow.current)
    try two.watch.tap(at: two.clock) { $0.planReps(2, of: set, now: $1) }
    #expect(two.watch.flow.inStep(at: two.clock + 9) == .apart(since: two.clock, behind: .other))
    // It came in, and the answer got lost. It goes out again, and gets another one.
    for message in two.watch.quick { try two.phone.receive(message, at: two.clock) }
    (two.phone.records, two.phone.receipts, two.phone.quick) = ([], [], [])
    #expect(two.watch.flow.inStep(at: two.clock + 9) == .apart(since: two.clock, behind: .other))
    try two.meet()
    #expect(two.watch.flow.inStep(at: two.clock + 9) == .together)
}

// MARK: The reminder

@Test func onlyOneDeviceRemindsAfterASet() async throws {
    let two = try await bothLifting()
    try two.skipWarmUps()
    #expect(try two.watch.tap(at: two.clock) { try $0.setReminder(.tap, now: $1) })
    try two.log(on: two.phone)
    try two.meet()
    #expect(two.phone.flow.reminder == .tap)
    #expect(two.phone.flow.restToRemind != nil && two.watch.flow.restToRemind == nil)
    // The next set was logged on the watch, so that is where the user is. The phone takes its reminder back.
    try two.wait(20)
    let next = try #require(two.watch.flow.current)
    #expect(try two.watch.tap(at: two.clock) { try $0.log(next, now: $1) })
    try two.meet()
    #expect(two.phone.flow.restToRemind == nil && two.watch.flow.restToRemind != nil)
    // Longer, said on the phone: the watch reminds later.
    let exercise = try #require(two.phone.flow.exercise(of: two.phone.flow.current))
    let seconds = two.phone.flow.restSeconds(of: exercise) + LiftSession.restStep
    #expect(try two.phone.tap(at: two.clock) { try $0.setRest(seconds, of: exercise, now: $1) })
    try two.meet()
    #expect(two.watch.flow.restToRemind?.seconds == seconds)
    #expect(two.phone.flow.restSeconds(at: two.clock) == seconds)
    // Next was tapped, so nobody waits for the end of the rest.
    try two.wait(3)
    #expect(try two.phone.tap(at: two.clock) { try $0.goNow($1) })
    try two.meet()
    #expect(two.phone.flow.restToRemind == nil && two.watch.flow.restToRemind == nil)
}

// MARK: One workout in Health

/// Health as one device's app sees it: only its own workouts.
private actor OwnHealth: LiftHealth {
    private(set) var workouts: [UUID: WorkoutOfLift] = [:]
    private var lifts: [UUID: UUID] = [:]

    func record(_ lift: LiftSession) throws -> UUID {
        try save(
            lift: #require(UUID(uuidString: lift.id.text)), from: lift.startedAt.date,
            to: #require(lift.endedAt).date, version: 1)
    }
    func workouts(ofLift lift: UUID) -> [WorkoutOfLift] { workouts.values.filter { lifts[$0.id] == lift } }
    func save(lift: UUID, from start: Date, to end: Date, version: Int) -> UUID {
        let new = WorkoutOfLift(id: UUID(), end: end, version: version)
        (workouts[new.id], lifts[new.id]) = (new, lift)
        return new.id
    }
    func delete(_ ids: [UUID]) { for id in ids { workouts[id] = nil } }
    func isRated(_ workout: UUID) -> Bool { true }
    func rate(_ workout: UUID, effort: Double) {}
}

private enum Watch: CaseIterable {
    /// There is none, or it never answers.
    case none
    /// It records the lift and is there at the end.
    case records
    /// It records the lift, and the phone never heard of that until long after.
    case comesBackLater
    /// It said that it records the lift, and then its battery was empty.
    case neverSaves
    /// It had started the same lift by itself, out of reach, and records that one.
    case startedItsOwn
}

@Test(arguments: Watch.allCases)
private func aLiftIsOneWorkoutInHealth(watch: Watch) async throws {
    let two = try await TwoDevices()
    let (phone, own) = (OwnHealth(), OwnHealth())
    func run(_ time: Date) async throws {
        try await LiftsToHealth(two.phone.store, phone, two.phone.file).run(now: time)
        if watch != .none { try await LiftsToHealth(two.watch.store, own, two.watch.file).run(now: time) }
    }
    try two.start(on: two.phone)
    two.clock += 5
    if watch == .startedItsOwn { try two.start(on: two.watch) } else if watch != .none { try two.meet() }
    if watch != .none { try two.watch.file.noteRecording(of: #require(two.watch.lift)) }
    if watch == .records || watch == .neverSaves {
        try two.watch.tap(at: two.clock) { _, _ in .init() }
        try two.meet()
    }
    try two.wait(100)
    // Nobody taps in the same moment in which the screen goes on by itself.
    two.clock += 2
    for _ in 0..<8 {
        try two.log(on: two.phone)
        try two.wait(200)
        two.clock += 2
    }
    if watch == .startedItsOwn {
        // A lift with nothing but warm-ups isn't kept.
        let warmUp = try #require(two.watch.flow.current)
        #expect(try two.watch.tap(at: two.clock) { try $0.skipWarmUps(of: warmUp, now: $1) })
        two.clock += 2
        try two.log(on: two.watch)
    }
    let meetsFirst = watch == .records || watch == .neverSaves
    if meetsFirst { try two.meet() }
    #expect(try two.phone.tap(at: two.clock) { try $0.finish(now: $1) })
    if watch == .startedItsOwn {
        two.clock += 2
        #expect(try two.watch.tap(at: two.clock) { try $0.finish(now: $1) })
    }
    if meetsFirst { try two.meet() }
    try await LiftsToHealth(two.phone.store, phone, two.phone.file).run(now: two.clock)
    #expect(await phone.workouts.count == (meetsFirst ? 0 : 1))

    // The recording on the watch, at the end or once it is back.
    if watch != .none, watch != .neverSaves {
        if watch == .comesBackLater {
            two.clock += 3_600
            try two.meet()
        }
        let recorded = try #require(
            try two.watch.store.read { reader in try reader.lifts().last.flatMap { try reader.lift($0.id) } })
        try await LiftsToHealth(two.watch.store, own, two.watch.file).save(
            recorded, as: own.record(recorded), now: two.clock)
    }
    for hours in [0.0, 1, 30, 31, 32] {
        // A watch with an empty battery is back after the phone has stopped waiting.
        if watch != .none, watch != .neverSaves || hours > 30 { try two.meet() }
        if watch == .neverSaves, hours <= 30 {
            try await LiftsToHealth(two.phone.store, phone, two.phone.file).run(
                now: two.clock + hours * 3_600)
        } else {
            try await run(two.clock + hours * 3_600)
        }
    }
    let (onPhone, onWatch) = (await phone.workouts, await own.workouts)
    #expect(onPhone.count + onWatch.count == 1)
    #expect(onWatch.count == (watch == .none || watch == .neverSaves ? 0 : 1))
    let lifts = try two.phone.store.read { reader in try reader.lifts().compactMap { try reader.lift($0.id) }
    }
    #expect(
        lifts.count == 1
            && lifts.first?.healthID == (onPhone.keys.first ?? onWatch.keys.first).flatMap { RecordID($0) })
}

/// Both had started it. The watch finished its own and saved the recording, and the phone puts the two together before it
/// hears of that. The lift stays over, and nothing records it again.
@Test func aFinishStaysThatTheOtherHadNotHeardOf() async throws {
    let two = try await TwoDevices()
    let (phone, own) = (OwnHealth(), OwnHealth())
    try two.start(on: two.phone)
    try two.wait(5)
    try two.start(on: two.watch)
    let mine = try #require(two.watch.lift)
    try two.watch.file.noteRecording(of: mine)
    try two.wait(120)
    two.clock += 2
    for device in two.both { try two.log(on: device) }
    let warmUps = two.watch.flow.current.map { set in
        try? two.watch.tap(at: two.clock + 2) { try $0.skipWarmUps(of: set, now: $1) }
    }
    #expect(warmUps == true)
    try two.wait(120)
    two.clock += 2
    try two.log(on: two.watch)
    let early = two.watch.quick
    two.watch.quick = []
    two.clock += 2
    #expect(try two.watch.tap(at: two.clock) { try $0.finish(now: $1) })
    let done = try #require(try two.watch.saved(mine.id))
    try await LiftsToHealth(two.watch.store, own, two.watch.file).save(
        done, as: own.record(done), now: two.clock)

    for message in early { try two.phone.receive(message, at: two.clock) }
    #expect(two.phone.lift?.starts.count == 2 && two.phone.lift?.state == .live)
    try two.meet()
    for device in two.both {
        let lifts = try device.store.read { reader in
            try reader.lifts().compactMap { try reader.lift($0.id) }
        }
        #expect(lifts.map(\.state) == [.finished] && lifts[0].endedAt == done.endedAt)
        #expect(device.lift?.state != .live && lifts[0].starts.contains { $0.id == mine.id })
    }
    for hours in [0.0, 1, 30] {
        let time = two.clock + hours * 3_600
        try await LiftsToHealth(two.phone.store, phone, two.phone.file).run(now: time)
        try await LiftsToHealth(two.watch.store, own, two.watch.file).run(now: time)
        try two.meet()
    }
    #expect(await phone.workouts.isEmpty)
    #expect(await own.workouts.count == 1)
}

/// The watch may be opened again at any time, and another app may have its one workout by then.
@Test func theWatchTriesToRecordALiftFromThePhoneOnce() async throws {
    let two = try await bothLifting()
    let lift = try #require(two.watch.lift)
    #expect(!two.watch.file.hasTried(lift))
    try two.watch.file.noteTry(of: lift)
    try two.watch.restart(at: two.clock)
    #expect(two.watch.file.hasTried(lift))
}
