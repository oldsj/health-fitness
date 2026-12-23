import Foundation
import Testing

@testable import Store

private let today = day("2026-03-04")
private let stopPain = 7

/// The user does random things on two or three devices. Their clocks are wrong, messages and receipts
/// get lost, arrive late or twice, old files are imported and apps are killed.
///
/// The test keeps its own list of what the user reported, and of what they were shown when they took
/// it back. That list travels with the records, so it says what each device has to know:
///
/// - A sign that was never taken back is on, on every device that heard of it, after every step.
/// - No device offers a run while it knows such a sign.
/// - In the end every device agrees with the list. Reopening brings back what closing took.
@Test(arguments: 0..<60) func nothingTheUserSaidIsLost(seed: Int) throws {
    var world = try World(seed)
    for step in 0..<110 { try world.step(step) }
    try world.finish()
}

/// Where a sign was reported: in a day, a sore spot or a check-in.
private struct Place: Hashable {
    let record: RecordID
    let sign: String
}

/// What someone who has some of the records knows. Each report has a number.
private struct Known {
    var reports: [Place: Set<Int>] = [:]
    /// Taken back for good.
    var gone: [Place: Set<Int>] = [:]
    /// Taken back by closing the sore spot.
    var closed: [Place: Set<Int>] = [:]

    subscript(_ record: RecordID) -> Known {
        Known(
            reports: reports.filter { $0.key.record == record },
            gone: gone.filter { $0.key.record == record },
            closed: closed.filter { $0.key.record == record })
    }
    mutating func add(_ other: Known) {
        reports.merge(other.reports) { $0.union($1) }
        gone.merge(other.gone) { $0.union($1) }
        closed.merge(other.closed) { $0.union($1) }
    }
    /// The reports that are on in a place. `open` has the IDs of the sore spots that aren't closed, and
    /// of their check-ins.
    func on(_ place: Place, open: Set<RecordID>) -> Set<Int> {
        let left = reports[place, default: []].subtracting(gone[place, default: []])
        return open.contains(place.record) ? left : left.subtracting(closed[place, default: []])
    }
    func on(open: Set<RecordID>) -> Set<Place> {
        Set(reports.keys.filter { !on($0, open: open).isEmpty })
    }
}

private struct Message {
    let from: Int
    let to: Int
    let record: Record
    let known: Known
}

/// What was on a screen that is still open, and the list as it was then.
private struct Screen {
    let checks: [Saved<PainCheck>]
    let issues: [Saved<PainIssue>]
    let feels: [OpenReport]
    let known: Known
    let open: Set<RecordID>
}

private struct World {
    var random: SeededRandom
    let folder: TestFolder
    let roles: [Store.Role]
    var devices: [Store]
    var clockErrors: [Double] = []
    /// Everything goes through device 0, as with a phone.
    let links: [(from: Int, to: Int)]
    var known: [Known]
    var number = 0
    var late: [Message] = []
    var receipts: [Message] = []
    var files: [(data: Data, known: Known)] = []
    var screens: [Screen] = []
    /// Picks whose inputs were read a while ago.
    var slow: [(device: Int, pick: Pick)] = []
    var now = at("04T07:00")

    init(_ seed: Int) throws {
        random = SeededRandom(seed)
        folder = try TestFolder()
        roles = Array([Store.Role.phone, .watch, .phone].prefix(2 + seed % 2))
        let folder = folder
        devices = try roles.enumerated().map { try folder.store("device-\($0)", as: $1) }
        links = roles.indices.dropFirst().flatMap { [(0, $0), ($0, 0)] }
        known = roles.map { _ in Known() }
        for _ in roles { clockErrors.append(Double.random(in: -7200...7200, using: &random)) }
        for (from, to) in links {
            let peer = devices[to].deviceID
            try devices[from].write(now: at("04T06:00")) {
                try $0.connect(to: peer, sending: Set(Kind.allCases))
            }
        }
    }

