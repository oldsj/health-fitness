import Core
import Foundation
import Store

/// The questions whose replies are kept as an `Answer`.
public enum Question {
    /// About a run: it was a race.
    public static let wasRace = "was_race"
    /// About a workout: it doesn't count.
    public static let leftOut = "left_out"
    /// About a run: its distance isn't right, so nobody knows how far it went.
    public static let wrongDistance = "wrong_distance"
    /// About a lift from another app.
    public static let trainedLegs = "trained_legs"
    /// About a run, or about one exercise in a lift: it is no record. Only `RecordLog` looks at it.
    public static let notARecord = Answer.notARecord
    /// Where runs were that Health doesn't say it of. Only `RecordLog` looks at it.
    static let runPlace = Answer.runPlace
    /// In kilometers. 0 is "I haven't run".
    public static let longestRunKm = "longest_run_km"
    /// About a usual rest day that a missed day opened, on that day: it stays a rest day.
    public static let keepRest = "keep_rest"
    /// About one source of the past, for good and not for a day: nothing older will come. It can be taken back.
    public static func nothingOlder(_ source: PastSource) -> String { "nothing_older_\(source.rawValue)" }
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

    public let moment: LocalMoment
    public var today: LocalDate { moment.day }
    /// On a new phone, and on its watch: the user's server has data that isn't here yet. A stop may be among it, so
    /// there is no pick before it is.
    public let waitsForServer: Bool
    /// The settings of the engine, with the part of them that is in the profile.
    public let config: Core::Config
    /// From Health, each once, oldest first, as far back as the app looks for a pick. Without what the user
    /// left out.
    public let workouts: [Saved<Store::Workout>]
    /// Of the last 28 days, oldest first.
    public let recentRuns: [FinishedRun]
    public var weekRuns: [FinishedRun] { recentRuns.filter { $0.run.day.weekStart == today.weekStart } }
    public let races: Set<RecordID>
    /// Runs whose distance the user called wrong, so it is unknown.
    public let wrongDistance: Set<RecordID>
    public let leftOut: [Saved<Store::Workout>]
    /// Lifts of today and yesterday from another app that may have trained legs. Nobody has said yet, and nobody
    /// logged its sets.
    public let liftsToAskAbout: [Saved<Store::Workout>]
    /// The work sets of each lift in `workouts` that was logged, here or in a file.
    public let liftSets: [RecordID: Int]
    /// How many copies from other apps don't count, in the last 90 days.
    public let copies: Int
    public let spots: [Spot]
    public let visits: [Saved<Store::Visit>]
    /// Being ill and emergency signs that still count.
    public let reports: [OpenReport]
    public let wellbeing: Wellbeing
    /// The user said on the watch that something new is sore, and hasn't described it yet.
    public let hasNewSoreSpot: Bool
    /// What the user chose for today under Change today.
    public let choice: Core::Choice?
    /// What the pick is made from. On the watch only what it saw itself.
    public internal(set) var history: History
    /// Its training, day by day.
    public let log: DayLog
    /// The last 80 nights that Health has, oldest first. `nil` until all of them were read, and as long
    /// as there is none.
    public let nights: [NightValues]?
    /// How much of the past is here. On the watch it is what the phone has.
    public let pastFacts: PastFacts
    /// All 90 days that the rules look at were read, on the phone. Until then nothing says how far back they are
    /// known: a pick from one month can allow more than one from all of it. So there is none, and recording has
    /// the limits of someone whose past nobody knows.
    ///
    /// A week that has nothing but lifts can do without it (`hasOnlyLifts`).
    public let isPastRead: Bool
    /// Lifts are all that the week has, and there is no race.
    let hasOnlyLifts: Bool
    /// On the watch: the day that the phone sent, which everything here is on top of.
    public let sent: SentDay?
    /// On the watch: what was said about a sore spot isn't the same here and in the day from the phone. A
    /// pick could leave out a stop, so there is none until both have arrived.
    public let isBehind: Bool
    /// What sore spots rule out during a run or a lift, which can't wait until both have arrived: whatever
    /// either of the two says, until they agree. The pick doesn't look at this.
    let limitsNow: [Core::Limits]
    /// A calf that can be a blood clot, whichever of the two says so. No training of any kind until someone has
    /// looked at it.
    public let hasPossibleClot: Bool
    let past: PastPicks
    /// What the user took from suggestions.
    let uses: PlanUses
    var inputCounter: Int
    /// What an answer about a run is kept under: its workout in Health, or else our own record of it.
    let runRecords: [String: RecordID]
    /// How far back workouts are read, whatever the database has: 90 days for the rules, and as much more as
    /// the oldest of the last 30 mornings needs, back to its Monday. Years of records change nothing here.
    static let days = HealthImport.months * 30 + 40
    /// The race as it is saved. `nil` on the watch, which gets what it needs of it in the day.
    let goal: Saved<Goal>?
    /// The IDs of the notices about it.
    let toldBeforeRace: Set<RecordID>

