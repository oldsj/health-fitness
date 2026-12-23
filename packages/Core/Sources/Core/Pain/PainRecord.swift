import Foundation

/// One sore spot with its check-ins and visits. The state is always worked out from these, so
/// a correction or a check-in that arrives late gives the same result as if it had been there
/// all along.
///
/// The phone keeps the full record. The watch gets a `compacted` one, adds what it saw since,
/// and asks the same question.
public struct PainRecord: Hashable, Codable, Sendable {
    public let issue: PainIssue
    /// In any order, with every edit there is.
    public private(set) var checkIns: [PainCheckIn] = []
    public private(set) var visits: [Visit] = []
    /// Where a compacted record starts. Everything up to its day is already in it.
    private var checkpoint: PainFold?
    /// The visits in it, by ID.
    @Sorted private var visitsInCheckpoint: Set<String> = []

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

    /// The same record with check-ins from the last 14 days only, for the day snapshot.
    ///
    /// A check-in that arrives later but is older than those days can still cause a `stop`, and
    /// so can a visit that said "no running", or losing a visit that is in here. Everything else
    /// counts once the phone has it, so until then this record is the stricter one.
    public func compacted(
        on day: LocalDate, log: DayLog, config: PainConfig = PainConfig()
    ) -> PainRecord {
        let last = day.adding(days: -14)
        guard last >= checkpoint?.day ?? issue.openedOn else { return self }
        var result = self
        // Through today, because what is still to come on `last` isn't in the future anymore.
        result.checkpoint = fold(through: day, log: log, config: config).first { $0.day == last }
        result.visitsInCheckpoint = Set(counted.filter { $0.date <= last }.map(\.id))
        result.checkIns.removeAll { $0.day <= last }
        return result
    }

    /// The visits that count for this issue.
    var counted: [Visit] { Visit.counted(visits).filter { $0.issueID == issue.id } }

    /// Every day from the start of the record through `day`.
    func fold(through day: LocalDate, log: DayLog, config: PainConfig) -> [PainFold] {
        let first = checkpoint?.day.adding(days: 1) ?? issue.openedOn
        let day = max(day, checkpoint?.day ?? issue.openedOn)
        let context = PainContext(
            issue: issue, visits: visits(knownOn: day), log: log, config: config)
        let byDay = Dictionary(grouping: merged()) { min(max($0.day, first), day) }
            .mapValues { $0.map { seen($0) } }

        var days: [PainFold] = []
        var current: PainFold
        if let checkpoint {
            current = checkpoint
            if !visitsInCheckpoint.isSubset(of: counted.map(\.id)) { current.loseVisit() }
        } else {
            current = PainFold(opening: context, checkIns: byDay[issue.openedOn] ?? [])
        }
        days.append(current)
        while current.day < day {
            let next = current.day.adding(days: 1)
            current.advance(to: next, byDay[next] ?? [], context)
            days.append(current)
        }
        return days
    }

    /// One check-in for each moment, mornings first.
    private func merged() -> [PainCheckIn] {
        struct Key: Hashable {
            var day: LocalDate?
            var moment: PainCheckIn.Moment
        }
        var byKey: [Key: PainCheckIn] = [:]
        for checkIn in checkIns {
            // A workout has one check-in, even if a time zone change moved it to another day.
            let key = Key(day: checkIn.moment == .morning ? checkIn.day : nil, moment: checkIn.moment)
            byKey[key] = byKey[key]?.merged(with: checkIn) ?? checkIn
        }
        func order(_ checkIn: PainCheckIn) -> (LocalDate, Int, String) {
            switch checkIn.moment {
            case .morning: (checkIn.day, 0, "")
            case .afterSession(let id): (checkIn.day, 1, id)
            }
        }
        return byKey.values.sorted { order($0) < order($1) }
    }

    private func seen(_ checkIn: PainCheckIn) -> SeenCheckIn {
        var session = checkIn.session
        if case .afterSession(let id) = checkIn.moment, session?.id == nil {
            session = session.map { PainSession(id: id, day: $0.day, kind: $0.kind) }
        }
        return SeenCheckIn(
            day: checkIn.day, isMorning: checkIn.moment == .morning, session: session, during: checkIn.during,
            thisMorning: checkIn.thisMorning, signsAnswered: checkIn.signsAnswered,
            signs: checkIn.signs.on,
            isLate: checkpoint.map { checkIn.day <= $0.day } ?? false)
    }

    /// The ones that count, oldest first. A visit dated in the future clears nothing yet, but
    /// "no running" holds from now on.
    private func visits(knownOn day: LocalDate) -> [Visit] {
        counted.compactMap { visit in
            var visit = visit
            let isStop = visit.result != .ok
            if let checkpoint, visit.date <= checkpoint.day, !visitsInCheckpoint.contains(visit.id) {
                // It came in late. An OK from back then says nothing about the check-ins since.
                guard isStop else { return nil }
                visit.date = checkpoint.day.adding(days: 1)
                visit.ridingOK = nil
            }
            if visit.date > day, isStop {
                visit.date = day
                visit.ridingOK = nil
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
