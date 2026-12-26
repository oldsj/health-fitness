import Core
import Foundation
import Store

/// What a StrongLifts export says, before anything in it is matched with the user's exercises.
///
/// StrongLifts doesn't publish the format, so columns are found by their names, and nothing is guessed. What
/// can't be read is counted, and the preview shows it.
public struct StrongLiftsFile: Sendable, Equatable {
    /// How it is saved with each lift. Never change it.
    static let source = "stronglifts"

    public struct Lift: Sendable, Equatable {
        /// Its number in StrongLifts. `nil` in a file without them.
        public let number: String?
        public let name: String
        public let day: LocalDate
        /// Minutes after midnight, as the clock on the wall had it.
        public let start: Int?
        public let end: Int?
        /// In minutes, if the file has only that.
        public let length: Double?
        public let note: String?
        /// In their order. The same exercise can be there twice.
        public let exercises: [Exercise]

        /// The same when the file is exported again.
        var key: String { "\(Day(day).text) \(number ?? name.folded)" }
        /// All of it, to notice a change. The same number in another unit is another weight.
        func content(in unit: WeightUnit) -> String {
            let sets = exercises.map { exercise in
                ([exercise.name] + exercise.sets.map { "\($0.reps)x\($0.milli.map(String.init) ?? "")" })
                    .joined(separator: " ") + (exercise.isSeconds ? " s" : "")
            }
            let head = [
                unit.rawValue, name, start.map(String.init), end.map(String.init), length.map { "\($0)" },
                note,
            ]
            return (head.map { $0 ?? "" } + sets).joined(separator: "\n")
        }
    }

    public struct Exercise: Sendable, Equatable {
        public let name: String
        public let isSeconds: Bool
        public let sets: [Set]
        /// The name, for matching.
        let key: String
    }

    public struct Set: Sendable, Equatable {
        /// Or seconds.
        public let reps: Int
        /// In thousandths of the file's unit. `nil` if the cell is empty or 0, which is right only for an exercise
        /// with the body.
        public let milli: Int?
    }

    /// Something that isn't brought in, and why.
    public enum Unread: String, Sendable, CaseIterable {
        case row, date, future, exercise, noSets, zeroReps, set
        /// A start, an end or a length. The lift comes in without it.
        case time
        /// Only once the exercise is known.
        case weight
    }

    public let unit: WeightUnit
    /// The first one first.
    public internal(set) var lifts: [Lift] = []
    public internal(set) var unread: [Unread: Int] = [:]
    /// Lines of the file that couldn't be read, for the user to find them. Line 1 has the names.
    public internal(set) var unreadLines: [Int] = []
    public internal(set) var unknownColumns: [String] = []

    /// Why nothing of a file can be read.
    public enum Refusal: Error, Equatable {
        case notText, empty
        /// Text that began with a quote on this line never ends, so nobody knows what the rows after it are.
        case openQuote(line: Int)
        /// In words for the user.
        case missing([String])
        /// Neither pounds nor kilograms, or both.
        case unclearUnit
    }

    /// - Parameter today: Nobody has lifted after it.
    public init(_ data: Data, today: LocalDate) throws(Refusal) {
        guard let text = Self.text(data) else { throw .notText }
        var rows = try Table.rows(text)
        guard !rows.isEmpty else { throw .empty }
        let header = rows.removeFirst().cells
        let columns = try Columns(header)
        unit = columns.unit
        unknownColumns = columns.unknown

        // One row for each exercise, and those of one lift together.
        var order: [String] = []
        var parts: [String: [Row]] = [:]
        for (line, cells) in rows where !cells.allSatisfy(\.isEmpty) {
            do throws(Row.Problem) {
                // With a comma too many, such as one in "62,5", every cell after it is in the wrong place.
                guard cells.count <= header.count else { throw Row.Problem(what: .row) }
                let row = try Row(line, cells, columns, today: today)
                for what in row.unread { unread[what, default: 0] += 1 }
                if row.unread.contains(.set) { unreadLines.append(line) }
                if parts[row.key] == nil { order.append(row.key) }
                parts[row.key, default: []].append(row)
            } catch {
                unread[error.what, default: 0] += 1
                if error.what != .noSets { unreadLines.append(line) }
            }
        }
        // The newest can come first in the file.
        func place(_ lift: Lift) -> (LocalDate, Int, Int) {
            (lift.day, lift.start ?? 0, lift.number.flatMap { Int($0) } ?? 0)
        }
        lifts = order.map { Lift(parts[$0]!) }.sorted { place($0) < place($1) }
        // Each of its rows says the same about when it was.
        for rows in parts.values {
            guard let row = rows.first(where: \.hasBadTime) else { continue }
            unread[.time, default: 0] += 1
            unreadLines.append(row.line)
        }
        unreadLines = Swift.Set(unreadLines).sorted()
    }

