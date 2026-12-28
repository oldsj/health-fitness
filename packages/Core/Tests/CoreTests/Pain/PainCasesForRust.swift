import Foundation
import Testing

@testable import Core

/// Many invented sore spots with what these rules say about them, one in each line of a file. The Rust
/// rules in `core/` have to say the same. `make core-rust` runs this and then compares them.
///
/// Everything is written the way the app saves it.
@Test(.enabled(if: RustCases.folder != nil))
func writePainCasesForRust() throws {
    try RustCases.write((0..<1_500).map(PainCase.init), to: "pain")
}

enum RustCases {
    static let folder = ProcessInfo.processInfo.environment["RUST_CASES"]

    static func write(_ cases: some Sequence<some Encodable>, to name: String) throws {
        let encoder = JSONEncoder()
        var file = Data()
        for one in cases {
            file.append(try encoder.encode(one))
            file.append(contentsOf: "\n".utf8)
        }
        try file.write(to: URL(filePath: folder!).appending(path: name + ".jsonl"))
    }
}

private struct PainCase: Encodable {
    struct Question: Encodable {
        let day: LocalDate
        let pain: PainConfig
        let training: TrainingConfig
        let status: PainStatus
        let changes: [PainRecord.Change]
    }

    let seed: Int
    /// With what every device said, not only what this issue takes in.
    let record: Everything
    let log: DayLog
    let questions: [Question]

    init(seed: Int) {
        var random = SeededRandom(seed &+ 2_000_000)
        // Bones have the most rules.
        let area = random.chance(0.4) ? random.pick([BodyArea.shin, .shin, .foot, .hip, .groin]) : nil
        var history = RandomHistory(seed: seed &+ 5_000, area: area, days: 0...random.pick([3, 20, 45, 80]))
        history.loseTrainingData(&random)
        history.openWithMore(&random)
        history.correct(&random)
        if var other = history.checkIns.randomElement(using: &random) {
            other.issueID = "other issue"
            other.signs = reports([.pop], at: RandomHistory.start)
            history.checkIns.append(other)
        }
        self.seed = seed
        self.record = Everything(history)
        log = history.log
        let record = history.record
        // The last day, one before it when some of the record is still to come, and one after it.
        questions = [history.last, random.int(0...history.last), history.last + random.int(1...9)].map {
            [log] in
            let day = RandomHistory.day($0)
            var config = Config()
            if random.chance(0.5) { config.change(&random) }
            return Question(
                day: day, pain: config.pain, training: config.training,
                status: record.status(on: day, log: log, config: config),
                changes: record.changes(through: day, log: log, config: config))
        }
    }
}

/// A record before it leaves out what it has seen or what is about another issue.
struct Everything: Encodable {
    let issue: PainIssue
    let checkIns: [PainCheckIn]
    let visits: [Visit]

    init(_ history: RandomHistory) {
        (issue, checkIns, visits) = (history.issue, history.checkIns, history.visits)
    }
}

extension RandomHistory {
    /// Runs without a distance or a kind, and days that nobody knows.
    mutating func loseTrainingData(_ random: inout SeededRandom) {
        for index in runs.indices {
            if random.chance(0.05) { runs[index].km = 0 }
            if random.chance(0.15) { runs[index].kind = nil }
            if random.chance(0.05) { runs[index].kind = .race }
            if random.chance(0.2) { runs[index].km += Double(random.int(1...99)) / 100 }
            if random.chance(0.2) { runs[index].effort = Effort(Double(random.int(1...10))) }
        }
        if random.chance(0.2) {
            // Time off.
            let (first, days) = (random.int(-40...last), random.int(7...30))
            runs.removeAll { (0..<days).contains($0.day.days(since: Self.day(first))) }
        }
        let from = random.pick([-60, -60, -60, random.int(-30...0), random.int((last - 14)...last), nil])
            .map(Self.day)
        let through = random.chance(0.7) ? last : random.int(min(0, last - 6)...last)
        log = DayLog(runs: runs, lifts: lifts, rides: rides, from: from, through: Self.day(through))
        if random.chance(0.1) { log.plan(from: day, through: Self.day(last + 6)) }
        issue.before = random.chance(0.1) ? RunningBefore() : log.runningBefore(Self.opened)
    }

