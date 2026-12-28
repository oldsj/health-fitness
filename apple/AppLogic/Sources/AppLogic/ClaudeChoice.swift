/// Everything that may go into a text for Claude, one case for each thing. The yes of the user is about exactly this
/// list, so with a new case it is off again until a new yes (`ClaudeChoice`). Nothing else has a way into the text.
///
/// Never on it: what somebody typed, IDs, names of devices and apps, clock times, routes, and the app's own sentences.
enum ClaudeItem: String, CaseIterable, Sendable {
    // Without a group: what "Turn on" is about.
    case kindOfWorkout = "kind_of_workout"
    case distance, minutes, effort
    case liftSets = "lift_sets"
    case plannedWorkouts = "planned_workouts"
    case race
    case closedDays = "closed_days"
    /// Only that there may be one, never which.
    case hiddenLimit = "hidden_limit"

    case hoursAsleep = "hours_asleep"
    case sleepingHeartRate = "sleeping_heart_rate"
    case heartRateVariability = "heart_rate_variability"
    case recoveryScore = "recovery_score"

    case soreSpots = "sore_spots"
    case checkIns = "check_ins"
    case illness

    var group: ClaudeGroup? {
        switch self {
        case .kindOfWorkout, .distance, .minutes, .effort, .liftSets, .plannedWorkouts, .race, .closedDays,
            .hiddenLimit:
            nil
        case .hoursAsleep, .sleepingHeartRate, .heartRateVariability, .recoveryScore: .sleepAndHeart
        case .soreSpots, .checkIns, .illness: .painAndIllness
        }
    }

    /// The list as it is saved with a yes, with who gets it.
    static let list = ["to_anthropic"] + allCases.map(\.rawValue)
}

/// What has a switch of its own, and stays off until the user turns it on. The same groups as in
/// `server/crates/tools`.
public enum ClaudeGroup: String, Codable, Hashable, Sendable, CaseIterable {
    case sleepAndHeart = "sleep_and_heart"
    case painAndIllness = "pain_and_illness"
    /// Opens nothing yet, so it has no switch.
    case weightAndFood = "weight_and_food"

    /// The ones that open something. A switch for nothing would promise too much.
    public static let withSwitch = allCases.filter { group in
        ClaudeItem.allCases.contains { $0.group == group }
    }
}

/// What the user said on the page about Claude. Only in `LocalState`, so it never leaves this phone: it isn't in the
/// database, and so in no sync, export or copy. A new database starts without one.
public struct ClaudeChoice: Codable, Equatable, Sendable {
    /// `false` is "Not now", or turned off since.
    let isOn: Bool
    /// `ClaudeItem.list` when the user said it.
    let list: [String]
    let groups: Set<ClaudeGroup>
}

/// That the user allowed a text for Claude, and what may be in it. Only a yes to the list as it is now makes one, and
/// nothing can be written for Claude without it.
public struct ClaudePermission: Equatable, Sendable {
    public let groups: Set<ClaudeGroup>

    fileprivate init?(_ choice: ClaudeChoice?, list: [String]) {
        guard let choice, choice.isOn, choice.list == list else { return nil }
        groups = choice.groups
    }

    func allows(_ item: ClaudeItem) -> Bool { item.group.map(groups.contains) ?? true }
}

extension LocalState {
    /// `nil` while it is off, which it is until the user turns it on.
    public var claude: ClaudePermission? { claude(list: ClaudeItem.list) }

    func claude(list: [String]) -> ClaudePermission? { ClaudePermission(claudeChoice, list: list) }

    /// The page was answered, so it doesn't come up by itself again.
    public var hasAnsweredClaude: Bool { claudeChoice != nil }

    /// It was on, and the list has changed since.
    public var needsNewYesForClaude: Bool { claudeChoice?.isOn == true && claude == nil }

    public mutating func turnOnClaude(_ groups: Set<ClaudeGroup> = []) {
        claudeChoice = ClaudeChoice(isOn: true, list: ClaudeItem.list, groups: groups)
    }

    /// "Not now", or the switch in Settings. The groups are off with it.
    public mutating func turnOffClaude() {
        claudeChoice = ClaudeChoice(isOn: false, list: ClaudeItem.list, groups: [])
    }
}