    mutating func report(_ device: Int, _ record: RecordID, _ sign: String) {
        number += 1
        known[device].reports[Place(record: record, sign: sign), default: []].insert(number)
    }

    /// Runs a change that `Store` may refuse. Then nothing has happened.
    func isDone(_ change: () throws -> Void) throws -> Bool {
        do {
            try change()
            return true
        } catch StoreError.refused { return false }
    }

    mutating func step(_ step: Int) throws {
        let device = Int.random(in: devices.indices, using: &random)
        let store = devices[device]
        now = at("04T07:00").addingTimeInterval(Double(step * 60) + clockErrors[device])
        let now = now
        switch Int.random(in: 0..<16, using: &random) {
        case 0, 1, 2: try checkIn(device)
        case 3:
            let issues = try store.read { try $0.issues(stopPain: stopPain) }
            screens.append(
                Screen(
                    checks: try store.read { reader in
                        try issues.flatMap { try reader.painChecks(issue: $0.id) }
                    }, issues: issues, feels: try store.read { try $0.openReports() }, known: known[device],
                    open: try open(device)))
        case 4:
            try store.write(now: now) { try $0.reportEmergency("chest_pain", on: today) }
            report(device, DayFeel.id(day: today), "chest_pain")
        case 5:
            let feel = [DayFeel.Feel.fine, .ill].randomElement(using: &random)!
            try store.write(now: now) { try $0.saveFeel(feel, on: today) }
            if feel == .ill { report(device, DayFeel.id(day: today), "ill") }
        case 6: try takeBack(device)
        case 7: try openIssue(device)
        case 8: try close(device)
        case 9: try reopen(device)
        case 10: try useFile(device)
        case 11, 12, 13: try send()
        case 14: try work(device)
        default:
            // The app was killed.
            devices[device] = try folder.store("device-\(device)", as: roles[device])
        }
        for index in devices.indices { try check(index) }
    }

    mutating func checkIn(_ device: Int) throws {
        let store = devices[device]
        let screen = random.chance(0.5) ? screens.randomElement(using: &random) : nil
        let shown = screen?.checks.randomElement(using: &random)
        let issues = try store.read { try $0.issues(stopPain: stopPain) }
        guard let issue = shown?.body.issueID ?? issues.randomElement(using: &random)?.id else { return }
        let ticked = Set(["limp_walking", "pop"].filter { _ in random.chance(0.35) })
        let level = random.chance(0.2) ? 8 : 1
        let now = now
        var id: RecordID!
        try store.write(now: now) {
            id = try $0.savePainCheck(
                issue: issue, day: today, moment: .morning, thisMorning: level, signs: ticked, shown: shown,
                today: today)
        }
        if let screen, let shown {
            for sign in ["limp_walking", "pop"] where !ticked.contains(sign) {
                take(back: Place(record: shown.id, sign: sign), screen, device)
            }
        }
        for sign in ticked { report(device, id, sign) }
    }

    /// Only what the device holds can be taken back on it.
    mutating func take(back place: Place, _ screen: Screen, _ device: Int, closing: Bool = false) {
        let reports = screen.known.on(place, open: screen.open).intersection(
            known[device].reports[place, default: []])
        if closing {
            known[device].closed[place, default: []].formUnion(reports)
        } else {
            known[device].gone[place, default: []].formUnion(reports)
        }
    }

    mutating func takeBack(_ device: Int) throws {
        guard let screen = screens.randomElement(using: &random),
            let shown = screen.feels.randomElement(using: &random)
        else { return }
        let sign = if case .emergency(let name) = shown.what { name } else { "ill" }
        let reason: Report.Reason = random.chance(0.5) ? .mistake : shown.what == .ill ? .passed : .doctor
        let (store, now) = (devices[device], now)
        let done = try isDone {
            try store.write(now: now) {
                try $0.takeBack([shown], because: reason, undoMinutes: 10, today: today)
            }
        }
        if done { take(back: Place(record: DayFeel.id(day: shown.day), sign: sign), screen, device) }
    }

