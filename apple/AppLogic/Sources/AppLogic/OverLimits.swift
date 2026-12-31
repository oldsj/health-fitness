import Core
import Foundation
import Store

/// What was done over a limit, as far as that is saved: past the day's distance, hard on an easy day, ill, or with an
/// area that hurt too much. Such a result stays in the list. The app just makes nothing of it.
///
/// Only the last 90 days are known well enough. What is older counts as within the limits, and nothing depends on it.
struct OverLimits {
    /// The parts of a saved pick that say what a run could be that day.
    private struct Output: Decodable {
        struct Picked: Decodable { var kind: WorkoutKind }
        struct Facts: Decodable { var running: Running? }
        struct Running: Decodable { var capKm: Double }

        var pick: Picked
        var isDone: Bool
        var limits: Limits
        var facts: Facts
    }

    private let first: LocalDate
    private let config: Core::Config
    private let log: DayLog
    private let spots: [(record: PainRecord, changes: [PainRecord.Change])]
    private let ill: [(from: LocalDate, to: LocalDate?)]
    private let picks: [LocalDate: Output]
    private let margin: Double

    static func first(before today: LocalDate) -> LocalDate {
        today.adding(days: 1 - HealthImport.months * 30)
    }

    /// - Parameter picks: Of the days with a run, from `first` on.
    init(_ picks: [Saved<Store::Pick>], _ known: Known, config records: RecordConfig = RecordConfig()) {
        (config, log, margin) = (known.config, known.log, 1 + records.capMargin / 100)
        first = Self.first(before: known.today)
        spots = known.spots.map { spot in
            let changes = spot.record.changes(through: known.today, log: known.log, config: known.config)
            return (spot.record, changes)
        }
        ill = known.history.wellbeing.days.flatMap { day in
            let reports = (day.ill + day.emergencies.values.flatMap(\.self)).filter {
                $0.cleared?.reason != .mistake
            }
            return reports.map { (day.day, $0.cleared?.day) }
                + (day.feel?.feel == .ill ? [(day.day, day.day.adding(days: 1))] : [])
        }
        let saved = picks.sorted { ($0.editedAt, $0.deviceID) < ($1.editedAt, $1.deviceID) }
        // The last one from before the run was done. One that can't be read was made by another version, and then
        // that day's limits aren't known.
        self.picks = Dictionary(grouping: saved, by: \.body.day.date).compactMapValues { picks in
            picks.reversed().lazy.compactMap {
                try? JSONDecoder().decode(Output.self, from: Data($0.body.output.text.utf8))
            }.first { !$0.isDone }
        }
    }

    /// - Parameters:
    ///   - most: What our own recorder let it go, if it was one of ours.
    ///   - isRace: A race has no cap, and is meant to be hard.
    func run(on day: LocalDate, km: Double?, most: Double?, effort: Double?, isRace: Bool) -> Bool {
        guard day >= first else { return false }
        if isBad(on: day, where: \.affectsRunning) { return true }
        guard !isRace else { return false }
        let pick = picks[day]
        let cap = most ?? [pick?.facts.running?.capKm, pick?.limits.maxRunKm].compactMap(\.self).min()
        if let km, let cap, km > cap * margin { return true }
        guard let effort, effort >= config.training.hardEffort, let pick else { return false }
        return pick.pick.kind == .easy || pick.limits.blockedRuns.contains(.quality)
    }

    /// - Parameter areas: What the exercise loads.
    func lift(on day: LocalDate, areas: Set<BodyArea>) -> Bool {
        day >= first && isBad(on: day, where: areas.contains)
    }

    /// Ill that day, or with an area that was at `stop` or `worse`. Then nothing is said about a best.
    func isPaused(on day: LocalDate, where loads: (BodyArea) -> Bool) -> Bool {
        ill.contains { ill in ill.from <= day && ill.to.map { day < $0 } != false }
            || spots.contains { record, changes in
                loads(record.issue.area) && changes.last { $0.day <= day }?.state.isBad == true
            }
    }

    /// Or with an area that hurt over its limit during it or the next morning.
    private func isBad(on day: LocalDate, where loads: (BodyArea) -> Bool) -> Bool {
        if isPaused(on: day, where: loads) { return true }
        return spots.contains { record, _ in
            guard loads(record.issue.area), record.issue.openedOn <= day.adding(days: 1) else { return false }
            let pains = record.checkIns.flatMap { check -> [Int] in
                let isMorning = check.moment == .morning
                let session = check.session?.day ?? (isMorning ? check.day.adding(days: -1) : check.day)
                return [
                    session == day ? check.during?.value : nil,
                    isMorning && check.day == day.adding(days: 1) ? check.thisMorning?.value : nil,
                ].compactMap(\.self)
            }
            guard let pain = pains.max(), pain > 0 else { return false }
            return pain > record.status(on: max(day, record.issue.openedOn), log: log, config: config).maxPain
        }
    }
}

extension Core::PainState {
    /// Nothing is compared, and no next mark is shown, for what loads this area.
    var isBad: Bool { self == .stop || self == .worse }
}
