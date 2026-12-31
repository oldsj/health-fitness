import Core
import Foundation
import Store

/// A result that the user types in, or corrects.
public struct ResultDraft: Equatable, Sendable {
    public enum Item: Hashable, Sendable {
        case run(RunDistance)
        case lift(RecordID)
        case jump(JumpKind)
    }

    public var item: Item
    public var day: LocalDate
    public var method: ResultMethod
    public var isRace: Bool
    public var reps: Int
    /// Thousandths of what is typed: seconds, `weightUnit` or `jumpUnit`. `nil` until something is.
    public var milli: Int?
    public var note: String
    public var weightUnit: WeightUnit
    public var jumpUnit: JumpResult.Unit
    /// What it was, with everything that isn't on the screen.
    private let old: SavedResult?

    /// A new one.
    public init(_ item: Item, on day: LocalDate, unit: WeightUnit) {
        self.item = item
        self.day = day
        (method, isRace, reps, milli, note) = (Self.methods(item)[0], false, 5, nil, "")
        (weightUnit, jumpUnit) = (unit, unit == .kg ? .cm : .inches)
        old = nil
    }

    /// One that was typed before. `nil` if this version doesn't know what it is.
    public init?(_ saved: SavedResult, unit: WeightUnit) {
        if let distance = RunDistance(rawValue: saved.what) {
            item = .run(distance)
        } else if let kind = JumpKind(rawValue: saved.what) {
            item = .jump(kind)
        } else if let id = saved.exerciseID
            ?? KnownExercise.all.first(where: { $0.resultName == saved.what })?.id
        {
            item = .lift(id)
        } else {
            return nil
        }
        day = saved.day.date
        method = ResultMethod(rawValue: saved.method) ?? .other
        isRace = saved.race ?? (method == .race)
        reps = saved.reps ?? 1
        milli = saved.valueMilli
        note = saved.note ?? ""
        weightUnit = WeightUnit(rawValue: saved.unit.rawValue) ?? unit
        jumpUnit = JumpResult.Unit(rawValue: saved.unit.rawValue) ?? (unit == .kg ? .cm : .inches)
        old = saved
    }

    /// The card that it is on.
    public var key: RecordKey {
        switch item {
        case .run(let distance): .run(distance, isTreadmill: method == .treadmill)
        case .lift(let id): .lift(id.text)
        case .jump(let kind): .jump(kind, method)
        }
    }

    public static func methods(_ item: Item) -> [ResultMethod] {
        switch item {
        case .run(let distance):
            distance.meters < 1000 ? [.handTimed, .race] : [.handTimed, .race, .treadmill]
        case .lift: [.lifted]
        case .jump(.broad): [.tape, .mat, .phoneApp]
        case .jump: [.phoneApp, .mat, .tape, .wallReach]
        }
    }

    /// Another thing to type. What was entered for the last one says nothing about it.
    public mutating func choose(_ item: Item) {
        self.item = item
        (method, isRace, milli) = (Self.methods(item)[0], false, nil)
    }

    /// What to save, or `nil` as long as it can't be right.
    ///
    /// - Parameter isAdded: The exercise is done with the body, so nothing added is a result too, and so is help,
    ///   which is less than nothing.
    public func saved(isAdded: Bool = false) -> SavedResult? {
        guard let milli, isAdded || milli > 0 else { return nil }
        let what: String
        let unit: SavedResult.Unit
        var exercise: RecordID?
        switch item {
        case .run(let distance):
            let run = TypedRun(id: "", day: day, distance: distance, milliseconds: milli, method: method)
            let results = RunRecords(efforts: [], typed: [run])
                .results(distance, treadmill: method == .treadmill)
            guard results.first?.status == .counts else { return nil }
            (what, unit) = (distance.rawValue, .s)
        case .lift(let id):
            guard abs(milli) <= 10_000_000 else { return nil }
            // One that the app doesn't know has no name here. Its own is the user's.
            (what, unit) = (KnownExercise.byID[id]?.resultName ?? "lift_own", weightUnit == .kg ? .kg : .lb)
            exercise = id
        case .jump(let kind):
            guard milli <= 1_000_000 else { return nil }
            (what, unit) = (kind.rawValue, jumpUnit == .cm ? .cm : .in)
        }
        var result = old ?? SavedResult(day: Day(day), what: what, valueMilli: milli, unit: unit, method: "")
        (result.day, result.what, result.valueMilli, result.unit) = (Day(day), what, milli, unit)
        result.method = method.rawValue
        result.exerciseID = exercise
        if case .lift = item { result.reps = reps } else { result.reps = nil }
        if case .run = item { result.race = isRace } else { result.race = nil }
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        result.note = words.isEmpty ? nil : words
        return result
    }
}

extension RunDistance {
    /// A typed time in thousandths of a second: "24:05", "1:52:10", or "2405" on a keypad without a colon. Under a
    /// kilometer also seconds, with a point: "31.24". `nil` if it isn't one.
    public func milliseconds(_ text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces).replacing(",", with: ".")
        let halves = text.split(separator: ".", omittingEmptySubsequences: false)
        guard halves.count <= 2 else { return nil }
        var thousandths = 0
        if halves.count == 2 {
            guard (1...3).contains(halves[1].count), let value = Int(halves[1]),
                halves[1].allSatisfy(\.isNumber)
            else { return nil }
            thousandths = value * [100, 10, 1][halves[1].count - 1]
        }
        var parts = halves[0].split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) })
        else { return nil }
        if parts.count == 1 {
            let digits = parts[0]
            guard digits.count <= 6 else { return nil }
            if digits.count > 2 {
                parts = [
                    String(digits.dropLast(4)), String(digits.dropLast(2).suffix(2)),
                    String(digits.suffix(2)),
                ]
                .filter { !$0.isEmpty }
            } else if meters >= 1000 {
                return nil
            }
        }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count, parts.dropFirst().allSatisfy({ $0.count == 2 }),
            numbers.dropFirst().allSatisfy({ $0 < 60 }), numbers[0] < 1000
        else { return nil }
        return numbers.reduce(0) { $0 * 60 + $1 } * 1000 + thousandths
    }
}