    private static func text(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
    }
}

// MARK: Rows and columns

/// Text in rows of cells, with a comma, a semicolon or a tab between them.
private enum Table {
    /// Each with the line it starts on.
    static func rows(_ text: String) throws(StrongLiftsFile.Refusal) -> [(line: Int, cells: [String])] {
        // A line break is one or two characters, and `Character` takes both as one.
        let text = text.hasPrefix("\u{FEFF}") ? text.dropFirst() : text[...]
        let head = text.prefix { !$0.isNewline }
        let separator = ["\t", ";", ","].max { a, b in
            head.count { $0 == a } < head.count { $0 == b }
        }!
        var rows: [(line: Int, cells: [String])] = []
        var (line, start, cells, cell, isQuoted) = (1, 1, [String](), "", false)
        var quote = 1
        func isEmpty() -> Bool { cells.isEmpty && cell.isEmpty }
        func endRow() {
            if !isEmpty() {
                rows.append((start, (cells + [cell]).map { $0.trimmingCharacters(in: .whitespaces) }))
            }
            (cells, cell) = ([], "")
        }
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            index = text.index(after: index)
            if character.isNewline { line += 1 }
            if isQuoted {
                guard character == "\"" else {
                    cell.append(character)
                    continue
                }
                // Two of them are one in the text.
                if index < text.endIndex, text[index] == "\"" {
                    cell.append("\"")
                    index = text.index(after: index)
                } else {
                    isQuoted = false
                }
            } else if character == "\"", cell.allSatisfy(\.isWhitespace) {
                (cell, isQuoted, quote) = ("", true, line)
            } else if character == separator {
                cells.append(cell)
                cell = ""
            } else if character.isNewline {
                endRow()
                start = line
            } else {
                cell.append(character)
            }
        }
        guard !isQuoted else { throw .openQuote(line: quote) }
        endRow()
        return rows
    }
}

/// Where everything is in a row, by the names in the first one.
private struct Columns {
    struct SetColumns {
        var reps: Int?
        var weight: Int?
        var time: Int?
    }

    var date: Int?
    var dateOrder = DateOrder.yearFirst
    var number: Int?
    var name: Int?
    var exercise: Int?
    var start: Int?
    var end: Int?
    var length: Int?
    var isLengthInHours = true
    var note: Int?
    var sets: [SetColumns] = []
    var unit = WeightUnit.kg
    var unknown: [String] = []

    enum DateOrder { case yearFirst, monthFirst, dayFirst }

    /// Read by nobody: the app works them out itself, or Health has them.
    private static let ignored: Set = [
        "programname", "bodyweight", "setsreps", "setsxreps", "setstime", "setsxtime", "topset", "e1rm",
        "reps",
        "volume", "workoutvolume",
    ]

