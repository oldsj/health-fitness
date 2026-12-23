import Foundation

@testable import Core

/// The same numbers every run, so a failure can be repeated from its seed.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func chance(_ share: Double) -> Bool { Double.random(in: 0..<1, using: &self) < share }
    mutating func pick<T>(_ all: [T]) -> T { all.randomElement(using: &self)! }
    mutating func int(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &self) }
}

/// The same signs, all reported once at the same moment.
func reports(_ signs: some Sequence<PainSign>, at moment: Date, by device: String = "phone")
    -> [PainSign: [Report]]
{
    Dictionary(uniqueKeysWithValues: signs.map { ($0, [Report(at: moment, deviceID: device)]) })
}

func mistake(at moment: Date) -> Report.Clearing {
    Report.Clearing(.mistake, day: RandomHistory.opened, at: moment)
}

/// An invented sore spot with the running around it. Day 0 is the day it was opened.
struct RandomHistory {
    /// `CORE_SEEDS=20000 swift test --filter Properties` looks much further.
    static let seeds = 0..<(ProcessInfo.processInfo.environment["CORE_SEEDS"].flatMap { Int($0) } ?? 300)

    static let opened = LocalDate("2026-03-02")!
    static let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    var issue: PainIssue
    var checkIns: [PainCheckIn] = []
    var visits: [Visit] = []
    /// From 60 days before it was opened.
    var runs: [Run] = []
    var lifts: [Lift] = []
    var rides: [Ride] = []
    var log: DayLog
    let last: Int

    var day: LocalDate { Self.day(last) }
    var record: PainRecord { PainRecord(issue: issue, checkIns: checkIns, visits: visits) }

    static func day(_ number: Int) -> LocalDate { opened.adding(days: number) }
    static func moment(_ day: Int, _ hour: Double) -> Date {
        start.addingTimeInterval((Double(day) * 24 + hour) * 3_600)
    }

    init(
        seed: Int, area: BodyArea? = nil, days: ClosedRange<Int> = 0...45, visits hasVisits: Bool = true,
        signs hasSigns: Bool = true
    ) {
        var random = SeededRandom(seed)
        last = random.int(days)
        let area = area ?? random.pick(BodyArea.allCases)
        // How sore it is in general, so that every state comes up often.
        let usual = random.int(0...3)
        func pain(_ random: inout SeededRandom) -> Int {
            random.chance(0.03) ? random.int(0...10) : max(0, usual + random.int(-2...1))
        }
        let signShare = hasSigns ? random.pick([0, 0, 0.03]) : 0
        func signs(_ random: inout SeededRandom, _ at: Date) -> [PainSign: [Report]] {
            random.chance(signShare) ? reports([random.pick(PainSign.allCases)], at: at) : [:]
        }

        for number in -60...last where random.chance(0.45) {
            if area.affectsRunning, random.chance(0.2) {
                rides.append(
                    Ride(
                        id: "ride\(number)", day: Self.day(number), minutes: 45,
                        effort: random.chance(0.2) ? Effort(7) : nil, isPlanned: random.chance(0.5)))
            } else if area.affectsRunning || random.chance(0.5) {
                runs.append(
                    Run(
                        id: "run\(number)", day: Self.day(number), start: Self.moment(number, 17),
                        minutes: 60, km: Double(random.int(3...14)),
                        kind: random.pick([.easy, .easy, .long, .quality])))
            } else {
                lifts.append(
                    Lift(
                        id: "lift\(number)", day: Self.day(number), minutes: 45,
                        legs: random.pick([.none, .unknown])))
            }
        }
        log = DayLog(runs: runs, lifts: lifts, rides: rides, from: Self.day(-60), through: Self.day(last))

        issue = PainIssue(
            id: "issue", area: area, openedOn: Self.opened,
            signs: signs(&random, Self.start),
            tissueAnswer: random.pick([.yes, .no, .fleshy, .notSure]),
            strainedOn: random.chance(0.1) ? Self.day(-random.int(0...6)) : nil,
            alreadyHad: random.chance(0.4)
                ? .init(
                    since: Self.day(-random.int(5...60)), trend: random.pick([.better, .steady, .worse]),
                    usualDuring: pain(&random), usualMorning: pain(&random)) : nil,
            before: log.runningBefore(Self.opened), isShortStrip: random.chance(0.2),
            waitsUntilPainFree: random.chance(0.1))

        let answers = random.pick([0.3, 0.7, 1])
        for number in 0...last {
            let sessions =
                runs.filter { $0.day == Self.day(number) }.map { ($0.id, PainSession.Kind.run) }
                + rides.filter { $0.day == Self.day(number) }.map { ($0.id, .ride) }
                + lifts.filter { $0.day == Self.day(number) }.map { ($0.id, .lift) }
            if number > 0, random.chance(answers) {
                let at = Self.moment(number, 7)
                let yesterday = Self.day(number - 1)
                let before =
                    runs.last { $0.day == yesterday }.map { PainSession(id: $0.id, day: $0.day, kind: .run) }
                    ?? rides.last { $0.day == yesterday }.map {
                        PainSession(id: $0.id, day: $0.day, kind: .ride)
                    }
                checkIns.append(
                    PainCheckIn(
                        issueID: "issue", day: Self.day(number), moment: .morning,
                        session: before,
                        during: before != nil && random.chance(0.8) ? PainLevel(pain(&random), at: at) : nil,
                        thisMorning: random.chance(0.95) ? PainLevel(pain(&random), at: at) : nil,
                        signsAnswered: random.chance(0.95), signs: signs(&random, at)))
            }
            for (id, kind) in sessions where random.chance(answers) {
                let at = Self.moment(number, 19)
                checkIns.append(
                    PainCheckIn(
                        issueID: "issue", day: Self.day(number), moment: .afterSession(id: id),
                        session: PainSession(id: id, day: Self.day(number), kind: kind),
                        during: PainLevel(pain(&random), at: at), signsAnswered: random.chance(0.95),
                        signs: signs(&random, at)))
            }
            if hasVisits, random.chance(0.05) {
                visits.append(Self.visit(number, &random, pain: pain(&random)))
            }
        }
    }

    static func visit(_ number: Int, _ random: inout SeededRandom, pain: Int) -> Visit {
        Visit(
            id: "visit\(number)", issueID: "issue", date: day(number), at: moment(number, 12),
            seenBy: .physio, painThatDay: pain,
            result: random.chance(0.8)
                ? .ok : .noRunning(until: random.chance(0.7) ? day(number + random.int(1...14)) : nil),
            ridingOK: random.pick([nil, false, true]),
            tissue: random.chance(0.3) ? random.pick(Tissue.allCases) : nil,
            limits: random.chance(0.4)
                ? .init(
                    maxPain: random.chance(0.5) ? random.int(1...8) : nil,
                    longestRunKm: random.chance(0.3) ? 6 : nil, runsPerWeek: random.chance(0.3) ? 3 : nil,
                    noSpeed: random.chance(0.3), noHills: random.chance(0.3),
                    until: random.chance(0.5) ? day(number + 10) : nil) : nil,
            signs: Set(PainSign.allCases.filter { _ in random.chance(0.6) }))
    }
}
