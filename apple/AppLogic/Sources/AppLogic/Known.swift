import Core
import Foundation
import Store

/// The questions whose replies are kept as an `Answer`.
public enum Question {
    /// About a run: it was a race.
    public static let wasRace = "was_race"
    /// About a workout: it doesn't count.
    public static let leftOut = "left_out"
    /// About a lift from another app.
    public static let trainedLegs = "trained_legs"
    /// In kilometers. 0 is "I haven't run".
    public static let longestRunKm = "longest_run_km"
}

extension Writer {
    /// Saves a reply. The latest one about the same thing counts.
    public func answer(
        _ question: String, _ value: JSON, on day: LocalDate, about workout: RecordID? = nil
    ) throws {
        try save(Answer(day: Day(day), question: question, workoutUUID: workout, value: value))
    }
}

/// Everything the rules look at, read from the database in one go and turned into the types of `Core`.
///
/// Anything here that can't be read is an error. Leaving it out would look like "nothing wrong".
public struct Known: Sendable {
    /// A sore spot that is open or has settled. Not one that was closed as a mistake.
    public struct Spot: Identifiable, Sendable {
        public let issue: Saved<Store::PainIssue>
        /// Oldest first.
        public let checks: [Saved<PainCheck>]
        public let record: PainRecord
        public let status: PainStatus
        public var id: RecordID { issue.id }
    }

    public let today: LocalDate
    public let config: Core::Config
    /// From Health, each once, oldest first. Without what the user left out.
    public let workouts: [Saved<Workout>]
    public let races: Set<RecordID>
    public let leftOut: [Saved<Workout>]
    /// Lifts of today and yesterday from another app that may have trained legs. Nobody has said yet.
    public let liftsToAskAbout: [Saved<Workout>]
    /// How many copies from other apps don't count.
    public let copies: Int
    public let spots: [Spot]
    public let visits: [Saved<Store::Visit>]
    /// Being ill and emergency signs that still count.
    public let reports: [OpenReport]
    public let wellbeing: Wellbeing
    public let input: DailyInput
    public let rules: DailyRules

    public var log: DayLog { input.log }

    public init(_ reader: Reader, health: HealthImport.Progress, now: Date, in timeZone: TimeZone) throws {
        guard let today = LocalMoment(now, in: timeZone)?.day else { throw StoreError.damaged("the date") }
        self.today = today
        config = try Core::Config(reader.config()?.body)
        let profile = try reader.profile()?.body

        // Workouts, with what the user said about them.
        let all = try reader.all(Workout.self)
        var groups = Dictionary(grouping: all.filter { !$0.body.counts }) { $0.body.groupID ?? $0.id }
        for workout in all where workout.body.counts { groups[workout.id, default: []].append(workout) }
        let answers = try reader.all(Answer.self).sorted {
            ($0.editedAt, $0.deviceID) < ($1.editedAt, $1.deviceID)
        }
        /// The latest reply about a workout or a copy of it. Which copy counts can change.
        func reply(_ question: String, about id: RecordID) -> JSON? {
            let ids = Set((groups[id] ?? []).map(\.id))
            return answers.last {
                $0.body.question == question && $0.body.workoutUUID.map(ids.contains) ?? false
            }?.body.value
        }
        let counted = all.filter(\.body.counts).sorted { $0.body.startedAt < $1.body.startedAt }
        copies = all.count - counted.count
        leftOut = counted.filter { reply(Question.leftOut, about: $0.id) == .bool(true) }
        let isLeftOut = Set(leftOut.map(\.id))
        let workouts = counted.filter { !isLeftOut.contains($0.id) }
        self.workouts = workouts
        let races = Set(workouts.map(\.id).filter { reply(Question.wasRace, about: $0) == .bool(true) })
        self.races = races

        liftsToAskAbout = workouts.filter { workout in
            workout.body.type == "lift" && workout.body.liftSessionID == nil
                && profile?.liftsTrainLegs != true
                && today.days(since: workout.body.day.date) <= 1
                && reply(Question.trainedLegs, about: workout.id) == nil
        }

        let stated = answers.last { $0.body.question == Question.longestRunKm }?.body.value
        let log = DayLog(
            runs: workouts.filter { $0.body.type == "run" }.map { Run($0, isRace: races.contains($0.id)) },
            lifts: workouts.filter { $0.body.type == "lift" }.map { lift in
                let legs = reply(Question.trainedLegs, about: lift.id).flatMap(Bool.init(json:))
                return Lift(lift, trainedLegs: legs ?? (profile?.liftsTrainLegs == true ? true : nil))
            },
            rides: workouts.filter { $0.body.type == "ride" }.map(Ride.init),
            from: health.knownFrom(in: timeZone),
            through: health.lastRead.flatMap { LocalMoment($0, in: timeZone)?.day } ?? today,
            statedLongestKm: stated.flatMap(Double.init(json:)), config: config.training)

        // Sore spots.
        let config = config
        let visits = try reader.visits()
        self.visits = visits
        let coreVisits = try visits.map { try Core::Visit($0, among: visits) }
        let loading = all.sorted { $0.body.startedAt < $1.body.startedAt }.filter(\.body.loadsBody)
        spots = try reader.issues().filter { $0.body.closedOn == nil }.map { issue in
            let checks = try reader.painChecks(issue: issue.id)
            let record = PainRecord(
                issue: try Core::PainIssue(issue),
                checkIns: try checks.map { try PainCheckIn($0, workouts: loading) }, visits: coreVisits)
            return Spot(
                issue: issue, checks: checks, record: record,
                status: record.status(on: today, log: log, config: config))
        }

        // How the user feels.
        reports = try reader.openReports()
        let feel = WellbeingLog(days: try reader.all(DayFeel.self).map(WellbeingDay.init))
        wellbeing = feel.status(on: today, training: log, config: config.pain)
        input = DailyInput(
            day: today, log: log, wellbeing: feel, pain: spots.map(\.record),
            hasNewSoreSpot: try reader.answer(to: Answer.newSoreSpot, on: Day(today))?.body.value
                == .bool(true),
            plannedKm: 0)
        rules = DailyRules(input, config: config)
    }
}