    /// - Parameter sent: On the watch, the day from the phone.
    public init(
        _ reader: Reader, health: HealthImport.Progress, now: Date, in timeZone: TimeZone,
        sent: SentDay? = nil
    ) throws {
        guard let moment = LocalMoment(now, in: timeZone) else { throw StoreError.damaged("the date") }
        self.moment = moment
        waitsForServer = try sent?.waitsForServer ?? reader.waitsForServer()
        let today = moment.day
        let profile = try reader.profile()?.body
        let config = try sent?.snapshot.config ?? Core::Config(reader.config()?.body, profile)
        self.sent = sent
        self.config = config
        inputCounter = try reader.inputCounter()
        uses = try PlanUses(reader, today: today)
        choice = try uses.choice(on: today)
        let past = try PastPicks(reader, today: today, configVersion: config.version, uses: uses)
        self.past = past

        // Everything up to today. Without Health, what was done isn't known. A first import that stopped halfway
        // has nothing from after the day it began.
        isPastRead = sent != nil || health.lastRead != nil
        var history = History(
            from: isPastRead ? health.knownFrom(in: timeZone) : nil,
            through: (health.lastRead ?? health.startedAt).flatMap { LocalMoment($0, in: timeZone)?.day }
                ?? today,
            timeZone: timeZone.identifier)

        // Workouts, with what the user said about them. Tomorrow's too, for one who has just flown west.
        let oldest = min(today, history.through).adding(days: -Self.days)
        let all = try reader.all(Store::Workout.self, days: Day(oldest)...Day(today.adding(days: 1)))
        var groups = Dictionary(grouping: all.filter { !$0.body.counts }) { $0.body.groupID ?? $0.id }
        for workout in all where workout.body.counts { groups[workout.id, default: []].append(workout) }
        let answers = try reader.all(Answer.self).sorted {
            ($0.editedAt, $0.deviceID) < ($1.editedAt, $1.deviceID)
        }
        /// The latest reply about a workout or a copy of it. Which copy counts can change. Our own record of a run
        /// is one too, because it can be here before the workout.
        func reply(_ question: String, about id: RecordID, or record: RecordID? = nil) -> JSON? {
            let ids = Set((groups[id] ?? []).map(\.id) + [record].compactMap(\.self))
            return answers.last {
                $0.body.question == question && $0.body.workoutUUID.map(ids.contains) ?? false
            }?.body.value
        }
        let counted = all.filter(\.body.counts).sorted { $0.body.startedAt < $1.body.startedAt }
        let first = history.through.adding(days: 1 - HealthImport.months * 30)
        copies = all.count { !$0.body.counts && $0.body.day.date >= first }
        leftOut = counted.filter { reply(Question.leftOut, about: $0.id) == .bool(true) }
        let isLeftOut = Set(leftOut.map(\.id))
        let workouts = counted.filter { !isLeftOut.contains($0.id) }
        self.workouts = workouts

        let runsOfDay = Dictionary(grouping: workouts.filter { $0.body.type == "run" }) { $0.body.day.date }
        let recorded = try reader.recordedRuns(among: counted, today: today)
        func wasRace(_ id: RecordID, _ ours: RecordedRun?) -> Bool? {
            reply(Question.wasRace, about: id, or: ours?.session.id).flatMap(Bool.init(json:))
        }
        let races = Set(
            workouts.map(\.id).filter { id in
                wasRace(id, recorded.first { $0.workout?.id == id }) == true
            })
        self.races = races
        func isWrong(_ id: RecordID, _ ours: RecordedRun?) -> Bool {
            reply(Question.wrongDistance, about: id, or: ours?.session.id) == .bool(true)
        }
        wrongDistance = Set(
            workouts.map(\.id).filter { id in isWrong(id, recorded.first { $0.workout?.id == id }) })
        /// The pick says what kind of run it was meant to be. That is no word on one that went much further, also
        /// if it was started from there.
        func mayBeRace(_ said: Bool?, _ kind: RunKind?, on day: LocalDate, km: Double?) -> Bool? {
            if said == false { return false }
            return kind == nil || past.isAsPlanned(on: day, km: km, config.training) ? nil : true
        }
        var runRecords: [String: RecordID] = [:]
        let sentLog = sent?.snapshot.derived.log
        history.runs = workouts.filter { $0.body.type == "run" }.map { run in
            let day = run.body.day.date
            // Its plan says it, or else the pick of its day. With two on a day, nobody knows which one
            // was meant.
            let ours = recorded.first { $0.workout?.id == run.id }
            // Health may have it without a distance. Ours isn't 0 then.
            let km = isWrong(run.id, ours) ? nil : run.body.km ?? ours?.session.body.km
            let started = (run.body.plannedSessionID ?? ours?.session.body.pickID).flatMap(past.kind(ofPlan:))
            // One of ours that was started without a plan is none, however long it was.
            let isFree = ours.map { $0.session.body.pickID == nil } ?? false
            let kind =
                started
                ?? (!isFree && runsOfDay[day]?.count == 1 ? past.kind(ofRunOn: day, km: km) : nil)
            var result = Run(
                run, id: ours?.id(in: sentLog), km: km, isRace: races.contains(run.id), orElse: kind)
            result.mayBeRace = mayBeRace(wasRace(run.id, ours), kind, on: day, km: km)
            runRecords[result.id] = run.id
            return result
        }
        // Our own runs count from the end on, also when Health doesn't have them yet or never gets them.
        history.runs += recorded.filter { $0.workout == nil }.map { run in
            let (session, id) = (run.session.body, run.id(in: sentLog))
            let (said, day) = (wasRace(run.session.id, nil), session.day.date)
            let kind = session.pickID.flatMap(past.kind(ofPlan:))
            let km = isWrong(run.session.id, nil) ? nil : session.km
            runRecords[id] = run.session.id
            return Run(
                id: id, day: day, start: session.startedAt.date, minutes: session.activeSeconds / 60,
                km: km ?? 0, kind: said == true ? .race : kind,
                mayBeRace: mayBeRace(said, kind, on: day, km: km))
        }
        self.runRecords = runRecords
        // The races that nobody named count as races for the distance, and not as results.
        history.results = history.runs.filter { $0.kind == .race && $0.km > 0 && $0.minutes > 0 }.map {
            BestResult(day: $0.day, km: $0.km, seconds: $0.minutes * 60)
        }
        history.runs = try reader.races().reduce(history.runs) { $1.marked($0) }
        history.hardRuns = try recorded.filter { !isLeftOut.contains($0.workout?.id ?? $0.session.id) }
            .compactMap { try $0.hardRun(reader) }

        // On the watch the day from the phone has the older ones.
        let firstLift = sent?.snapshot.derived.asOf ?? today.adding(days: -HealthImport.months * 30)
        let finished = try reader.lifts(days: Day(min(firstLift, today))...Day(today))
            .filter { $0.state == .finished && $0.hasWork }.compactMap { try reader.lift($0.id) }
        // A lift logged here and in another app is here twice if the file came before a copy with our own. Ours counts.
        let twins = finished.ownTwins()
        let logged = finished.filter { twins[$0.id] == nil }
        let lifts = workouts.filter { $0.body.type == "lift" }
        // The log of each: the one that it was saved with, or else one of the same time that no workout has. Then the
        // sets are known, and nothing is asked about it.
        var logs: [RecordID: LiftSession] = [:]
        for lift in lifts {
            logs[lift.id] = lift.body.liftSessionID.flatMap { id in
                logged.first { $0.isStarted(as: id) }
                    ?? twins[id].flatMap { $0.isSame(as: lift.body) ? $0 : nil }
            }
        }
        let linked = Set(all.compactMap(\.body.liftSessionID) + logs.values.map(\.id))
        for ours in logged where !ours.starts.contains(where: { linked.contains($0.id) }) {
            let same = lifts.first {
                logs[$0.id] == nil && $0.body.liftSessionID == nil && ours.isSame(as: $0.body)
            }
            if let same { logs[same.id] = ours }
        }
        liftSets = logs.mapValues(\.allDoneSets)
        liftsToAskAbout = lifts.filter { lift in
            logs[lift.id] == nil && lift.body.liftSessionID == nil && profile?.liftsTrainLegs != true
                && today.days(since: lift.body.day.date) <= 1
                && reply(Question.trainedLegs, about: lift.id) == nil
        }
        history.lifts = lifts.map { lift in
            if let ours = logs[lift.id] {
                return Lift(ours, minutes: lift.body.minutes, effort: Effort(lift.body))
            }
            let legs = reply(Question.trainedLegs, about: lift.id).flatMap(Bool.init(json:))
            return Lift(lift, trainedLegs: legs ?? (profile?.liftsTrainLegs == true ? true : nil))
        }
        // Our own lifts count from the finish, also when Health doesn't have them yet or never gets them.
        let onlyLogged = logged.filter { ours in
            !ours.starts.contains { linked.contains($0.id) } && !lifts.contains { ours.isSame(as: $0.body) }
        }
        history.lifts += onlyLogged.map { Lift($0) }
        history.rides = workouts.filter { $0.body.type == "ride" }.map {
            Ride($0, isPlanned: past.has(.ride, on: $0.body.day.date))
        }
        history.walks = workouts.filter { $0.body.type == "walk" }.map {
            Walk(
                id: $0.id.text, day: $0.body.day.date, minutes: $0.body.minutes, effort: Effort($0.body),
                isPlanned: past.has(.walk, on: $0.body.day.date))
        }
        // Another app may have saved one of those without its name. `HealthImport` finds the copies in Health.
        let onlyOurs =
            recorded.filter { $0.workout == nil }.map { ($0.session.body.startedAt, $0.session.body.endedAt) }
            + onlyLogged.filter { !$0.isTimeUnknown }.map { ($0.startedAt, $0.endedAt ?? $0.lastActivity) }
        history.others = workouts.filter { workout in
            workout.body.isOther && !onlyOurs.contains { workout.body.isNamelessCopy(of: $0) }
        }.map {
            OtherWorkout(
                id: $0.id.text, day: $0.body.day.date, minutes: $0.body.minutes, effort: Effort($0.body))
        }
        let nights =
            health.nights?.isComplete == true
            ? try reader.all(
                DailyMetric.self, days: Day(today.adding(days: -NightImport.nights))...Day(today)
            ).map { NightValues($0.body) } : []
        self.nights = nights.isEmpty ? nil : nights
        history.nights = self.nights
        // It was about the month before that day. After as long again it is asked once more. "I haven't run"
        // also says that every run since is new, for as long as someone starts to run.
        let stated = answers.last { $0.body.question == Question.longestRunKm }?.body
        history.statedLongestKm = stated.flatMap {
            let km = Double(json: $0.value)
            return today.days(since: $0.day.date) < (km == 0 ? 60 : 30) ? km : nil
        }
        hasOnlyLifts = try reader.goal() == nil && config.plan.mix.hasOnlyLifts
        var facts =
            try sent.map { $0.past ?? PastFacts($0.snapshot.derived) }
            ?? PastFacts(
                reader, readFrom: history.from, onlyLifts: hasOnlyLifts, answers)
        // On the watch the day from the phone says it.
        if sent == nil { history.know(from: history.from, facts) }
        let derived = derive(history, config: config)
        let log = sent?.log(with: history, health, on: today) ?? derived.log
        self.log = log
        if sent == nil {
            facts.nights = derived.recovery?.baselines.nights
            facts.firstNight = self.nights?.first?.day
        }
        pastFacts = facts

        // Sore spots.
        let visits = try reader.visits()
        self.visits = visits
        let coreVisits = try visits.map { try Core::Visit($0, among: visits) }
        let sentPain = Dictionary(
            uniqueKeysWithValues: (sent?.snapshot.derived.pain ?? []).map { ($0.issue.id, $0) })
        let loading = all.sorted { $0.body.startedAt < $1.body.startedAt }.filter(\.body.loadsBody)
        let issues = try reader.issues()
        let spots = try issues.filter { $0.body.closedOn == nil }.map { issue in
            let checks = try reader.painChecks(issue: issue.id)
            // The day from the phone can have check-ins that haven't arrived by themselves yet.
            var record = try sentPain[issue.id.text] ?? PainRecord(issue: Core::PainIssue(issue))
            record.add(
                checkIns: try checks.map { try PainCheckIn($0, workouts: loading, reader) },
                visits: coreVisits)
            return Spot(
                issue: issue, checks: checks, record: record,
                status: record.status(on: today, log: log, config: config))
        }
        self.spots = spots
        recentRuns = history.runs.filter { (0..<28).contains(today.days(since: $0.day)) }
            .sorted { $0.start < $1.start }.map { run in
                let id = runRecords[run.id]
                let workout = workouts.first { $0.id == id }
                let session = recorded.first { ($0.workout?.id ?? $0.session.id) == id }?.session
                return FinishedRun(
                    run, workout: workout, session: session,
                    copies: id.flatMap { groups[$0]?.map(\.id) } ?? [], spots: spots)
            }
        let openedHere = try spots.compactMap { spot -> PainRecord? in
            let issue = try Core::PainIssue(spot.issue)
            guard issue != spot.record.issue else { return nil }
            return PainRecord(issue: issue, checkIns: spot.record.checkIns, visits: spot.record.visits)
        }
        // A day from before one was closed as a mistake doesn't bring it back. One made after that has it
        // only if it was opened again. Both times are the phone's, because only the phone closes one.
        let here = Set(
            issues.filter { issue in
                issue.body.closedOn == nil || sent.map { issue.editedAt.date >= $0.made } ?? true
            }.map(\.id.text))
        let onlySent = sentPain.values.filter { !here.contains($0.issue.id) }.map {
            PainRecord(issue: $0.issue, checkIns: $0.checkIns, visits: $0.visits + coreVisits)
        }
        let statuses =
            spots.map(\.status)
            + (openedHere + onlySent).map { $0.status(on: today, log: log, config: config) }
        limitsNow = statuses.map(\.limits)
        hasPossibleClot = statuses.contains(where: \.isPossibleClot)

        // One that is described again keeps its ID, so the ID alone isn't enough.
        isBehind =
            try sent != nil
            && !spots.allSatisfy { try sentPain[$0.id.text]?.issue == Core::PainIssue($0.issue) }

        // How the user feels.
        reports = try reader.openReports()
        let easyOnly = try reader.easyOnlyDays()
        let feel = WellbeingLog(
            days: (sent?.snapshot.derived.wellbeing.days ?? [])
                + (try reader.all(DayFeel.self).map { try WellbeingDay($0, easyOnly: easyOnly) }))
        wellbeing = feel.status(on: today, training: log, config: config.pain)
        hasNewSoreSpot =
            try reader.answer(to: Answer.newSoreSpot, on: Day(today))?.body.value == .bool(true)

        history.wellbeing = feel
        history.pain = spots.map(\.record)
        history.week = past.week(on: today)
        // The phone knows what was moved by hand, when a race was set and what the days had until it sent this
        // one. The watch only has its word.
        if let sent, var week = sent.snapshot.derived.week, week.start == today.weekStart {
            let made = sent.snapshot.derived.asOf
            if let own = history.week {
                if week.first.isEmpty { week.first = own.first }
                if past.lastDay(before: today.adding(days: 1)).map({ $0 >= made }) == true {
                    week.latest = week.latest.filter { $0.day < made } + own.latest.filter { $0.day >= made }
                }
            }
            history.week = week
        }
        var kept: [LocalDate: Bool] = [:]
        for day in sent?.snapshot.derived.past?.keptRest ?? [] { kept[day] = true }
        // The day from the phone has the answers from before it was sent.
        for answer in answers
        where answer.body.question == Question.keepRest && answer.editedAt.date > sent?.made ?? .distantPast {
            kept[answer.body.day.date] = answer.body.value == .bool(true)
        }
        var plan = past.plan(before: today, config.plan, keptRest: kept.filter(\.value).map(\.key).sorted())
        if let sent, let phone = sent.snapshot.derived.past {
            // The phone knows the days until it sent this one.
            let made = sent.snapshot.derived.asOf
            plan.workouts = phone.workouts + plan.workouts.filter { $0.day >= made }
            if made.weekStart != today.weekStart {
                if let week = sent.snapshot.derived.week { plan.lastWeek = week.first }
            } else {
                plan.lastWeek = phone.lastWeek
                // What the watch showed on a day since then is newer. With Keep my days only the first counts.
                let isNewer =
                    config.plan.daysCanMove && past.lastDay(before: today).map { $0 >= made } == true
                if phone.madeOn != nil {
                    plan.madeOn = phone.madeOn
                    if !isNewer { (plan.week, plan.madeRoom) = (phone.week, phone.madeRoom) }
                }
            }
        }
        history.past = plan
        let goal = try reader.goal()
        self.goal = goal
        toldBeforeRace = try goal == nil ? [] : Set(reader.all(Notice.self).map(\.id))
        history.race = goal.map { RaceGoal($0.body) }
        self.history = history
    }
}

