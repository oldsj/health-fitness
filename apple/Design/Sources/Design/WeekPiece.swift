/// What a day holds. A planned day off is a kind of its own.
public enum PieceKind: String, Hashable, Sendable, CaseIterable {
    case lift, easyRun, hardRun, longRun, ride, walk, rest

    public var name: String {
        switch self {
        case .lift: "Lift"
        case .easyRun: "Easy run"
        case .hardRun: "Quality run"
        case .longRun: "Long run"
        case .ride: "Ride"
        case .walk: "Walk"
        case .rest: "Rest"
        }
    }
}

public enum Weekday: Int, Hashable, Sendable, CaseIterable, Comparable {
    case monday = 1
    case tuesday, wednesday, thursday, friday, saturday, sunday

    public var name: String {
        switch self {
        case .monday: "Monday"
        case .tuesday: "Tuesday"
        case .wednesday: "Wednesday"
        case .thursday: "Thursday"
        case .friday: "Friday"
        case .saturday: "Saturday"
        case .sunday: "Sunday"
        }
    }
    public var short: String { String(name.prefix(3)) }

    public static func < (a: Weekday, b: Weekday) -> Bool { a.rawValue < b.rawValue }
}

/// One planned day: one cell.
public struct DayPiece: Hashable, Sendable, Identifiable {
    public enum State: Hashable, Sendable { case planned, today, done, skipped }

    public var weekday: Weekday
    public var kind: PieceKind
    /// Only when it says more than the kind does: "Light lift".
    public var title: String?
    public var minutes: Int?
    /// Of a lift, which never says how long it takes.
    public var sets: Int?
    /// Rest counts as done from the morning, because there is nothing to do.
    public var state: State
    /// What the plan had, if the kind changed. Another day or length is not a change.
    public var insteadOf: PieceKind?

    #if DEBUG
        /// A week under consideration. An open day has no workout information yet.
        public struct Preview: Hashable, Sendable {
            let amount: String?
            let spoken: String
            let isOpen: Bool
            let isColored: Bool

            public init(amount: String?, spoken: String, isOpen: Bool, isColored: Bool) {
                (self.amount, self.spoken) = (amount, spoken)
                (self.isOpen, self.isColored) = (isOpen, isColored)
            }
        }

        public var preview: Preview?
    #endif

    public var id: Weekday { weekday }
    public var name: String { title ?? kind.name }

    public init(
        _ weekday: Weekday, _ kind: PieceKind, title: String? = nil, minutes: Int? = nil,
        sets: Int? = nil, state: State = .planned, insteadOf: PieceKind? = nil
    ) {
        self.weekday = weekday
        self.kind = kind
        self.title = title
        self.minutes = kind == .lift ? nil : minutes
        self.sets = sets
        self.state = state
        self.insteadOf = insteadOf
    }

    /// "15 sets" or "40 min"
    public var amount: String? {
        #if DEBUG
            if let preview { return preview.amount }
        #endif
        return sets.map { $0 == 1 ? "1 set" : "\($0) sets" } ?? minutes.map { "\($0) min" }
    }

    /// For VoiceOver: "Wednesday, quality run, 40 minutes, done".
    public var spoken: String {
        #if DEBUG
            if let preview { return preview.spoken }
        #endif
        var parts = [weekday.name, name.lowercased()]
        if state == .skipped { return (parts + ["no workout"]).joined(separator: ", ") }
        if sets == nil, let minutes {
            parts.append(minutes == 1 ? "1 minute" : "\(minutes) minutes")
        } else if let amount {
            parts.append(amount)
        }
        if let insteadOf { parts.append("instead of \(insteadOf.name.lowercased())") }
        switch state {
        case .planned: parts.append("planned")
        case .today: parts.append("today")
        case .done: if kind != .rest { parts.append("done") }
        case .skipped: break
        }
        return parts.joined(separator: ", ")
    }
}

/// One week as a picture. It always has seven days, for everyone.
public struct WeekPiece: Hashable, Sendable {
    /// Monday to Sunday.
    public let days: [DayPiece]

    /// A day that isn't given is a planned rest day. If a day is given twice, the first one counts:
    /// extra workouts never add a cell.
    public init(days: [DayPiece]) {
        self.days = Weekday.allCases.map { weekday in
            days.first { $0.weekday == weekday } ?? DayPiece(weekday, .rest)
        }
    }

    /// Nothing is left to do, whatever was skipped.
    public var isOver: Bool { days.allSatisfy { $0.state == .done || $0.state == .skipped } }
    public var today: DayPiece? { days.first { $0.state == .today } }
}