    init(_ header: [String]) throws(StrongLiftsFile.Refusal) {
        var bySet: [Int: SetColumns] = [:]
        var units: [WeightUnit] = []
        for (index, cell) in header.enumerated() {
            // "Set 1 (LB)" is the name "set1" with "lb" behind it.
            let parts = cell.split(separator: "(", maxSplits: 1, omittingEmptySubsequences: false)
            let name = parts[0].description.folded
            let detail = parts.count > 1 ? parts[1].description.lowercased() : ""
            let unit = Self.unit(detail)
            if name.hasPrefix("set"), let number = Int(name.dropFirst(3)), number > 0 {
                if let unit {
                    bySet[number, default: SetColumns()].weight = index
                    units.append(unit)
                } else if detail.folded == "reps" {
                    bySet[number, default: SetColumns()].reps = index
                } else if detail.folded == "time" {
                    bySet[number, default: SetColumns()].time = index
                } else {
                    unknown.append(cell)
                }
                continue
            }
            switch name {
            case "date":
                date = date ?? index
                dateOrder =
                    detail.hasPrefix("m") ? .monthFirst : detail.hasPrefix("d") ? .dayFirst : .yearFirst
            case "workout": number = number ?? index
            case "workoutname": self.name = self.name ?? index
            case "exercise": exercise = exercise ?? index
            case "starttime": start = start ?? index
            case "endtime": end = end ?? index
            case "duration": (length, isLengthInHours) = (length ?? index, !detail.hasPrefix("min"))
            case "notes", "note": note = note ?? index
            default:
                if Self.ignored.contains(name) {
                    if let unit { units.append(unit) }
                } else if !cell.isEmpty {
                    unknown.append(cell)
                }
            }
        }
        sets = bySet.sorted { $0.key < $1.key }.map(\.value)
        var missing: [String] = []
        if date == nil { missing.append("the date") }
        if exercise == nil { missing.append("the exercise") }
        if !sets.contains(where: { $0.reps != nil || $0.time != nil }) {
            missing.append("the reps of each set")
        }
        guard missing.isEmpty else { throw .missing(missing) }
        guard let unit = units.first, units.allSatisfy({ $0 == unit }) else { throw .unclearUnit }
        self.unit = unit
    }

    /// The unit in "(LB)" or "(Reps×LB)".
    private static func unit(_ detail: String) -> WeightUnit? {
        let words = Set(detail.split { !$0.isLetter }.map { $0.hasPrefix("repsx") ? $0.dropFirst(5) : $0 })
        if !words.isDisjoint(with: ["lb", "lbs"]) { return .lb }
        return words.isDisjoint(with: ["kg", "kgs"]) ? nil : .kg
    }
}

/// One exercise of one lift.
private struct Row {
    struct Problem: Error { let what: StrongLiftsFile.Unread }

    let line: Int
    let day: LocalDate
    let number: String?
    let name: String
    var start: Int?
    var end: Int?
    var length: Double?
    /// One of the three can't be right.
    var hasBadTime = false
    let note: String?
    let exercise: StrongLiftsFile.Exercise
    var unread: [StrongLiftsFile.Unread] = []

    var key: String { "\(Day(day).text) \(number ?? name.folded)" }
}

extension Row {
    /// Longer than this isn't one lift.
    private static let longest = 600

    fileprivate init(_ line: Int, _ cells: [String], _ columns: Columns, today: LocalDate) throws(Problem) {
        func cell(_ index: Int?) -> String? {
            guard let index, cells.indices.contains(index), !cells[index].isEmpty else { return nil }
            return cells[index]
        }
        guard let day = cell(columns.date).flatMap({ LocalDate($0, columns.dateOrder) }) else {
            throw Problem(what: .date)
        }
        guard day <= today else { throw Problem(what: .future) }
        guard let exercise = cell(columns.exercise), !exercise.folded.isEmpty else {
            throw Problem(what: .exercise)
        }
        self.line = line
        self.day = day
        number = cell(columns.number)
        name = cell(columns.name) ?? "Workout"
        start = cell(columns.start).flatMap(minutesOfDay)
        end = cell(columns.end).flatMap(minutesOfDay)
        length = cell(columns.length).flatMap { text -> Double? in
            if text.contains(":") { return seconds(text + ":00").map { Double($0) / 60 } }
            return decimal(text).map { columns.isLengthInHours ? $0 * 60 : $0 }
        }
        hasBadTime =
            start == nil && cell(columns.start) != nil || end == nil && cell(columns.end) != nil
            || length == nil && cell(columns.length) != nil
        if let minutes = length, !(1...Double(Self.longest)).contains(minutes) {
            // 0 is only an empty one.
            (length, hasBadTime) = (nil, hasBadTime || minutes != 0)
        }
        // It can go on past midnight.
        if let start, let end, (end - start + 1_440) % 1_440 > Self.longest {
            (self.end, hasBadTime) = (nil, true)
        }
        note = cell(columns.note)

        // Reps, unless the whole row has only times.
        let isSeconds = !columns.sets.contains { cell($0.reps) != nil }
        var sets: [StrongLiftsFile.Set] = []
        for column in columns.sets {
            let text = isSeconds ? cell(column.time) : cell(column.reps)
            guard let text else {
                // A weight or a time without reps is half a set.
                if (cell(column.weight).flatMap(decimal) ?? 0) != 0 || cell(column.time) != nil {
                    unread.append(.set)
                }
                continue
            }
            let count = isSeconds ? seconds(text) : decimal(text).flatMap { Int(exactly: $0) }
            // Such as a set that was planned and not done. Whether it was a miss, the file doesn't say.
            if count == 0 {
                unread.append(.zeroReps)
                continue
            }
            let weight = cell(column.weight)
            let value = weight.flatMap(decimal)
            guard let count, (1...999).contains(count), weight == nil || value != nil,
                abs(value ?? 0) <= 1_000
            else {
                unread.append(.set)
                continue
            }
            let milli = Int(((value ?? 0) * 1_000).rounded())
            sets.append(.init(reps: count, milli: milli == 0 ? nil : milli))
        }
        guard !sets.isEmpty else {
            throw Problem(what: unread.contains(.set) ? .row : .noSets)
        }
        self.exercise = .init(name: exercise, isSeconds: isSeconds, sets: sets, key: exercise.folded)
    }
}