/// The run that the app asks about first.
public struct PossibleRace: Hashable, Sendable {
    /// What to save the answer about.
    public let id: RecordID
    public let day: LocalDate
    public let km: Double
}

extension Known {
    /// By far the longest run of the last 30 days, if nobody has said whether it was a race. Until they do it doesn't
    /// raise the most to run, and the easy days after a race hold.
    public var possibleRace: PossibleRace? {
        guard let found = log.possibleRace(on: today),
            // Of one in parts, the longest part stands for all of it.
            let run = history.runs.filter({ $0.day == found.day && $0.isRaceOpen })
                .max(by: { ($0.km, $1.id) < ($1.km, $0.id) }),
            let id = runRecords[run.id]
        else { return nil }
        return PossibleRace(id: id, day: found.day, km: found.km)
    }
}

// MARK: From storage to the rules

extension Core::Config {
    /// The saved settings on top of the defaults. The rules refuse one that is too loose.
    init(_ saved: Store::Config?, _ profile: Profile?) throws {
        self.init()
        if let saved {
            _ = try saved.values.levelAndMarks()
            self = try JSONDecoder().decode(Self.self, from: Data(saved.values.json.text.utf8))
            version = saved.version
        }
        // The default mix is the one of the examples, so without a saved one nothing is planned.
        if case .object(let plan) = saved?.values["plan"], plan["mix"] != nil {} else { plan.mix = Mix() }
        plan.isMixGuessed = WeekGuess(json: saved?.values[WeekGuess.key])?.parts.contains(.mix) == true
        guard let profile else { return }
        plan.freeDays = profile.weekPattern.map {
            .init(weekday: $0.weekday, minutes: $0.minutes, allowsTwo: $0.twoSessionsOK)
        }
        plan.unit = profile.distanceUnit == .km ? .km : .miles
        plan.easyMaxHeartRate = profile.hrCeiling
    }
}

