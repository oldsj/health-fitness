public struct JumpResult: Hashable, Sendable {
    public enum Unit: String, Hashable, Codable, Sendable {
        case cm
        case inches = "in"
    }

    public var id: String
    public var day: LocalDate
    public var kind: JumpKind
    public var method: ResultMethod
    /// Thousandths of the unit, as typed.
    public var milli: Int
    public var unit: Unit
    /// Over a limit in any way, such as done with a sore area at `stop` or `worse`.
    public var isOverLimit: Bool

    public init(
        id: String, day: LocalDate, kind: JumpKind, method: ResultMethod, milli: Int, unit: Unit,
        isOverLimit: Bool = false
    ) {
        self.id = id
        self.day = day
        self.kind = kind
        self.method = method
        self.milli = milli
        self.unit = unit
        self.isOverLimit = isOverLimit
    }

    /// Exact in both units: an inch is 25.4 mm.
    var nanometers: Int64 { Int64(milli) * (unit == .cm ? 10_000 : 25_400) }
}

public struct JumpCard: Hashable, Sendable {
    /// The highest. Less than 1 cm more is level with the one before, so it gets no line.
    public var best: JumpResult?
    /// Comes first. Only there if the best ever is over a year old.
    public var bestInYear: JumpResult?
    public var lately: Change?
    /// There is only one day with a result.
    public var isStartingPoint: Bool
}

/// Jumps, with a line of their own for each kind and each way of measuring.
/// There is never a next mark.
public struct JumpRecords: Sendable {
    private let results: [JumpResult]
    private let config: RecordConfig

    public init(_ results: [JumpResult], config: RecordConfig = RecordConfig()) {
        self.results = results.filter { $0.milli > 0 }.sorted { ($0.day, $0.id) < ($1.day, $1.id) }
        self.config = config
    }

    /// Every result, oldest first.
    public func results(_ kind: JumpKind, _ method: ResultMethod) -> [JumpResult] {
        results.filter { $0.kind == kind && $0.method == method }
    }

    public func card(
        _ kind: JumpKind, _ method: ResultMethod, today: LocalDate, state: CardState = CardState()
    ) -> JumpCard {
        let known = results(kind, method).filter { $0.day <= today }
        var card = JumpCard(best: best(known), isStartingPoint: Set(known.map(\.day)).count == 1)
        if let best = card.best, !config.isInYear(best.day, before: today) {
            card.bestInYear = self.best(known.filter { config.isInYear($0.day, before: today) })
        }
        if let (recent, earlier) = config.periods(
            known, day: \.day, today: today, state: state, recent: config.recentDays,
            earlier: config.earlierDays), let new = best(recent), let old = best(earlier)
        {
            card.lately = Change(
                recent: Double(new.nanometers) / 1e7, earlier: Double(old.nanometers) / 1e7,
                earlierDay: old.day, lessIsBetter: false, same: config.sameJump)
        }
        return card
    }

    /// The one line after typing a jump. `lastSaid` has the day of the last new best for
    /// each subject.
    public func line(for id: String, lastSaid: [RecordSubject: LocalDate] = [:]) -> RecordLine? {
        guard let jump = results.first(where: { $0.id == id }), !jump.isOverLimit else { return nil }
        let subject = RecordSubject.jump(jump.kind)
        func line(_ kind: RecordLine.Kind) -> RecordLine {
            RecordLine(subject: subject, kind: kind, result: .jump(jump), gain: 0)
        }
        let earlier = results(jump.kind, jump.method).filter { $0.id != id && $0.day <= jump.day }
        if earlier.isEmpty { return line(.startingPoint) }
        // Every jump is typed, and the first two days are practice, so typing is no shortcut here.
        guard
            config.allowsNewBest(
                on: jump.day, after: earlier.map(\.day), hasOlderTypedOrImported: false,
                lastSaid: lastSaid[subject])
        else { return nil }
        if beats(jump, best(earlier)) { return line(.newBest) }
        let year = earlier.filter { config.isInYear($0.day, before: jump.day) }
        return beats(jump, best(year)) ? line(.bestInAYear) : nil
    }

    private func beats(_ jump: JumpResult, _ old: JumpResult?) -> Bool {
        guard let old else { return false }
        return jump.nanometers - old.nanometers >= Int64(config.jumpMarginMillimeters) * 1_000_000
    }

    private func best(_ jumps: [JumpResult]) -> JumpResult? {
        jumps.max { ($0.nanometers, $1.day) < ($1.nanometers, $0.day) }
    }
}