    mutating func openIssue(_ device: Int) throws {
        guard roles[device] == .phone else { return }
        let area = ["knee", "calf"].randomElement(using: &random)!
        let signs = Set(["gave_way"].filter { _ in random.chance(0.4) })
        var id: RecordID!
        try devices[device].write(now: now) {
            id = try $0.openIssue(PainIssue(area: area, tissue: .joint, openedOn: today), signs: signs)
        }
        for sign in signs { report(device, id, sign) }
    }

    mutating func close(_ device: Int) throws {
        let (store, now) = (devices[device], now)
        guard roles[device] == .phone, let screen = screens.randomElement(using: &random),
            let shown = screen.issues.randomElement(using: &random)
        else { return }
        let checks = screen.checks.filter { $0.body.issueID == shown.id }
        let done = try isDone {
            try store.write(now: now) {
                try $0.closeIssue(
                    shown.id, shown: shown.body, checks: checks, stopPain: stopPain, today: today)
            }
        }
        guard done else { return }
        for place in screen.known.reports.keys where ([shown.id] + checks.map(\.id)).contains(place.record) {
            take(back: place, screen, device, closing: true)
        }
    }

    mutating func reopen(_ device: Int) throws {
        guard roles[device] == .phone,
            let issue = try devices[device].read({ try $0.issues(stopPain: stopPain) })
                .randomElement(using: &random)
        else { return }
        try devices[device].write(now: now) { try $0.reopenIssue(issue.id) }
    }

    mutating func useFile(_ device: Int) throws {
        if random.chance(0.5) {
            files.append((try devices[device].export(), known[device]))
        } else if let file = files.randomElement(using: &random) {
            try devices[device].importFile(file.data)
            known[device].add(file.known)
        }
    }

    // MARK: Messages

    func messages(_ from: Int, _ to: Int) throws -> [Message] {
        let peer = devices[to].deviceID
        return try devices[from].read { try $0.unsent(to: peer) }.map {
            Message(from: from, to: to, record: $0, known: known[from][$0.id])
        }
    }

    mutating func deliver(_ message: Message) throws {
        try devices[message.to].merge([message.record], from: devices[message.from].deviceID, now: now)
        known[message.to].add(message.known)
    }

    func confirm(_ message: Message) throws {
        let peer = devices[message.to].deviceID
        try devices[message.from].write(now: now) {
            try $0.confirm([Receipt(for: message.record)], from: peer)
        }
    }

    mutating func send() throws {
        let link = links.randomElement(using: &random)!
        for message in try messages(link.from, link.to) where random.chance(0.6) {
            if random.chance(0.2) { late.append(message) }
            guard random.chance(0.8) else { continue }
            try deliver(message)
            if random.chance(0.5) { try confirm(message) } else { receipts.append(message) }
        }
        if let old = late.randomElement(using: &random) { try deliver(old) }
        if random.chance(0.5), let old = receipts.randomElement(using: &random) { try confirm(old) }
    }

    // MARK: Picks

    /// What the app does after something changed: work out the states and make a pick. Sometimes it is
    /// stopped halfway, or is slow and saves the pick later.
    mutating func work(_ device: Int) throws {
        let (store, now) = (devices[device], now)
        try store.write(now: now) { writer in
            for due in try writer.reader.painStatesDue() {
                guard let issue = try writer.reader.issue(due.issueID, stopPain: stopPain)?.body else {
                    continue
                }
                let checks = try writer.reader.painChecks(issue: due.issueID).map(\.body)
                let isStopped =
                    issue.closedOn == nil
                    && (!issue.signs.on.isEmpty
                        || checks.contains {
                            $0.signs?.on.isEmpty == false || ($0.thisMorning?.value ?? 0) >= stopPain
                        })
                let state = PainStateChange(
                    fromDay: today, state: isStopped ? .stop : .managed, rule: "r", engineVersion: "1")
                try writer.savePainStates([state], due: due)
            }
        }
        if random.chance(0.2) { return }
        let hasLastNight = random.chance(0.5)
        let pick = try store.read { reader in
            let mustRest =
                try !reader.openReports().isEmpty
                || reader.issues(stopPain: stopPain).contains {
                    try reader.painStates(issue: $0.id).last?.state == .stop
                }
            return Pick(
                day: today, kind: mustRest ? .rest : .runEasy, output: .null, engineVersion: "1",
                configVersion: 1, madeOn: .phone, hasLastNight: hasLastNight,
                inputCounter: try reader.inputCounter())
        }
        if random.chance(0.3) {
            slow.append((device, pick))
        } else {
            try store.write(now: now) { try $0.savePick(pick, inputs: .null) }
        }
        if let old = slow.randomElement(using: &random), old.device == device {
            try store.write(now: now) { try $0.savePick(old.pick, inputs: .null) }
        }
    }