    /// Signs and a strain at the opening, visits from before it, and a bone that is healing. By chance alone
    /// these are rare.
    mutating func openWithMore(_ random: inout SeededRandom) {
        if random.chance(0.2) {
            let signs = Set((0...random.int(0...2)).map { _ in random.pick(PainSign.allCases) })
            issue.signs = reports(signs, at: Self.start)
        }
        if random.chance(0.1) { issue.strainedOn = Self.day(-random.int(0...6)) }
        if random.chance(0.25) {
            visits.append(Self.visit(-random.int(1...20), &random, pain: random.int(0...5)))
        }
        if random.chance(0.2) { issue.before.knownDaysWeekKm = Double(random.int(20...400)) / 10 }
        if random.chance(0.35) { goWell(&random) }
        // Little pain, but often a sign, and visits that looked at it.
        if random.chance(0.25) {
            let sign = random.pick([PainSign.walkingHurts, .walkingHurts, .limpRunning, .swelling, .sharpHop])
            for index in checkIns.indices where random.chance(0.3) {
                let at = (checkIns[index].thisMorning ?? checkIns[index].during)?.at ?? Self.start
                checkIns[index].thisMorning?.value = random.int(0...1)
                checkIns[index].signs = reports([sign], at: at)
            }
            for index in visits.indices { visits[index].signs = Set(PainSign.allCases) }
        }
        for index in visits.indices where random.chance(0.2) {
            visits[index].tissue = random.pick([.boneStress, .boneStress, .boneEdge])
            if random.chance(0.7) { visits[index].signs = Set(PainSign.allCases) }
            // At the same moment as a check-in.
            if random.chance(0.3) { visits[index].at.addTimeInterval(random.pick([-5, 7]) * 3_600) }
        }
        // The first morning, about the run of the day before.
        if random.chance(0.4) {
            let at = Self.moment(0, 7)
            checkIns.append(
                PainCheckIn(
                    issueID: "issue", day: Self.opened, moment: .morning,
                    session: PainSession(day: Self.day(-1), kind: .run),
                    during: PainLevel(random.int(0...6), at: at),
                    thisMorning: PainLevel(random.int(0...4), at: at), signsAnswered: true))
        }
    }

    /// Little pain for a long time, with a few bad moments. That is how speed comes back and a spot closes.
    /// The last bad one is a week or two back, because then it shows what they had to start again.
    private mutating func goWell(_ random: inout SeededRandom) {
        if random.chance(0.5) { issue.tissueAnswer = .yes }
        let lastBad = random.chance(0.6) ? last - random.int(6...13) : -1
        for index in checkIns.indices {
            let isBad = checkIns[index].day == Self.day(lastBad) || random.chance(0.02)
            checkIns[index].during?.value = isBad ? random.int(2...6) : random.int(0...1)
            checkIns[index].thisMorning?.value = isBad ? random.int(1...4) : random.pick([0, 0, 1])
            checkIns[index].signs =
                random.chance(0.02) ? reports([.walkingHurts], at: Self.moment(0, 7)) : [:]
            if random.chance(0.05) { checkIns[index].session?.kind = random.pick([.run, .ride, .lift]) }
            if random.chance(0.05) { checkIns[index].session = nil }
        }
        visits.removeSubrange(min(1, visits.count)...)
        if random.chance(0.4) {
            // Had it a while, and ran with it.
            issue.alreadyHad = .init(
                since: Self.day(-random.int(10...60)), trend: random.pick([.better, .steady]),
                usualDuring: random.int(0...2), usualMorning: random.int(0...2))
            issue.before.runDaysLastWeek = random.int(1...4)
            issue.before.runDaysWeekBefore = random.int(1...4)
        }
        guard random.chance(0.4) else { return }
        // A healing bone, or back after a while without running.
        var visit = Self.visit(random.int(0...2), &random, pain: random.int(0...2))
        visit.result = random.chance(0.6) ? .ok : .noRunning(until: Self.day(random.int(5...10)))
        visit.tissue = random.pick([.boneStress, .boneStress, .muscle, nil])
        visit.signs = Set(PainSign.allCases)
        visits = [visit]
    }

