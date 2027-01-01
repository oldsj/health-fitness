import Foundation
import GRDB

@testable import Store

/// A folder for one test, and databases in it. All of them go away when the tests are done.
struct TestFolder {
    private static let root: URL = {
        atexit { try? FileManager.default.removeItem(at: TestFolder.root) }
        return FileManager.default.temporaryDirectory.appending(path: "store-tests-\(UUID().uuidString)")
    }()
    let url = root.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }

    func file(_ name: String = "store") -> URL { url.appending(path: "\(name).sqlite") }
    func store(_ name: String = "store", as role: Store.Role = .phone) throws -> Store {
        try Store(url: file(name), as: role)
    }
}

/// The same numbers on every run, so a failure can be repeated.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func chance(_ share: Double) -> Bool { Double.random(in: 0..<1, using: &self) < share }
}

let repo = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardized

func day(_ text: String) -> Day { Day(text)! }
func moment(_ text: String) -> Moment { Moment("2026-03-\(text):00.000Z")! }
/// `at("02T07:30")` is in March 2026, UTC.
func at(_ text: String) -> Date { moment(text).date }
func json(_ text: String) -> JSON { try! JSON(parsing: text) }

extension Store {
    /// For a test that needs what `write` made.
    func make<Value>(_ time: String, _ body: (Writer) throws -> Value) throws -> Value {
        var value: Value?
        try write(now: at(time)) { value = try body($0) }
        return value!
    }

    func insert(_ body: any RecordBody, id: RecordID) throws {
        try merge([
            Record(
                kind: type(of: body).kind, id: id, editedAt: moment("02T06:00"), deviceID: Samples.device,
                body: body.json)
        ])
    }

    /// Puts in whole records of any kind, as if they came from another device.
    func insert(_ bodies: [any RecordBody], editedAt: Moment, from device: RecordID = .new()) throws {
        try merge(
            bodies.map { body in
                Record(
                    kind: type(of: body).kind, id: body.fixedID ?? .new(), editedAt: editedAt,
                    deviceID: device, body: body.json)
            })
    }
}

/// Every row that is worked out from lift events.
func derived(_ store: Store) throws -> [String] {
    try store.database.read { db in
        try ["lift_session", "session_exercise", "lift_set", "track_state"].flatMap { table in
            try Row.fetchAll(db, sql: "SELECT * FROM \(table)").map { "\(table) \($0)" }.sorted()
        }
    }
}

/// Invented records of every kind: one with every field, and one with only what is needed.
enum Samples {
    static let device = RecordID("0c0c0c0c-0000-4000-8000-000000000001")!
    static let other = RecordID("0c0c0c0c-0000-4000-8000-000000000002")!
    static let issue = RecordID("0c0c0c0c-0000-4000-8000-000000000003")!
    static let hash = String(repeating: "9f", count: 32)

    /// Two reports, of which only the first was taken back.
    static func flag(_ reason: Report.Reason) -> Flag {
        Flag([
            Report(
                at: moment("02T06:00"), deviceID: device,
                cleared: .init(at: moment("02T08:00"), on: day("2026-03-02"), reason: reason)),
            Report(at: moment("02T07:00"), deviceID: other),
        ])
    }

    static var all: [any RecordBody] { basics + lifts.map(\.1) }