// MARK: From storage to the rules

extension Core::Config {
    /// The saved settings on top of the defaults. The rules refuse one that is too loose.
    public init(_ saved: Store::Config?) throws {
        self.init()
        guard let saved else { return }
        self = try JSONDecoder().decode(Self.self, from: Data(saved.values.json.text.utf8))
        version = saved.version
    }
}

extension Effort {
    fileprivate init?(_ workout: Workout) {
        guard let effort = workout.effort, effort > 0 else { return nil }
        self.init(effort, by: workout.effortSource == .user ? .user : .apple)
    }
}

extension Workout {
    fileprivate var minutes: Double { activeMin ?? endedAt.date.timeIntervalSince(startedAt.date) / 60 }
}

extension Run {
    fileprivate init(_ saved: Saved<Workout>, isRace: Bool) {
        let run = saved.body
        let kind: RunKind? = isRace ? .race : run.runClass.flatMap { RunKind(rawValue: $0.rawValue) }
        // A run without a distance still counts as a run.
        self.init(
            id: saved.id.text, day: run.day.date, start: run.startedAt.date, minutes: run.minutes,
            km: run.km ?? 0, kind: kind, effort: Effort(run))
    }
}

extension Lift {
    fileprivate init(_ saved: Saved<Workout>, trainedLegs: Bool?) {
        self.init(
            id: saved.id.text, day: saved.body.day.date, minutes: saved.body.minutes,
            effort: Effort(saved.body),
            legs: trainedLegs.map { $0 ? .trained : .none } ?? .unknown,
            isFromOtherApp: saved.body.liftSessionID == nil)
    }
}

extension Ride {
    fileprivate init(_ saved: Saved<Workout>) {
        self.init(
            id: saved.id.text, day: saved.body.day.date, minutes: saved.body.minutes,
            effort: Effort(saved.body), isPlanned: saved.body.plannedSessionID != nil)
    }
}

extension Core::Report {
    fileprivate init(_ saved: Store::Report) {
        // Closing a sore spot takes back what was in it. That only matters while it is closed.
        let cleared = saved.cleared.flatMap { cleared in
            Clearing.Reason(rawValue: cleared.reason.rawValue).map {
                Clearing($0, day: cleared.on.date, at: cleared.at.date)
            }
        }
        self.init(at: saved.at.date, deviceID: saved.deviceID.text, cleared: cleared)
    }
}

extension WellbeingDay {
    fileprivate init(_ saved: Saved<DayFeel>) throws {
        let feel = saved.body
        self.init(
            day: feel.day.date,
            feel: feel.feel.map { answer in
                FeelAnswer(Feel(rawValue: answer.value.rawValue)!, at: answer.at.date)
            },
            ill: feel.ill?.reports.map(Core::Report.init) ?? [],
            emergencies: try feel.emergency.known())
    }
}