extension Effort {
    fileprivate init?(_ workout: Store::Workout) {
        guard let effort = workout.effort, effort > 0 else { return nil }
        self.init(effort, by: workout.effortSource == .user ? .user : .apple)
    }
}

extension Store::Workout {
    var minutes: Double { activeMin ?? endedAt.date.timeIntervalSince(startedAt.date) / 60 }
    func isKind(_ kind: WorkoutKind) -> Bool { type == (kind.isRun ? "run" : kind.rawValue) }
}

extension Run {
    /// - Parameters:
    ///   - id: That of our own record of it.
    ///   - km: Without one it still counts as a run.
    ///   - other: The kind if the workout itself doesn't say.
    fileprivate init(
        _ saved: Saved<Store::Workout>, id: String?, km: Double?, isRace: Bool, orElse other: RunKind?
    ) {
        let run = saved.body
        let kind = isRace ? .race : run.runClass.flatMap { RunKind(rawValue: $0.rawValue) } ?? other
        self.init(
            id: id ?? saved.id.text, day: run.day.date, start: run.startedAt.date, minutes: run.minutes,
            km: km ?? 0, kind: kind, effort: Effort(run))
    }
}

extension Lift {
    /// From our log, which knows what was in it. It has the same ID on the phone and the watch, whichever of
    /// them has the workout from Health already, so it counts once.
    fileprivate init(_ lift: LiftSession, minutes: Double? = nil, effort: Effort? = nil) {
        let end = lift.endedAt ?? lift.lastActivity
        // One from another app's file can be without a length.
        let isKnown = lift.imported == nil || end > lift.startedAt
        self.init(
            id: lift.id.text, day: lift.day.date,
            minutes: minutes ?? (isKnown ? end.date.timeIntervalSince(lift.startedAt.date) / 60 : nil),
            sets: lift.allDoneSets,
            effort: lift.effort.map { Effort($0, by: .user) } ?? effort, legs: .hardSets(lift.hardLegSets))
    }