    /// What the other device said about the same moments, what was taken back, and corrected visits.
    mutating func correct(_ random: inout SeededRandom) {
        func change(_ reports: inout [PainSign: [Report]], _ random: inout SeededRandom) {
            for sign in reports.keys.sorted() where random.chance(0.4) {
                let at = reports[sign]![0].at.addingTimeInterval(Double(random.int(1...60)) * 3_600)
                reports[sign]![0].cleared = Report.Clearing(
                    random.pick([.mistake, .mistake, .passed, .doctor]),
                    day: Self.opened.adding(days: Int(at.timeIntervalSince(Self.start) / 86_400)), at: at)
            }
        }
        change(&issue.signs, &random)
        for checkIn in checkIns where random.chance(0.1) {
            var other = checkIn
            let at = (checkIn.thisMorning ?? checkIn.during)?.at ?? Self.start
            // Now and then days later, for that day.
            let later = at.addingTimeInterval(
                Double(random.int(-2...30)) * 600 + (random.chance(0.15) ? 3 * 86_400 : 0))
            if random.chance(0.5) { other.during = PainLevel(random.int(0...8), at: later) }
            if random.chance(0.5), checkIn.moment == .morning {
                other.thisMorning = PainLevel(random.int(0...8), at: later)
            }
            if random.chance(0.2) { other.day = other.day.adding(days: 1) }
            if random.chance(0.2) { other.session = nil }
            if random.chance(0.2) { other.session?.id = nil }
            if random.chance(0.3) {
                let sign = random.pick(PainSign.allCases + [.severePain, .severePain])
                other.signs[sign, default: []].append(Report(at: later, deviceID: "watch"))
            }
            if random.chance(0.2) {
                other.during = PainLevel(random.int(7...9), at: later)
                other.signs[.severePain] = random.chance(0.7) ? [Report(at: later, deviceID: "watch")] : nil
            }
            change(&other.signs, &random)
            checkIns.append(other)
        }
        for visit in visits {
            guard random.chance(0.3) else { continue }
            var other = Self.visit(visit.date.days(since: Self.opened), &random, pain: random.int(0...5))
            other.id = visit.id + "-corrected"
            other.at = random.pick([visit.at, visit.at, visit.at.addingTimeInterval(60)])
            other.replaces = random.pick([visit.id, visit.id, visit.id, visits[0].id])
            if random.chance(0.2) { other.issueID = "other issue" }
            if random.chance(0.2) { other.result = .withdrawn }
            if random.chance(0.2) { other.date = other.date.adding(days: random.int(-60...20)) }
            if random.chance(0.3) { other.limits?.avoidExercises = ["squat", "lunge"] }
            // Ends that can't be, and one that is just possible.
            if random.chance(0.3) { other.limits?.until = other.date.adding(days: random.int(-1...1)) }
            if random.chance(0.1) {
                other.result = .noRunning(until: other.date.adding(days: random.int(-1...1)))
            }
            visits.append(other)
            guard random.chance(0.4) else { continue }
            // The other device corrected it too, or saw someone else at the same moment.
            var third = Self.visit(visit.date.days(since: Self.opened), &random, pain: random.int(0...5))
            third.id = visit.id + random.pick(["-again", "-another"])
            third.at = other.at
            third.replaces = random.pick([visit.id, visit.id, other.id, nil])
            visits.append(third)
        }
    }
}

extension Config {
    /// Other numbers for all that the rules for a day use, so that two settings that are usually the same can't be
    /// mixed up. Not all of them are ones that the app would accept.
    mutating func change(_ random: inout SeededRandom) {
        func share(_ random: inout SeededRandom) -> Double { Double(random.int(1...19)) / 20 }
        let most = (0..<4).map { _ in random.int(1...5) }
        (pain.tendonMax, pain.jointMax) = (most[0], most[1])
        (pain.muscleMax, pain.boneEdgeMax) = (most[2], most[3])
        pain.ceiling = random.int(3...7)
        pain.severe = random.int(6...8)
        pain.settledMax = random.int(1...3)
        pain.worseDaysToStop = random.int(8...16)
        pain.watchDaysToStop = random.int(12...24)
        pain.betterBy = share(&random)
        pain.averageUpToWorse = share(&random) + 0.3
        pain.averageUpToWatch = share(&random)
        pain.settledMornings = random.int(1...4)
        pain.muscleStrainDays = random.int(3...8)
        pain.managedAfterDays = random.int(4...9)
        pain.minCheckIns = random.int(2...4)
        pain.resolvedAfterDays = random.int(9...16)
        pain.resolvedMax = random.int(0...2)
        pain.knownMinDays = random.int(7...21)
        pain.knownMinRuns = random.int(1...3)
        pain.knownMinLifts = random.int(1...3)
        pain.knownHoldDays = random.int(4...9)
        pain.reviewQuietDays = random.int(5...40)
        pain.reviewExtraPain = random.int(0...3)
        pain.suggestVisitDays = random.int(10...45)
        pain.deepHipSuggestDays = random.int(3...10)
        pain.step = share(&random)
        pain.returnStep = share(&random)
        pain.timeOffDays = random.int(4...10)
        pain.watchShare = share(&random)
        pain.afterWorseShare = share(&random)
        pain.runsBeforeQuality = random.int(1...4)
        pain.tendonQuietMax = random.int(1...3)
        pain.jointMaxShareOfWeek = share(&random)
        pain.boneEdgeWeekShare = share(&random)
        pain.boneReturnStep = share(&random)
        pain.boneEdgeQualityAfterDays = random.int(8...24)
        pain.boneEdgeAfterOverShare = share(&random)
        pain.boneEdgeRunsAfterOver = random.int(1...4)
        pain.boneStressWeekShare = share(&random)
        pain.boneStressQualityShare = share(&random)
        pain.emergencyUndoMinutes = random.pick([5, 10, 15])
        training.change(&random)
        caution.easy = random.int(1...3)
        caution.rest = random.int(2...5)
        plan.mix = Mix(long: random.int(0...1), quality: random.int(0...1), easy: random.int(0...3))
        plan.isMixGuessed = random.chance(0.2)
        plan.longShareMax = share(&random)
        plan.runWalkWeeks.removeLast(random.int(0...3))
        plan.derivedMaxDays = random.int(3...9)
    }
}
