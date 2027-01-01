import Core

// For the check of a week that the app didn't make (`SuggestionCheck`).

extension Known {
    /// What the rules go by today, without what was taken from a suggestion before. `nil` where no day can be judged:
    /// without a past that is long enough, while a sore spot may still come from the server, and on the watch.
    public var rulesToday: RulesToday? {
        guard sent == nil, hasPlan, !isBehind else { return nil }
        return plainInputs(choosing: choice).rulesToday
    }
}