    fileprivate init(_ saved: Saved<Store::Workout>, trainedLegs: Bool?) {
        self.init(
            id: (saved.body.liftSessionID ?? saved.id).text, day: saved.body.day.date,
            minutes: saved.body.minutes,
            effort: Effort(saved.body),
            legs: trainedLegs.map { $0 ? .trained : .none } ?? .unknown,
            isFromOtherApp: saved.body.liftSessionID == nil)
    }
}

extension [LiftSession] {
    /// Those from a file that are also here as the user logged them in this app, each with ours. Without a time in the
    /// file it is the one of ours of that day, as when the file comes last.
    func ownTwins() -> [RecordID: LiftSession] {
        let files = filter { $0.imported?.isAlone == false }
        var twins: [RecordID: LiftSession] = [:]
        guard !files.isEmpty else { return [:] }
        for ours in self where ours.imported == nil {
            let open = files.filter { $0.day == ours.day && twins[$0.id] == nil }
            let twin =
                open.first { !$0.isTimeUnknown && areCopies($0.span, ours.span) }
                ?? open.first(where: \.isTimeUnknown)
            if let twin { twins[twin.id] = ours }
        }
        return twins
    }
}

extension LiftSession {
    fileprivate var span: (start: Date, end: Date) { (startedAt.date, (endedAt ?? lastActivity).date) }