extension [String: Flag] {
    /// With the names the rules know. One they don't know was saved by a newer version of the app, and
    /// must not be ignored.
    fileprivate func known<Name: RawRepresentable<String>>() throws -> [Name: [Core::Report]] {
        try reduce(into: [:]) { result, sign in
            guard let name = Name(rawValue: sign.key) else { throw StoreError.fromNewerApp }
            result[name] = sign.value.reports.map(Core::Report.init)
        }
    }
}

extension Core::PainIssue {
    fileprivate init(_ saved: Saved<Store::PainIssue>) throws {
        let issue = saved.body
        guard let area = BodyArea(rawValue: issue.area) else { throw StoreError.fromNewerApp }
        let opening = try issue.opening.map(Opening.read) ?? Opening()
        self.init(
            id: saved.id.text, area: area, side: issue.side.flatMap { BodySide(rawValue: $0.rawValue) },
            openedOn: issue.openedOn.date, signs: try issue.signs.known(), tissueAnswer: opening.tissueAnswer,
            strainedOn: opening.strainedOn, before: opening.before,
            isShortStrip: opening.isShortStrip, waitsUntilPainFree: opening.waitsUntilPainFree)
        if let since = issue.hadSince, let trend = issue.trend, let during = issue.usualDuring,
            let morning = issue.usualMorning
        {
            alreadyHad = AlreadyHad(
                since: since.date, trend: Trend(rawValue: trend.rawValue)!, usualDuring: during,
                usualMorning: morning)
        }
    }
}

extension PainCheckIn {
    fileprivate init(_ saved: Saved<PainCheck>, workouts: [Saved<Workout>]) throws {
        let check = saved.body
        var session: PainSession?
        switch check.moment {
        case .afterSession:
            session = workouts.first { $0.id == check.workoutUUID }.flatMap(PainSession.init)
        case .morning:
            // The last one before it, if there was one that day or the days before.
            if check.during != nil {
                session = workouts.last { $0.body.day < check.day && $0.body.counts }
                    .flatMap(PainSession.init)
            }
        }
        self.init(
            issueID: check.issueID.text, day: check.day.date,
            moment: check.moment == .morning
                ? .morning : .afterSession(id: (check.workoutUUID ?? saved.id).text),
            session: session, during: check.during.map { PainLevel($0.value, at: $0.at.date) },
            thisMorning: check.thisMorning.map { PainLevel($0.value, at: $0.at.date) },
            signsAnswered: check.signs != nil, signs: try (check.signs ?? [:]).known())
    }
}

extension PainSession {
    fileprivate init?(_ workout: Saved<Workout>) {
        guard let kind = Kind(rawValue: workout.body.type) else { return nil }
        self.init(id: workout.id.text, day: workout.body.day.date, kind: kind)
    }
}

extension Workout {
    /// A walk doesn't bring up a check-in.
    var loadsBody: Bool { type != "walk" }
}

extension Core::Visit {
    fileprivate init(_ saved: Saved<Store::Visit>, among all: [Saved<Store::Visit>]) throws {
        let visit = saved.body
        // A correction counts from when the visit was first entered, or it would cover signs from in
        // between. If the first one isn't here, it covers nothing.
        var first = saved
        var entered = saved.editedAt.date
        var seen: Set = [saved.id]
        while let before = first.body.replacesID, seen.insert(before).inserted {
            guard let earlier = all.first(where: { $0.id == before }) else {
                entered = .distantPast
                break
            }
            first = earlier
            entered = min(entered, earlier.editedAt.date)
        }
        let result: Result =
            switch visit.result {
            case .ok, .okWithLimits: .ok
            case .noRunning: .noRunning(until: visit.noRunUntil?.date)
            case .withdrawn: .withdrawn
            }
        let signs = try visit.signs.map { name in
            guard let sign = PainSign(rawValue: name) else { throw StoreError.fromNewerApp }
            return sign
        }
        self.init(
            id: saved.id.text, issueID: visit.issueID.text, date: visit.date.date, at: entered,
            seenBy: SeenBy(rawValue: visit.seenBy.rawValue)!,
            // Unknown is the lowest, so that new pain counts soonest.
            painThatDay: visit.painAtVisit ?? 0, result: result, ridingOK: visit.ridingOK,
            tissue: visit.tissue.flatMap { Core::Tissue(rawValue: $0.rawValue) },
            limits: visit.limits.map { limits in
                Limits(
                    maxPain: limits.painMax, longestRunKm: limits.longestKm, runsPerWeek: limits.runsPerWeek,
                    noSpeed: limits.noSpeed ?? false, noHills: limits.noHills ?? false,
                    avoidExercises: Set(limits.avoid ?? []), until: visit.limitsUntil?.date)
            }, signs: Set(signs), replaces: visit.replacesID?.text)
    }
}
