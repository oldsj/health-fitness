import Core
import Foundation
import Store

/// What the app still wants to know about the week. Nothing waits for an answer: until there is one, it goes by
/// its guess, or by the careful side.
public enum OpenQuestion: Hashable, Sendable {
    /// Of a run that is far longer than any other. The most to run and the easy days follow from it.
    case wasRace(PossibleRace)
    /// How many of each kind: "You usually run 3 times and lift twice. Keep that?"
    case mix
    /// The most to run follows from it, for as long as fewer than 30 days are known.
    case longestRun
    /// What the days without training are: "I can't" or "My usual rest day". It decides which days a workout can move
    /// to, so it comes before how long each day is. 1 is Monday. They are closed already if the user said once that
    /// they have no time then.
    case daysOff([Int], areClosed: Bool)
    /// The days, and the time on them.
    case time
    /// It is always on these days, in the past that is here. 1 is Monday.
    case longRunDay([Int])
    /// Without it, the app asks after each lift of another app.
    case liftsTrainLegs
}

extension Known {
    /// Only what this week needs, and what changes the pick most comes first. Show one at a time, below today's
    /// workout and after everything about pain.
    ///
    /// - Parameter guess: `nil` if the user has said all of the week.
    public func openQuestions(_ week: WeekSettings, _ guess: WeekGuess?) -> [OpenQuestion] {
        let isOpen = { (part: WeekGuess.Part) in guess?.parts.contains(part) == true }
        var questions: [OpenQuestion] = []
        // Also in a week without runs: the easy days after a race hold for lifts too.
        if let possibleRace { questions.append(.wasRace(possibleRace)) }
        // Without a week, only someone who ran is asked about running.
        let runs = hasWeek ? week.mix.runs > 0 || race != nil : !history.runs.isEmpty
        if hasWeek, isOpen(.mix) { questions.append(.mix) }
        if runs, log.needsLongestRun(on: today) { questions.append(.longestRun) }
        guard hasPlan else { return questions }
        if isOpen(.daysOff), let days = guess?.daysOff, !days.isEmpty {
            questions.append(.daysOff(days, areClosed: false))
        } else if !hasSaidRestDays, !week.closedDays.isEmpty {
            questions.append(.daysOff(week.closedDays, areClosed: true))
        }
        if isOpen(.time) { questions.append(.time) }
        if isOpen(.longRunDay), week.mix.long > 0 { questions.append(.longRunDay(week.longRunDays)) }
        // Our own log knows what was in a lift.
        if week.mix.lift > 0, week.liftsTrainLegs == nil, history.lifts.contains(where: \.isFromOtherApp) {
            questions.append(.liftsTrainLegs)
        }
        return questions
    }
}
