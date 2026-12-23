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
    func store(_ name: String = "store") throws -> Store { try Store(url: file(name)) }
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

/// Invented records of every kind: one with every field, and one with only what is needed.
enum Samples {
    static let device = RecordID("0c0c0c0c-0000-4000-8000-000000000001")!
    static let other = RecordID("0c0c0c0c-0000-4000-8000-000000000002")!
    static let issue = RecordID("0c0c0c0c-0000-4000-8000-000000000003")!
    static let flag = Flag(
        reportedAt: moment("02T07:00"),
        cleared: .init(
            through: moment("02T07:00"), at: moment("02T08:00"), on: day("2026-03-02"), reason: .mistake))

    static var all: [any RecordBody] {
        let session = PlannedSession(
            weekStart: day("2026-03-02"), date: day("2026-03-05"), dayOrder: 1, kind: .runQuality,
            light: true, minutes: 48, spec: json(#"{"steps":[{"km":1.5,"repeat":4}],"hr_max":150}"#),
            state: .dropped, reason: "Your knee needs a quiet day", movedFrom: day("2026-03-04"), revision: 3)
        var feel = DayFeel(day: day("2026-03-02"))
        feel.feel = Stamped(.ill, at: moment("02T07:00"), deviceID: device)
        feel.ill = Flag(reportedAt: moment("02T07:00"))
        feel.emergency = ["chest_pain": flag]
        var issue = PainIssue(
            area: "knee", side: .left, tissue: .tendon, openedOn: day("2026-03-01"), openedAs: .alreadyHad,
            hadSince: day("2026-01-15"), trend: .steady, usualDuring: 3, usualMorning: 0,
            opening: json(#"{"below_kneecap":true,"one_spot":false}"#), holdWeekKm: 21.4, holdLongestKm: 9,
            note: "Só depois de correr 🏃 \"stairs\"\nand hills")
        issue.signs = ["swelling_little": flag]
        issue.closedOn = day("2026-03-30")
        issue.closedAs = .resolved
        var check = PainCheck(
            issueID: self.issue, day: day("2026-03-02"), moment: .afterSession, workoutUUID: other)
        check.during = Stamped(4, at: moment("02T07:00"), deviceID: device)
        check.thisMorning = Stamped(0, at: moment("02T07:01"), deviceID: other)
        check.signs = ["limp_running": Flag(reportedAt: moment("02T07:00")), "pop": flag]
        return [
            Profile(
                distanceUnit: .mi, weightUnit: .lb, hrCeiling: 152, liftsTrainLegs: false,
                weekPattern: [.init(weekday: 2, minutes: 50, twoSessionsOK: true)]),
            Config(version: 2, values: ["run_step": .number(0.1), "long_run_days": json("[6,7]")]),
            Availability(date: day("2026-03-04"), minutes: 0, twoSessionsOK: false),
            PlanWeek(
                goalID: other, weekStart: day("2026-03-02"), revision: 2, phase: .build, targetKm: 30.5,
                longKm: 11, qualityCount: 1, liftMin: 2),
            PlanWeek(weekStart: day("2026-03-09"), revision: 0, phase: .steady),
            session,
            PlannedSession(weekStart: day("2026-03-02"), date: day("2026-03-03"), kind: .rest),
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
                sleepingHR: 51.2, asleepMin: 431.5, score: 71, scoreParts: json(#"{"z_hr":-0.31}"#),
                missing: ["sleep_stages"], methodVersion: 1),
            DailyMetric(
                day: day("2026-03-03"), tz: "UTC", missing: ["hrv", "sleeping_hr"], methodVersion: 1),
            Workout(
                type: "run", startedAt: moment("02T06:00"), endedAt: moment("02T06:47"),
                day: day("2026-03-02"), tz: "Europe/Lisbon", sourceBundle: "com.example.runs",
                groupID: device, counts: true, km: 8.043, avgHR: 144.6, effort: 4, effortSource: .assumed,
                sessionLoad: 188, runClass: .easy, hardRun: false, heavyLegs: false, plannedSessionID: other,
                liftSessionID: device),
            Workout(
                type: "lift", startedAt: moment("03T06:00"), endedAt: moment("03T06:30"),
                day: day("2026-03-03"), tz: "UTC", sourceBundle: "com.example.lifts"),
            feel, DayFeel(day: day("2026-03-03")),
            issue, PainIssue(area: "shin", tissue: .joint, openedOn: day("2026-03-03")),
            check, PainCheck(issueID: self.issue, day: day("2026-03-03"), moment: .morning, workoutUUID: nil),
            Visit(
                issueID: self.issue, date: day("2026-03-04"), seenBy: .physio, result: .okWithLimits,
                noRunUntil: day("2026-03-06"), tissue: .joint,
                limits: .init(
                    painMax: 2, longestKm: 5.5, runsPerWeek: 3, noSpeed: true, noHills: false,
                    avoid: ["Jumps"]),
                limitsUntil: day("2026-04-01"), signs: ["swelling_little"], painAtVisit: 2, replacesID: other),
            Visit(
                issueID: self.issue, date: day("2026-03-04"), seenBy: .doctor, result: .ok, limits: .init()),
            Answer(day: day("2026-03-03"), question: "trained_legs", workoutUUID: other, value: .bool(true)),
            Answer(day: day("2026-03-03"), question: "longest_run_km", value: .number(12.5)),
            UserOverride(
                day: day("2026-03-03"), pickID: other, kind: .easier, from: json(#"{"km":8}"#),
                to: json(#"{"km":5}"#), reason: "tired"),
            UserOverride(day: day("2026-03-04"), kind: .notToday, from: .null),
            Pick(
                day: day("2026-03-02"), kind: .runEasy, plannedSessionID: other,
                output: json(#"{"reason":"Easy day.","km":8.0,"tiny":1e-7,"list":[null,true,""]}"#),
                inputs: json("{}"), inputsHash: "ab12", engineVersion: "1", configVersion: 2, madeOn: .watch,
                hasLastNight: true, lastInputAt: moment("02T07:00")),
            Pick(
                day: day("2026-03-03"), kind: .rest, output: json("{}"), inputs: json("{}"),
                inputsHash: "", engineVersion: "1", configVersion: 1, madeOn: .phone, hasLastNight: false,
                lastInputAt: nil),
            PickStart(pickID: other, day: day("2026-03-02")),
        ]
    }

    /// Every sample, and a deleted record.
    static func fill(_ store: Store) throws {
        try store.insert(all, editedAt: moment("31T12:00"), from: device)
        try store.write(now: at("31T13:00")) { writer in
            let gone = Availability(date: day("2026-03-20"), minutes: 30, twoSessionsOK: false)
            try writer.delete(Availability.self, writer.save(gone))
            try writer.savePainStates(
                [.init(fromDay: day("2026-03-01"), state: .managed, rule: "known", engineVersion: "1")],
                issue: issue)
        }
    }
}
