import Core
import Foundation
import Store

/// What is in the database as tables for a spreadsheet, one CSV file for each. Made on the phone, without
/// signal, for the user and never to be read back: that is what the copy is for.
///
/// Numbers are as they are stored, with a point. What isn't known is empty, which is not the same as 0.
public enum Spreadsheet: String, CaseIterable, Sendable {
    /// Each workout once, also if other apps have copies of it, and those that the user left out.
    case workouts
    /// Every set that was done.
    case liftSets = "lift-sets"
    case nights
    case bests

    public func fileName(on day: LocalDate) -> String { "training-app-\(rawValue)-\(Day(day).text).csv" }

    public func file(_ reader: Reader, today: LocalDate) throws -> Data {
        switch self {
        case .workouts:
            table(try reader.listed(), Self.workoutColumns)
        case .liftSets:
            table(
                try reader.listed().compactMap { row in row.lift.map { (row, $0) } }.flatMap { row, lift in
                    lift.exercises.flatMap { exercise in
                        exercise.sets.enumerated().filter { $0.element.state == .done }.map {
                            Lifted(row: row, lift: lift, exercise: exercise, number: $0 + 1, set: $1)
                        }
                    }
                }, Self.setColumns)
        case .nights: table(try reader.nightsListed(), Self.nightColumns)
        case .bests: table(try reader.bestsListed(today: today), Self.bestColumns)
        }
    }
}

// MARK: Columns

extension Spreadsheet {
    private typealias Columns<Item> = [(name: String, cell: (Item) -> Cell)]

    private func table<Item>(_ items: [Item], _ columns: Columns<Item>) -> Data {
        let rows =
            [columns.map(\.name)] + items.map { item in columns.map { $0.cell(item).text } }
        // Excel only knows by the first character that a file isn't in an old code page.
        return Data(("\u{FEFF}" + rows.map { $0.joined(separator: ",") + "\r\n" }.joined()).utf8)
    }

    private static var workoutColumns: Columns<Listed> {
        [
            ("id", { .text($0.id.text) }),
            ("day", { .day($0.day) }),
            ("start", { .time($0.start, $0.tz) }),
            ("end", { .time($0.end, $0.tz) }),
            ("time_zone", { .text($0.tz) }),
            ("type", { .text($0.type) }),
            ("name", { .text($0.lift?.start.workoutName) }),
            ("source", { .text($0.workout?.sourceBundle ?? $0.lift?.imported?.source) }),
            ("indoor", { .flag($0.workout?.indoor ?? $0.runs.first?.indoor) }),
            ("distance_km", { .number($0.km) }),
            ("active_min", { .number($0.activeMinutes) }),
            ("avg_heart_rate_bpm", { .number($0.workout?.avgHR) }),
            ("effort_out_of_10", { .number($0.lift?.effort ?? $0.workout?.effort) }),
            (
                "effort_from",
                { .text(($0.lift?.effort != nil ? .user : $0.workout?.effortSource)?.rawValue) }
            ),
            ("race", { .flag($0.isRace) }),
            ("left_out", { .flag($0.isLeftOut) }),
            ("trained_legs", { .flag($0.trainedLegs) }),
            ("note", { .text($0.lift?.note) }),
            (
                "exercise_notes",
                {
                    let notes = $0.lift?.exercises.compactMap { exercise in
                        exercise.note.map { "\(exercise.plan.name): \($0)" }
                    }
                    return .text(notes.flatMap { $0.isEmpty ? nil : $0.joined(separator: "\n") })
                }
            ),
        ]
    }

    fileprivate struct Lifted {
        let row: Listed
        let lift: LiftSession
        let exercise: LiftSession.Exercise
        /// Its place in the exercise, as on the screen.
        let number: Int
        let set: LiftSession.Set

        var isSeconds: Bool { exercise.plan.slot.target.isSeconds }
    }

