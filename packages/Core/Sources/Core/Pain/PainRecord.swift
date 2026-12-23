import Foundation

/// One sore spot with its check-ins and visits. The state is always worked out from these, so
/// a correction or a check-in that arrives late gives the same result as if it had been there
/// all along.
///
/// The watch gets the whole record of every open issue, adds what it saw since, and asks the
/// same question.
public struct PainRecord: Hashable, Codable, Sendable {
    public let issue: PainIssue
    /// In any order, with every edit there is.
    public private(set) var checkIns: [PainCheckIn] = []
    public private(set) var visits: [Visit] = []

    /// - Parameter visits: Of every issue, because a correction can move a visit from one to
    ///   another. `Visit.counted` decides which of them count.
    public init(issue: PainIssue, checkIns: [PainCheckIn] = [], visits: [Visit] = []) {
        self.issue = issue
        add(checkIns: checkIns, visits: visits)
    }

    /// Adds what this record hasn't seen. Adding something twice changes nothing.
    public mutating func add(checkIns: [PainCheckIn] = [], visits: [Visit] = []) {
        for checkIn in checkIns where checkIn.issueID == issue.id && !self.checkIns.contains(checkIn) {
            self.checkIns.append(checkIn)
        }
        // A correction elsewhere can be the reason that a visit here no longer counts.
        for visit in visits
        where (visit.issueID == issue.id || visit.replaces != nil) && !self.visits.contains(visit) {
            self.visits.append(visit)
        }
    }

    /// The visits that count for this issue.
    var counted: [Visit] { Visit.counted(visits).filter { $0.issueID == issue.id } }

    /// Every day from the opening through `day`.
    func fold(through day: LocalDate, log: DayLog, config: Config) -> [PainFold] {
        let day = max(day, issue.openedOn)
        let context = PainContext(
            issue: issue, visits: visits(knownOn: day), log: log, config: config.pain,
            training: config.training)
        let byDay = Dictionary(grouping: merged(severe: config.pain.severe)) {
            min(max($0.day, issue.openedOn), day)
        }
        var current = PainFold(opening: context, checkIns: byDay[issue.openedOn] ?? [])
        var days = [current]
        while current.day < day {
            let next = current.day.adding(days: 1)
            current.advance(to: next, byDay[next] ?? [], context)
            days.append(current)
        }
        return days
    }

    /// One check-in for each moment, mornings first.
    private func merged(severe: Int) -> [SeenCheckIn] {
        struct Key: Hashable {
            var day: LocalDate?
            var moment: PainCheckIn.Moment
        }
        // A workout has one check-in, even if a time zone change moved it to another day.
        let versions = Dictionary(grouping: checkIns) {
            Key(day: $0.moment == .morning ? $0.day : nil, moment: $0.moment)
        }
        func order(_ checkIn: PainCheckIn) -> (LocalDate, Int, String) {
            switch checkIn.moment {
            case .morning: (checkIn.day, 0, "")
            case .afterSession(let id): (checkIn.day, 1, id)
            }
        }
        return versions.values.map { versions in
            let merged = versions.dropFirst().reduce(versions[0]) { $0.merged(with: $1) }
            return (merged, SeenCheckIn(merged, severeAt: Self.severeAt(versions, merged, severe)))
        }
        .sorted { order($0.0) < order($1.0) }.map(\.1)
    }

    /// When pain of 7 or more was last reported. A lower answer from the other device wins as a
    /// number, but doesn't take this back. Like any sign, that takes a correction of the report.
    private static func severeAt(
        _ versions: [PainCheckIn], _ merged: PainCheckIn, _ severe: Int
    ) -> Date? {
        func times(_ checkIn: PainCheckIn) -> [Date] {
            [checkIn.during, checkIn.thisMorning].compactMap(\.self).filter { $0.value >= severe }.map(\.at)
        }
        // The report stored beside a number has its time, and then speaks for it.
        let reported = Set((merged.signs[.severePain] ?? []).map(\.at))
        let unreported = versions.flatMap(times).filter { !reported.contains($0) }
        return (unreported + times(merged)).max()
    }

    /// The ones that count, oldest first. A visit dated in the future clears nothing yet, but
    /// "no running" holds from now on.
    private func visits(knownOn day: LocalDate) -> [Visit] {
        counted.compactMap { visit in
            var visit = visit
            if case .noRunning(let until) = visit.result {
                // It was over before it began, so it says nothing, and clears nothing.
                if let until, until <= visit.date, visit.date >= issue.openedOn { return nil }
                if visit.date > day {
                    visit.date = day
                    visit.ridingOK = nil
                }
            }
            return visit
        }.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            // At the very same moment, "no running" has the last word.
            if $0.at != $1.at { return $0.at < $1.at }
            if ($0.result == .ok) != ($1.result == .ok) { return $0.result == .ok }
            return $0.id < $1.id
        }
    }
}