    private static var basics: [any RecordBody] {
        let session = PlannedSession(
            weekStart: day("2026-03-02"), date: day("2026-03-05"), dayOrder: 1, kind: .runQuality,
            light: true, minutes: 48, spec: json(#"{"steps":[{"km":1.5,"repeat":4}],"hr_max":150}"#),
            state: .dropped, reason: "Your knee needs a quiet day", movedFrom: day("2026-03-04"), revision: 3)
        var feel = DayFeel(day: day("2026-03-02"))
        feel.feel = Stamped(.ill, at: moment("02T07:00"), deviceID: device)
        feel.ill = flag(.passed)
        feel.emergency = ["chest_pain": flag(.doctor)]
        var issue = PainIssue(
            area: "knee", side: .left, tissue: .tendon, openedOn: day("2026-03-01"), openedAs: .alreadyHad,
            hadSince: day("2026-01-15"), trend: .steady, usualDuring: 3, usualMorning: 0,
            opening: json(#"{"below_kneecap":true,"one_spot":false}"#), holdWeekKm: 21.4, holdLongestKm: 9,
            note: "Só depois de correr 🏃 \"stairs\"\nand hills")
        issue.signs = ["swelling_little": flag(.issueClosed)]
        issue.closing = Closing(
            at: moment("02T08:00"), deviceID: device, on: day("2026-03-30"),
            seenPain: [PainAnswer(at: moment("02T07:00"), deviceID: device)])
        var check = PainCheck(
            issueID: self.issue, day: day("2026-03-02"), moment: .afterSession, workoutUUID: other)
        check.during = Stamped(4, at: moment("02T07:00"), deviceID: device)
        check.thisMorning = Stamped(0, at: moment("02T07:01"), deviceID: other)
        check.signs = [
            "limp_running": Flag([Report(at: moment("02T07:00"), deviceID: device)]), "pop": flag(.mistake),
        ]
        var none = PainCheck(issueID: self.issue, day: day("2026-03-04"), moment: .morning)
        none.signs = [:]
        var week = PlanWeek(
            goalID: other, weekStart: day("2026-03-02"), revision: 2, phase: .build, targetKm: 30.5,
            longKm: 11, qualityCount: 1, liftMin: 2)
        week.sessionIDs = [device, other]
        var picks = [
            Pick(
                day: day("2026-03-02"), kind: .runEasy, plannedSessionID: other,
                output: json(#"{"reason":"Easy day.","km":8.0,"tiny":1e-7,"list":[null,true,""]}"#),
                engineVersion: "1", configVersion: 2, madeOn: .watch, hasLastNight: true,
                inputCounter: 1_772_434_800_000),
            Pick(
                day: day("2026-03-03"), kind: .rest, output: json("{}"), engineVersion: "1",
                configVersion: 1, madeOn: .phone, hasLastNight: false, inputCounter: 1),
        ]
        for index in picks.indices { picks[index].inputsHash = hash }
        return [
            Profile(
                distanceUnit: .mi, weightUnit: .lb, hrCeiling: 152, liftsTrainLegs: false,
                weekPattern: [.init(weekday: 2, minutes: 50, twoSessionsOK: true)]),
            Config(version: 2, values: ["run_step": .number(0.1), "long_run_days": json("[6,7]")]),
            Availability(date: day("2026-03-04"), minutes: 0, twoSessionsOK: false),
            Goal(
                setOn: day("2026-03-02"), raceDay: day("2026-06-14"), km: 21.0975, targetSeconds: 7_200,
                mix: .init(long: 1, quality: 1, easy: 2, ride: 0, lift: 2, walk: 1),
                risk: .init(shownText: "Your longest run would be about 9 km.", at: moment("02T07:00"))),
            Goal(setOn: day("2026-03-01"), raceDay: day("2026-05-10"), km: 5, state: .ended),
            week,
            PlanWeek(weekStart: day("2026-03-09"), revision: 0, phase: .steady),
            session,
            PlannedSession(weekStart: day("2026-03-02"), date: day("2026-03-03"), kind: .rest),
            PlannedSession(weekStart: day("2026-03-02"), date: day("2026-03-04"), kind: .ride, minutes: 40),
            FirstPlan(weekStart: day("2026-03-02"), sessions: [other: session]),
            HandMove(
                plannedSessionID: other, weekStart: day("2026-03-02"), kind: .runQuality,
                fromDate: day("2026-03-04"), toDate: day("2026-03-05")),
            IssuedPlan(
                plannedSessionID: other, specHash: "9f2c", scheduledFor: day("2026-03-05"), state: .removed),
            IssuedPlan(plannedSessionID: other, specHash: "9f2d", state: .issued),
            Notice(key: "still_there_6w", subjectID: self.issue, day: day("2026-03-02")),
            Notice(key: "welcome", day: day("2026-03-01")),
            DailyMetric(
                day: day("2026-03-02"), tz: "Europe/Lisbon", hrvRMSSD: 41.37, hrvSDNN: 55.125,
                sleepingHR: 51.2, asleepMin: 431.5, napMin: 25, score: 71,
                scoreParts: json(#"{"z_hr":-0.31}"#),
                missing: ["sleep_stages"], methodVersion: 1),
            DailyMetric(
                day: day("2026-03-03"), tz: "UTC", missing: ["hrv", "sleeping_hr"], methodVersion: 1),
            Workout(
                type: "run", startedAt: moment("02T06:00"), endedAt: moment("02T06:47"),
                day: day("2026-03-02"), tz: "Europe/Lisbon", sourceBundle: "com.example.runs",
                groupID: device, counts: true, indoor: false, km: 8.043, activeMin: 45.5, avgHR: 144.6,
                effort: 4, effortSource: .assumed,
                sessionLoad: 188, runClass: .easy, hardRun: false, heavyLegs: false, plannedSessionID: other,
                liftSessionID: device),
            Workout(
                type: "lift", startedAt: moment("03T06:00"), endedAt: moment("03T06:30"),
                day: day("2026-03-03"), tz: "UTC", sourceBundle: "com.example.lifts"),
            SavedRunEffort(
                workoutUUID: device, day: day("2026-03-02"), methodVersion: 1, trusted: true, indoor: false,
                efforts: [.init(what: "run_mile", seconds: 541.25)]),
            SavedRunEffort(
                workoutUUID: other, day: day("2026-03-05"), methodVersion: 1, trusted: false, indoor: nil,
                efforts: []),
            RunSession(
                pickID: other, startedAt: moment("04T06:00"), endedAt: moment("04T06:20"),
                day: day("2026-03-04"), tz: "Europe/Lisbon", indoor: false, activeSeconds: 1090.5, km: 2.75,
                mostKm: 6.2, endedAs: .feltWrong,
                parts: [
                    .init(
                        role: .warmUp, seconds: 600, km: 1.4, avgHR: 131.5, target: .heartRate(atMost: 150),
                        result: .done),
                    .init(
                        role: .hard, number: 1, of: 6, seconds: 240, km: 0.65, avgHR: 163,
                        target: .pace(fastest: 360, slowest: 375), result: .done),
                    .init(
                        role: .recovery, number: 1, of: 6, seconds: 120, km: 0.25, target: .feel,
                        result: .skipped),
                    .init(role: .hard, number: 2, of: 6, seconds: 130.5, result: .short),
                ], splits: [.init(km: 1, seconds: 425.5, avgHR: 128), .init(km: 0.75, seconds: 240)]),
            RunSession(
                startedAt: moment("05T06:00"), endedAt: moment("05T06:30"), day: day("2026-03-05"),
                tz: "UTC", indoor: true, activeSeconds: 1800, endedAs: .lost),
            feel, DayFeel(day: day("2026-03-03")),
            issue, PainIssue(area: "shin", tissue: .joint, openedOn: day("2026-03-03")),
            check, PainCheck(issueID: self.issue, day: day("2026-03-03"), moment: .morning), none,
            Visit(
                issueID: self.issue, date: day("2026-03-04"), seenBy: .physio, result: .okWithLimits,
                noRunUntil: day("2026-03-06"), ridingOK: true, tissue: .joint,
                limits: .init(
                    painMax: 2, longestKm: 5.5, runsPerWeek: 3, noSpeed: true, noHills: false,
                    avoid: ["Jumps"]),
                limitsUntil: day("2026-04-01"), signs: ["swelling_little"], painAtVisit: 2, replacesID: other),
            Visit(
                issueID: self.issue, date: day("2026-03-04"), seenBy: .doctor, result: .ok, limits: .init()),
            Visit(
                issueID: self.issue, date: day("2026-03-04"), seenBy: .other, result: .withdrawn,
                replacesID: other),
            Answer(day: day("2026-03-03"), question: "trained_legs", workoutUUID: other, value: .bool(true)),
            Answer(day: day("2026-03-03"), question: "longest_run_km", value: .number(12.5)),
            UserOverride(
                day: day("2026-03-03"), pickID: other, kind: .easier, from: json(#"{"km":8}"#),
                to: json(#"{"km":5}"#), reason: "tired"),
            UserOverride(day: day("2026-03-04"), kind: .notToday, from: .null),
            SavedResult(
                day: day("2026-02-14"), what: "run_5k", valueMilli: 1_623_400, unit: .s, method: "race_clock",
                race: true, workoutUUID: other, note: "Cold, \"flat\" and windy"),
            SavedResult(
                day: day("2026-02-20"), what: "lift_bench_press", valueMilli: -7_500, unit: .kg, reps: 5,
                method: "lifted", exerciseID: other),
            SavedResult(
                day: day("2026-02-21"), what: "jump_broad", valueMilli: 71_250, unit: .in, method: "tape",
                source: "jump_file", sourceKey: "2026-02-21 broad 71.25"),
            PickStart(pickID: other, day: day("2026-03-02")),
            proposal,
            ProposalAnswer(
                answeredOn: day("2026-03-03"), answer: .used,
                days: [
                    .init(day: day("2026-03-05"), result: .fitsBut, group: .painAndIllness),
                    .init(day: day("2026-03-06"), result: .changedByHand),
                ]),
            ProposalAnswer(answeredOn: day("2026-03-03"), answer: .notNow),
            HealthDay(
                kind: "HeartRate", day: day("2026-03-02"), value: 71.25, min: 48, max: 163, unit: "count/min"),
            HealthDay(kind: "StepCount", day: day("2026-03-02"), value: 6_200, unit: "count"),
        ] + picks
    }

    /// What Claude suggests: a lift on another day, a hard run with its steps, and a day off.
    static let proposal = try! Proposal.read(
        JSON(parsing: Data(contentsOf: repo.appending(path: "vectors/proposal.json"))))

    /// How many records a copy has after `fill`: all but the readings and what Claude suggests.
    static var copied: Int { all.count { !($0 is HealthDay || $0 is Proposal) } + 1 }

    /// Every sample, and a deleted record. On the phone also what its own Health gave: a reading, one that was deleted
    /// there, and a weight, which is no record.
    static func fill(_ store: Store) throws {
        try store.insert(basics, editedAt: moment("31T12:00"), from: device)
        for (id, body) in lifts { try store.insert(body, id: id) }
        try store.write(now: at("31T13:00")) { writer in
            let gone = Availability(date: day("2026-03-20"), minutes: 30, twoSessionsOK: false)
            try writer.delete(Availability.self, writer.save(gone))
            if store.role == .phone {
                let date = day("2026-03-02")
                for (kind, value, unit) in [
                    ("bodyMass", 70.0, "kg"), ("OxygenSaturation", 97.5, "%"), ("FlightsClimbed", 9, "count"),
                ] {
                    try writer.replaceHealthDays(
                        of: [kind], from: nil, through: date,
                        with: [HealthDay(kind: kind, day: date, value: value, unit: unit)])
                }
                try writer.replaceHealthDays(of: ["FlightsClimbed"], from: nil, through: date, with: [])
                try writer.settleHealthDays(of: [["FlightsClimbed"]])
            }
            for due in try writer.reader.painStatesDue() where try writer.reader.knee?.id == due.issueID {
                try writer.savePainStates(
                    [.init(fromDay: day("2026-03-01"), state: .managed, rule: "known", engineVersion: "1")],
                    due: due)
            }
        }
    }
}

extension Reader {
    /// The knee among the samples.
    var knee: Saved<PainIssue>? {
        get throws { try saved(PainIssue.self).first { $0.body.area == "knee" } }
    }
}

/// Ends an exit test as a crash would. The signal can take a moment, so nothing runs after it.
func die() -> Never {
    kill(getpid(), SIGKILL)
    while true { pause() }
}