    private static var setColumns: Columns<Lifted> {
        [
            ("workout_id", { .text($0.row.id.text) }),
            ("day", { .day($0.row.day) }),
            ("workout", { .text($0.lift.start.workoutName) }),
            ("exercise", { .text($0.exercise.plan.name) }),
            ("exercise_id", { .text($0.exercise.plan.exercise.id) }),
            ("set", { .number(Double($0.number)) }),
            ("kind", { .text($0.set.role.rawValue) }),
            ("weight_kg", { .kilograms($0.set.result?.weight) }),
            ("weight_lb", { .pounds($0.set.result?.weight) }),
            ("reps", { .count($0.isSeconds ? nil : $0.set.result?.reps) }),
            ("other_side_reps", { .count($0.isSeconds ? nil : $0.set.result?.otherSideReps) }),
            ("hold_s", { .count($0.isSeconds ? $0.set.result?.reps : nil) }),
            ("other_side_hold_s", { .count($0.isSeconds ? $0.set.result?.otherSideReps : nil) }),
            ("effort_out_of_10", { .number($0.set.result?.effort) }),
            ("rest_after_s", { .count($0.set.result?.restSeconds) }),
            ("logged_at", { .time($0.set.loggedAt, $0.lift.start.tz) }),
        ]
    }

    private static var nightColumns: Columns<(day: Day, night: DailyMetric?, feel: DayFeel?)> {
        [
            // A night belongs to the day that it ended on.
            ("day", { .day($0.day) }),
            ("asleep_min", { .number($0.night?.asleepMin) }),
            ("nap_min", { .number($0.night?.napMin) }),
            ("hrv_rmssd_ms", { .number($0.night?.hrvRMSSD) }),
            ("hrv_sdnn_ms", { .number($0.night?.hrvSDNN) }),
            ("sleeping_heart_rate_bpm", { .number($0.night?.sleepingHR) }),
            // What the user said that day.
            ("feel", { .text($0.feel?.feel?.value.rawValue) }),
            ("time_zone", { .text($0.night?.tz) }),
        ]
    }

    fileprivate struct Best {
        var name: String
        /// The most weight for at least this many reps.
        var forReps: Int?
        var mark: LiftMark?
        var km: Double?
        var day: Day
        var workout: RecordID?
        var isImported = false
    }

    private static var bestColumns: Columns<Best> {
        [
            ("best", { .text($0.name) }),
            ("for_reps", { .count($0.forReps) }),
            ("weight_kg", { .kilograms($0.mark?.weight) }),
            ("weight_lb", { .pounds($0.mark?.weight) }),
            ("reps", { $0.mark.map { .count($0.isSeconds ? nil : $0.reps) } ?? .empty }),
            ("hold_s", { $0.mark.map { .count($0.isSeconds ? $0.reps : nil) } ?? .empty }),
            ("distance_km", { .number($0.km) }),
            ("day", { .day($0.day) }),
            ("workout_id", { .text($0.workout?.text) }),
            ("imported", { .flag($0.isImported) }),
        ]
    }
}

/// One field, as it is written in the file.
struct Cell {
    let text: String

    static let empty = Cell(text: "")

    /// In quotes. A spreadsheet takes text that begins with one of these for a formula, and it can come from
    /// another app's file. The apostrophe makes it text again.
    ///
    /// All of it goes by single code points, as a spreadsheet reads them. As a `Character`, a quote with an accent
    /// after it isn't a quote.
    static func text(_ value: String?) -> Cell {
        guard let value else { return empty }
        let first = value.unicodeScalars.first {
            !$0.properties.isWhitespace && ![.control, .format].contains($0.properties.generalCategory)
        }
        var text = first.map("=+-@＝＋－＠".unicodeScalars.contains) == true ? "\"'" : "\""
        for scalar in value.unicodeScalars {
            if scalar == "\"" { text.unicodeScalars.append(scalar) }
            text.unicodeScalars.append(scalar)
        }
        text.unicodeScalars.append("\"")
        return Cell(text: text)
    }

    static func number(_ value: Double?) -> Cell { Cell(text: value.map { JSON.number($0).text } ?? "") }
    static func count(_ value: Int?) -> Cell { Cell(text: value.map(String.init) ?? "") }
    static func flag(_ value: Bool?) -> Cell { Cell(text: value.map(String.init) ?? "") }
    static func day(_ value: Day) -> Cell { Cell(text: value.text) }

