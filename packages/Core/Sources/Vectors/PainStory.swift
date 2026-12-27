import Core
import Foundation

/// One invented sore spot from `vectors/pain.json`. The format is described in
/// `vectors/README.md`. Days are counted from the day it was opened, so a story can start on
/// any date.
public struct PainStory: Decodable, Sendable {
    public struct Issue: Decodable, Sendable {
        public struct Had: Decodable, Sendable {
            public let days: Int
            public let trend: PainIssue.Trend
            public let during: Int
            public let morning: Int
            /// Days with a run, or a lift for an arm or shoulder: last week, then the week before.
            public let sessionDays: [Int]
            /// Days with a lift, for a spot in the back, hips or legs.
            public let liftDays: [Int]?
        }

        public struct Before: Decodable, Sendable {
            public let usualWeekKm: Double?
            public let hasRunIn90Days: Bool?
            public let twoWeekAverageKm: Double?
            public let longestKm: Double?
        }

        public let area: BodyArea
        public let answer: TissueAnswer?
        public let signs: Set<PainSign>?
        public let strainedDaysAgo: Int?
        public let had: Had?
        public let before: Before?
    }

    public struct CheckIn: Decodable, Sendable {
        public let day: Int
        /// With `until`: again every so many days, up to and including that day.
        public let every: Int?
        public let until: Int?
        /// Worst pain in yesterday's session.
        public let during: Int?
        /// What that session was. A run if left out.
        public let session: PainSession.Kind?
        public let morning: Int?
        public let signs: Set<PainSign>?
    }

    public struct Visit: Decodable, Sendable {
        public enum Result: String, Decodable, Sendable {
            case ok
            case noRunning = "no_running"
        }

        public let day: Int
        public let result: Result
        public let ridingOk: Bool?
        public let untilDay: Int?
        public let pain: Int
        public let maxPain: Int?
        public let longestRunKm: Double?
        public let noSpeed: Bool?
        public let tissue: Tissue?
        public let signs: Set<PainSign>

        fileprivate var limits: Core.Visit.Limits? {
            guard maxPain != nil || longestRunKm != nil || noSpeed != nil else { return nil }
            return .init(maxPain: maxPain, longestRunKm: longestRunKm, noSpeed: noSpeed == true)
        }
    }

    public struct Expected: Decodable, Sendable {
        public let day: Int
        public let state: PainState
        public let needsCheckIn: Bool?
        public let speed: Bool?
        public let growth: Bool?
        public let maxRunKm: Double?
        public let maxWeekKm: Double?
        public let ride: RideLimit?
        /// How many times "worth having someone look at it" has come up by then.
        public let suggestions: Int?
    }

    public let id: String
    public let title: String
    public let issue: Issue
    public let checkIns: [CheckIn]?
    public let visits: [Visit]?
    public let expect: [Expected]

    /// Reads a whole file.
    public static func read(_ data: Data) throws -> [PainStory] {
        struct File: Decodable {
            let format: Int
            let stories: [PainStory]
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(File.self, from: data)
        guard file.format == 1 else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unknown format"))
        }
        return file.stories
    }

    /// The story as records, up to and including `last` days after it was opened.
    ///
    /// - Parameter midnight: Any moment to count from. Only the order of the times matters:
    ///   check-ins are at 7 AM and visits at noon.
    public func record(openedOn: LocalDate, midnight: Date, through last: Int) -> PainRecord {
        func moment(_ day: Int, hour: Int) -> Date {
            midnight.addingTimeInterval(Double(day * 24 + hour) * 3_600)
        }
        func reports(_ signs: Set<PainSign>?, at moment: Date) -> [PainSign: [Report]] {
            Dictionary(
                uniqueKeysWithValues: (signs ?? []).map { ($0, [Report(at: moment, deviceID: "phone")]) })
        }
        let days = issue.had?.sessionDays ?? []
        let isLifts = !issue.area.affectsRunning
        let lifts = isLifts ? days : issue.had?.liftDays ?? []
        let before = RunningBefore(
            usualWeekKm: issue.before?.usualWeekKm, hasRunIn90Days: issue.before?.hasRunIn90Days,
            twoWeekAverageKm: issue.before?.twoWeekAverageKm,
            longestKm: issue.before?.longestKm, runDaysLastWeek: isLifts ? nil : days.first,
            runDaysWeekBefore: isLifts ? nil : days.last, liftDaysLastWeek: lifts.first,
            liftDaysWeekBefore: lifts.last)
        let opened = PainIssue(
            id: id, area: issue.area, openedOn: openedOn, signs: reports(issue.signs, at: moment(0, hour: 7)),
            tissueAnswer: issue.answer ?? .notSure,
            strainedOn: issue.strainedDaysAgo.map { openedOn.adding(days: -$0) },
            alreadyHad: issue.had.map {
                PainIssue.AlreadyHad(
                    since: openedOn.adding(days: -$0.days), trend: $0.trend, usualDuring: $0.during,
                    usualMorning: $0.morning)
            }, before: before)

        var record = PainRecord(issue: opened)
        for entry in checkIns ?? [] {
            for day in stride(from: entry.day, through: entry.until ?? entry.day, by: entry.every ?? 1)
            where day <= last {
                let at = moment(day, hour: 7)
                record.add(checkIns: [
                    PainCheckIn(
                        issueID: id, day: openedOn.adding(days: day), moment: .morning,
                        session: entry.during.map { _ in
                            PainSession(day: openedOn.adding(days: day - 1), kind: entry.session ?? .run)
                        },
                        during: entry.during.map { PainLevel($0, at: at) },
                        thisMorning: entry.morning.map { PainLevel($0, at: at) }, signsAnswered: true,
                        signs: reports(entry.signs, at: at))
                ])
            }
        }
        for (index, visit) in (visits ?? []).enumerated() where visit.day <= last {
            record.add(visits: [
                Core.Visit(
                    id: "\(id)-visit-\(index)", issueID: id, date: openedOn.adding(days: visit.day),
                    at: moment(visit.day, hour: 12), seenBy: .physio, painThatDay: visit.pain,
                    result: visit.result == .ok
                        ? .ok : .noRunning(until: visit.untilDay.map { openedOn.adding(days: $0) }),
                    ridingOK: visit.ridingOk, tissue: visit.tissue,
                    limits: visit.limits,
                    signs: visit.signs)
            ])
        }
        return record
    }
}
