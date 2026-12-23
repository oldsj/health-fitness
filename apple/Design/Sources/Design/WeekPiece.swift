/// What a day holds. A planned day off is a kind of its own.
public enum PieceKind: String, Hashable, Sendable, CaseIterable {
    case lift, easyRun, hardRun, longRun, ride, walk, mobility, rest

    public var name: String {
        switch self {
        case .lift: "Lift"
        case .easyRun: "Easy run"
        case .hardRun: "Hard run"
        case .longRun: "Long run"
        case .ride: "Ride"
        case .walk: "Walk"
        case .mobility: "Mobility"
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
    /// Rest counts as done from the morning, because there is nothing to do.
    public var state: State
    /// What the plan had, if the kind changed. Another day or length is not a change.
    public var insteadOf: PieceKind?

    public var id: Weekday { weekday }
    public var name: String { title ?? kind.name }

    public init(
        _ weekday: Weekday, _ kind: PieceKind, title: String? = nil, minutes: Int? = nil,
        state: State = .planned, insteadOf: PieceKind? = nil
    ) {
        self.weekday = weekday
        self.kind = kind
        self.title = title
        self.minutes = minutes
        self.state = state
        self.insteadOf = insteadOf
    }

    /// For VoiceOver: "Wednesday, hard run, 40 minutes, done".
    public var spoken: String {
        var parts = [weekday.name, name.lowercased()]
        if state == .skipped { return (parts + ["skipped"]).joined(separator: ", ") }
        if let minutes { parts.append(minutes == 1 ? "1 minute" : "\(minutes) minutes") }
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

/// One week as a picture.
public struct WeekPiece: Hashable, Sendable {
    /// One for each day in the plan, Monday first. A day that isn't planned isn't here.
    public let days: [DayPiece]

    /// If a day is given twice, the first one counts: extra workouts never add a cell.
    public init(days: [DayPiece]) {
        var seen: Set<Weekday> = []
        self.days = days.filter { seen.insert($0.weekday).inserted }.sorted { $0.weekday < $1.weekday }
    }

    /// Nothing is left to do, whatever was skipped.
    public var isOver: Bool { days.allSatisfy { $0.state == .done || $0.state == .skipped } }
    public var today: DayPiece? { days.first { $0.state == .today } }
}
