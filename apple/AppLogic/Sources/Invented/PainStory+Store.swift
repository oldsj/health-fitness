import AppLogic
import Core
import Foundation
import Store
@_exported import Vectors

extension PainStory {
    /// The last day of the story, counted from the day it was opened.
    public var lastDay: Int { expect.map(\.day).max() ?? 0 }

    /// Writes the story into the database, with its last day today, through the same functions that the
    /// screens use. Returns the sore spot.
    ///
    /// - Parameter last: Stop after this day of the story.
    @discardableResult
    public func write(
        into store: Store, health: HealthImport.Progress, now: Date, calendar: Calendar,
        through last: Int? = nil
    ) throws -> RecordID {
        let last = last ?? lastDay
        let zone = calendar.timeZone
        let midnight = calendar.date(byAdding: .day, value: -last, to: calendar.startOfDay(for: now))!
        func moment(_ day: Int, _ hour: Int) -> Date {
            calendar.date(byAdding: .day, value: day, to: midnight)!.addingTimeInterval(Double(hour) * 3_600)
        }
        let opened = LocalMoment(midnight.addingTimeInterval(12 * 3_600), in: zone)!.day
        let story = record(openedOn: opened, midnight: midnight, through: last)

        // What the check-ins are about.
        try store.write(now: moment(0, 6)) { writer in
            for session in story.checkIns.compactMap(\.session) {
                let start = calendar.date(
                    byAdding: .hour, value: 18, to: moment(session.day.days(since: opened), 0))!
                try writer.save(
                    Store::Workout(
                        type: session.kind.rawValue, startedAt: Moment(start),
                        endedAt: Moment(start.addingTimeInterval(1_800)), day: Day(session.day),
                        tz: zone.identifier, sourceBundle: "com.example.story",
                        km: session.kind == .run ? 4 : nil))
            }
        }

        var spot: RecordID?
        let atOpening = try store.read { try Known($0, health: health, now: moment(0, 7), in: zone) }
        let config = atOpening.config
        try store.write(now: moment(0, 7)) { writer in
            spot = try writer.open(
                story.issue, isNew: story.issue.alreadyHad == nil, asked: [], log: atOpening.log,
                config: config)
        }
        guard let spot else { return .new() }
        for checkIn in story.checkIns.sorted(by: { $0.day < $1.day }) {
            let day = checkIn.day.days(since: opened)
            try store.write(now: moment(day, 7)) { writer in
                var answers = CheckInAnswers()
                answers.during = checkIn.during?.value
                answers.thisMorning = checkIn.thisMorning?.value
                answers.signs = Set(checkIn.signs.keys)
                let ask = CheckInAsk(
                    moment: .morning, day: checkIn.day, session: nil, asksDuring: checkIn.during != nil,
                    asksThisMorning: true, shown: nil)
                try writer.saveCheckIn(answers, to: ask, issue: spot, config: config, today: checkIn.day)
            }
        }
        for visit in visits ?? [] where visit.day <= last {
            try store.write(now: moment(visit.day, 12)) { writer in
                try writer.save(
                    Store::Visit(
                        issueID: spot, date: Day(opened.adding(days: visit.day)), seenBy: .physio,
                        result: visit.result == .noRunning
                            ? .noRunning : visit.maxPain == nil ? .ok : .okWithLimits,
                        noRunUntil: visit.untilDay.map { Day(opened.adding(days: $0)) },
                        ridingOK: visit.ridingOk,
                        tissue: visit.tissue.flatMap { .init(rawValue: $0.rawValue) },
                        limits: visit.maxPain.map { .init(painMax: $0) }, signs: visit.signs.map(\.rawValue),
                        painAtVisit: visit.pain))
            }
        }
        return spot
    }
}