    /// The user logged it in another app too, or recorded it there.
    func isSame(as workout: Store::Workout) -> Bool {
        guard let mark = imported else {
            return workout.startedAt < endedAt ?? lastActivity && startedAt < workout.endedAt
        }
        // One from a file that could be any of several workouts of its day is one of them.
        return !mark.isAlone && workout.liftSessionID == nil && workout.day == day
    }
}

extension Ride {
    fileprivate init(_ saved: Saved<Store::Workout>, isPlanned: Bool) {
        self.init(
            id: saved.id.text, day: saved.body.day.date, minutes: saved.body.minutes,
            effort: Effort(saved.body), isPlanned: isPlanned || saved.body.plannedSessionID != nil)
    }
}

extension Core::Report {
    fileprivate init(_ saved: Store::Report, easyOnly: [Store::Report.Key: Day] = [:]) {
        // Closing a sore spot takes back what was in it. That only matters while it is closed.
        let cleared = saved.cleared.flatMap { cleared in
            Clearing.Reason(rawValue: cleared.reason.rawValue).map {
                Clearing($0, day: cleared.on.date, at: cleared.at.date)
            }
        }
        self.init(
            at: saved.at.date, deviceID: saved.deviceID.text, cleared: cleared,
            easyOnlySince: easyOnly[saved.key]?.date)
    }
}