    /// Local time, with how far it is from UTC: `2026-03-01T06:30:00.123-06:00`.
    static func time(_ value: Moment?, _ timeZone: String) -> Cell {
        guard let value else { return empty }
        let style = Date.ISO8601FormatStyle(
            timeZoneSeparator: .colon, timeZone: TimeZone(identifier: timeZone) ?? .gmt)
        // The style would round the thousandths.
        let text = Date(timeIntervalSince1970: Double(value.milliseconds / 1000)).formatted(style)
        return Cell(text: "\(text.prefix(19))\(value.text.suffix(5).dropLast())\(text.dropFirst(19))")
    }

    /// Every weight, so that a column can be added up. A pound is exactly this many kilograms.
    static func kilograms(_ weight: Weight?) -> Cell {
        guard let weight else { return empty }
        guard weight.unit == .lb else { return number(weight.value) }
        return Cell(
            text: "\(Decimal(weight.milli) * Decimal(45_359_237) / Decimal(100_000_000_000 as Int64))")
    }

    /// Only a weight that was entered in pounds, as it was entered.
    static func pounds(_ weight: Weight?) -> Cell { weight?.unit == .lb ? number(weight?.value) : empty }
}

// MARK: Rows

/// One workout, from Health, from our own log, or from both.
private struct Listed {
    let id: RecordID
    let day: Day
    let tz: String
    let start: Moment
    let end: Moment?
    let type: String
    var workout: Store::Workout?
    /// Ours, oldest first. One in Health can be two of them, after a stop and a new start.
    var runs: [RunSession] = []
    var lift: LiftSession?
    var isRace: Bool?
    var isLeftOut = false
    var trainedLegs: Bool?

    var km: Double? { workout?.km ?? sum(\.km) }
    var activeMinutes: Double? { workout?.activeMin ?? sum { $0.activeSeconds / 60 } }

    /// Of all our parts, or `nil` if one of them doesn't know.
    private func sum(_ part: (RunSession) -> Double?) -> Double? {
        let parts = runs.compactMap(part)
        return parts.isEmpty || parts.count < runs.count ? nil : parts.reduce(0, +)
    }
}