extension StrongLiftsFile.Lift {
    fileprivate init(_ rows: [Row]) {
        let first = rows[0]
        (number, name, day) = (first.number, first.name, first.day)
        start = rows.lazy.compactMap(\.start).first
        end = rows.lazy.compactMap(\.end).first
        length = rows.lazy.compactMap(\.length).first
        var notes: [String] = []
        for note in rows.compactMap(\.note) where !notes.contains(note) { notes.append(note) }
        note = notes.isEmpty ? nil : notes.joined(separator: "\n")
        exercises = rows.map(\.exercise)
    }
}

// MARK: One cell

/// With a point or a comma, and nothing else in it. "1,250" could be either, so it is neither.
private func decimal(_ text: String) -> Double? {
    guard text.allSatisfy({ $0.isASCII && ($0.isNumber || ".,-".contains($0)) }) else { return nil }
    if text.contains(",") {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...2).contains(parts[1].count), !text.contains(".") else { return nil }
    }
    return Double(text.replacing(",", with: "."))
}

/// "45", "1:30" or "0:01:30"
private func seconds(_ text: String) -> Int? {
    let parts = text.split(separator: ":", omittingEmptySubsequences: false)
    if parts.count == 1 { return decimal(text).flatMap { Int(exactly: $0) } }
    guard (2...3).contains(parts.count) else { return nil }
    var total = 0
    for (index, part) in parts.enumerated() {
        guard let value = Int(part), value >= 0, index == 0 || value < 60, value < 1_000 else { return nil }
        total = total * 60 + value
    }
    return total
}

/// "18:05" or "6:05 PM"
private func minutesOfDay(_ text: String) -> Int? {
    let text = text.lowercased().replacing(".", with: "")
    let digits = text.prefix { $0.isNumber || $0 == ":" }
    let half = text.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
    let parts = digits.split(separator: ":").compactMap { Int($0) }
    guard (2...3).contains(parts.count), (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else {
        return nil
    }
    switch half {
    case "": return parts[0] * 60 + parts[1]
    case "am", "pm":
        guard (1...12).contains(parts[0]) else { return nil }
        return (parts[0] % 12 + (half == "pm" ? 12 : 0)) * 60 + parts[1]
    default: return nil
    }
}

extension LocalDate {
    fileprivate init?(_ text: String, _ order: Columns.DateOrder) {
        // A time behind it doesn't matter.
        let date = text.split(whereSeparator: { $0 == " " || $0 == "T" }).first ?? ""
        let parts = date.split(whereSeparator: { "/-.".contains($0) }).map(String.init)
        guard parts.count == 3 else { return nil }
        let (year, month, day) =
            switch order {
            // The names say which comes first. A year is known by its length in any place.
            case _ where parts[0].count == 4: (parts[0], parts[1], parts[2])
            case .yearFirst: ("", "", "")
            case .monthFirst: (parts[2], parts[0], parts[1])
            case .dayFirst: (parts[2], parts[1], parts[0])
            }
        guard year.count == 4, let year = Int(year), year >= 2000, let month = Int(month), let day = Int(day)
        else { return nil }
        self.init(year: year, month: month, day: day)
    }
}