extension WellbeingDay {
    fileprivate init(_ saved: Saved<DayFeel>, easyOnly: [Store::Report.Key: Day]) throws {
        let feel = saved.body
        self.init(
            day: feel.day.date,
            feel: feel.feel.map { answer in
                FeelAnswer(Feel(rawValue: answer.value.rawValue)!, at: answer.at.date)
            },
            ill: feel.ill?.reports.map { Core::Report($0) } ?? [],
            emergencies: try feel.emergency.known(easyOnly: easyOnly))
    }
}

extension [String: Flag] {
    /// With the names the rules know. One they don't know was saved by a newer version of the app, and
    /// must not be ignored.
    fileprivate func known<Name: RawRepresentable<String>>(
        easyOnly: [Store::Report.Key: Day] = [:]
    ) throws -> [Name: [Core::Report]] {
        try reduce(into: [:]) { result, sign in
            guard let name = Name(rawValue: sign.key) else { throw StoreError.fromNewerApp }
            result[name] = sign.value.reports.map { Core::Report($0, easyOnly: easyOnly) }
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
    /// - Parameter workouts: The latest ones that load the body. An old check-in can be about one before them.
    fileprivate init(
        _ saved: Saved<PainCheck>, workouts: [Saved<Store::Workout>], _ reader: Reader
    ) throws {
        let check = saved.body
        var session: PainSession?
        switch check.moment {
        case .afterSession:
            if let id = check.workoutUUID {
                let workout = try workouts.first { $0.id == id } ?? reader.find(Store::Workout.self, id)
                session = workout.flatMap { $0.body.loadsBody ? PainSession($0) : nil }
            }
        case .morning:
            // The last one before it, if there was one that day or the days before.
            if check.during != nil {
                let last = workouts.last { $0.body.day < check.day && $0.body.counts }
                session = try (last ?? reader.lastWorkout(before: check.day, types: Store::Workout.loading))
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
    fileprivate init?(_ workout: Saved<Store::Workout>) {
        guard let kind = Kind(rawValue: workout.body.type) else { return nil }
        self.init(id: workout.id.text, day: workout.body.day.date, kind: kind)
    }
}

extension Store::Workout {
    /// The kinds that bring up a check-in. A walk doesn't, and another sport doesn't yet: the rules for sore
    /// spots, also those on an older watch, know only these.
    var loadsBody: Bool { Self.loading.contains(type) }
    static let loading = [HealthWorkout.Kind.run, .ride, .lift].map(\.rawValue)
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