extension Reader {
    /// Oldest first. What our own log has and Health too is one workout, as in `Known`.
    fileprivate func listed() throws -> [Listed] {
        let all = try all(Store::Workout.self)
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        /// The one that counts, for a copy.
        func counted(_ workout: Saved<Store::Workout>) -> RecordID {
            workout.body.counts ? workout.id : workout.body.groupID ?? workout.id
        }
        let answers = Dictionary(
            grouping: try self.all(Answer.self).sorted {
                ($0.editedAt, $0.deviceID) < ($1.editedAt, $1.deviceID)
            }.filter { $0.body.workoutUUID != nil }
        ) { answer in byID[answer.body.workoutUUID!].map(counted) ?? answer.body.workoutUUID! }
        /// The latest reply about a workout or a copy of it.
        func reply(_ question: String, _ id: RecordID) -> Bool? {
            answers[id]?.last { $0.body.question == question }.flatMap { Bool(json: $0.body.value) }
        }

        var rows: [RecordID: Listed] = [:]
        for workout in all where workout.body.counts {
            let body = workout.body
            rows[workout.id] = Listed(
                id: workout.id, day: body.day, tz: body.tz, start: body.startedAt, end: body.endedAt,
                type: body.type, workout: body)
        }
        for session in try self.all(RunSession.self).sorted(by: { $0.body.startedAt < $1.body.startedAt }) {
            let run = session.body
            let same = rows.values.filter { $0.workout.map(run.isRun) == true }.min {
                ($0.start, $0.id) < ($1.start, $1.id)
            }
            if let same {
                rows[same.id]?.runs.append(run)
            } else {
                rows[session.id] = Listed(
                    id: session.id, day: run.day, tz: run.tz, start: run.startedAt, end: run.endedAt,
                    type: "run", runs: [run])
            }
        }
        let linked = Dictionary(
            all.compactMap { workout in workout.body.liftSessionID.map { ($0, counted(workout)) } },
            uniquingKeysWith: { first, _ in first })
        for id in try lifts().map(\.id) {
            guard let lift = try lift(id) else { continue }
            let same =
                lift.starts.lazy.compactMap { linked[$0.id] }.first.flatMap { rows[$0] }
                ?? rows.values.filter { row in
                    row.lift == nil && row.workout.map { $0.type == "lift" && lift.isSame(as: $0) } == true
                        && reply(Question.leftOut, row.id) != true
                }.min { ($0.start, $0.id) < ($1.start, $1.id) }
            if let same, same.lift == nil {
                rows[same.id]?.lift = lift
            } else {
                rows[id] = Listed(
                    id: id, day: lift.day, tz: lift.start.tz, start: lift.startedAt, end: lift.endedAt,
                    type: "lift", lift: lift)
            }
        }
        return rows.values.map { row in
            var row = row
            row.isRace = reply(Question.wasRace, row.id)
            row.isLeftOut = reply(Question.leftOut, row.id) == true
            row.trainedLegs = reply(Question.trainedLegs, row.id)
            return row
        }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    fileprivate func nightsListed() throws -> [(day: Day, night: DailyMetric?, feel: DayFeel?)] {
        let nights = Dictionary(try all(DailyMetric.self).map { ($0.body.day, $0.body) }) { $1 }
        let feels = Dictionary(
            try all(DayFeel.self).filter { $0.body.feel != nil }.map { ($0.body.day, $0.body) }
        ) { $1 }
        return Set(nights.keys).union(feels.keys).sorted().map { ($0, nights[$0], feels[$0]) }
    }

    /// The most weight for some numbers of reps, the longest hold at each weight, and the longest run.
    fileprivate func bestsListed(today: LocalDate) throws -> [Spreadsheet.Best] {
        let rows = try listed()
        let rowOfLift = Dictionary(
            rows.compactMap { row in row.lift.map { ($0.id, row.id) } },
            uniquingKeysWith: { first, _ in first })
        let saved = Dictionary(uniqueKeysWithValues: try all(SavedExercise.self).map { ($0.id, $0.body) })
        // Also one that the user has deleted since.
        var exercises: [RecordID: (name: String, rules: LiftExercise)] = [:]
        for plan in rows.compactMap(\.lift).flatMap(\.exercises).map(\.plan) {
            guard let id = RecordID(plan.exercise.id) else { continue }
            exercises[id] = (saved[id]?.name ?? plan.name, plan.exercise)
        }
        var bests: [Spreadsheet.Best] = []
        for (id, exercise) in exercises.sorted(by: { ($0.value.name, $0.key) < ($1.value.name, $1.key) }) {
            let entries = try history(of: id)
            let marks = LiftBests(entries, exercises: [exercise.rules])
            func add(_ mark: LiftMark, forReps: Int? = nil) {
                bests.append(
                    .init(
                        name: exercise.name, forReps: forReps, mark: mark, day: Day(mark.day),
                        workout: RecordID(mark.workoutID).flatMap { rowOfLift[$0] },
                        isImported: mark.origin == .imported))
            }
            for best in marks.repBests(id.text, today: today) { add(best.best, forReps: best.reps) }
            let holds = entries.filter(\.isSeconds).flatMap(\.sets).compactMap(\.lifted)
            for weight in Set(holds).sorted(by: { $0.isLighter(than: $1) }) {
                marks.mostReps(id.text, at: weight, isSeconds: true, today: today).map { add($0) }
            }
        }
        let runs = rows.filter { $0.type == "run" && !$0.isLeftOut }
        func km(_ row: Listed) -> Double { row.km ?? 0 }
        if let longest = runs.max(by: { km($0) < km($1) }), km(longest) > 0 {
            bests.append(
                .init(name: "Longest run", km: km(longest), day: longest.day, workout: longest.id))
        }
        return bests
    }
}