    // MARK: Checks

    /// Which signs this device has on, by its own readers.
    func on(_ device: Int) throws -> Set<Place> {
        try devices[device].read { reader in
            var places: Set<Place> = []
            for issue in try reader.issues(stopPain: stopPain) {
                let checks = try reader.painChecks(issue: issue.id)
                let signs =
                    issue.body.signs.on.map { Place(record: issue.id, sign: $0) }
                    + checks.flatMap { check in
                        (check.body.signs?.on ?? []).map { Place(record: check.id, sign: $0) }
                    }
                if issue.body.closedOn != nil { #expect(signs.isEmpty) }
                places.formUnion(signs)
            }
            for open in try reader.openReports() {
                let sign = if case .emergency(let name) = open.what { name } else { "ill" }
                places.insert(Place(record: DayFeel.id(day: open.day), sign: sign))
            }
            return places
        }
    }

    /// The sore spots here that aren't closed, and their check-ins.
    func open(_ device: Int) throws -> Set<RecordID> {
        try devices[device].read { reader in
            let closed = Set(
                try reader.saved(PainIssue.self).filter { $0.body.closedOn != nil }.map(\.id))
            let issues = try reader.saved(PainIssue.self).map(\.id)
            let checks = try reader.saved(PainCheck.self).filter { !closed.contains($0.body.issueID) }
            return Set(issues + checks.map(\.id)).subtracting(closed)
        }
    }

    func check(_ device: Int) throws {
        let on = known[device].on(open: try open(device))
        let orphans = try devices[device].read { reader in
            // The sore spot of these check-ins hasn't arrived.
            let issues = Set(try reader.issues(stopPain: stopPain).map(\.id))
            return Set(
                try reader.saved(PainCheck.self).filter { !issues.contains($0.body.issueID) }.map(\.id))
        }
        let missing = on.filter { !orphans.contains($0.record) }.subtracting(try self.on(device))
        #expect(missing.isEmpty, "device \(device)")
        let offer = try devices[device].read { try $0.pickToOffer(on: today)?.body.kind }
        if !on.isEmpty { #expect(offer != .runEasy, "device \(device)") }
    }

    mutating func finish() throws {
        func sendAll(_ world: inout World) throws {
            for _ in 0..<6 {
                for (from, to) in world.links {
                    for message in try world.messages(from, to) {
                        try world.deliver(message)
                        try world.confirm(message)
                    }
                }
            }
            for (from, to) in world.links { #expect(try world.messages(from, to).isEmpty) }
            for index in world.devices.indices {
                #expect(try world.devices[index].export() == world.devices[0].export())
                try world.check(index)
            }
        }
        now = at("04T12:00")
        try sendAll(&self)
        now = at("04T13:00")
        for issue in try devices[0].read({ try $0.issues(stopPain: stopPain) }) {
            try devices[0].write(now: now) { try $0.reopenIssue(issue.id) }
        }
        try sendAll(&self)
        for index in devices.indices {
            #expect(
                try devices[index].read { try $0.issues(stopPain: stopPain) }.allSatisfy {
                    $0.body.closedOn == nil
                })
            #expect(try on(index) == known[index].on(open: open(index)))
        }
    }
}
