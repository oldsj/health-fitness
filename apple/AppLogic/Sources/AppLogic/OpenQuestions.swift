import Core
import Foundation
import Store

/// What the app asks about the past, and only because a limit follows from it. Nothing waits for an answer: until
/// there is one, it goes by the careful side. It never asks the user to keep to a week.
public enum OpenQuestion: Hashable, Sendable {
    /// Of a run that is far longer than any other. The most to run and the easy days follow from it.
    case wasRace(PossibleRace)
    /// The most to run follows from it, for as long as fewer than 30 days are known.
    case longestRun
}

extension Known {
    /// What changes the pick most comes first. Show one at a time, below today's workout and after everything about
    /// pain.
    public func openQuestions(_ week: WeekSettings) -> [OpenQuestion] {
        var questions: [OpenQuestion] = []
        // Also in a week without runs: the easy days after a race hold for lifts too.
        if let possibleRace { questions.append(.wasRace(possibleRace)) }
        // Without a week, only someone who ran is asked about running.
        let runs = hasWeek ? week.mix.runs > 0 || race != nil : !history.runs.isEmpty
        if runs, log.needsLongestRun(on: today) { questions.append(.longestRun) }
        return questions
    }
}
