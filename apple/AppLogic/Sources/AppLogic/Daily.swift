import Core
import Foundation
import Store

/// The picks of the last two weeks, as the app showed them, the run that each day of the last month was for, and
/// what kind each run of the last 90 days was.
///
/// The week's plan is read back from here, so there is no second copy of it. What a day was for is what
/// the app said last on that day, or else on a day before it. Today's own picks don't count for today:
/// if they did, a day that "Tired" made easy would stay easy after "Fine".
struct PastPicks: Sendable {
    /// The parts of a `Recommendation` that are needed here.
    ///
    /// A class, though nothing in it changes: `Known` holds several, and copies of whole picks would take up much
    /// of a background thread's stack.
    fileprivate final class Pick: Decodable, Sendable {
        let day: LocalDate
        let pick: Core::Workout
        let second: SecondWorkout?
        let isDone: Bool
        let isByHand: Bool?
        let isExtra: Bool?
        let changes: [WorkoutChange]
        let madeRoom: WorkoutChange?
        let week: WeekPlan
        let tomorrow: WeekDay?

        /// The user chose "Not today".
        var isNotToday: Bool { isByHand == true && pick.kind == .rest }
        /// From before the day's workout was done. One more after it says nothing about what the day was for.
        var isOpen: Bool { !isDone && isExtra != true }

        /// What it has for a day, the main one first.
        func workouts(on day: LocalDate) -> [Core::Workout] { week[day]?.workouts ?? [] }
    }

    static let days = 14
    /// How far back a run is held against its plan. A race is asked about for 30 days, and for a day on which the
    /// app wasn't opened an earlier one of its week says what it was for.
    static let runDays = 37

    /// The last of each day from before the day's workout was done.
    private var open: [LocalDate: Pick] = [:]
    /// The same, but not one that says "Not today".
    private var meant: [LocalDate: Pick] = [:]
    /// The app's own, without what the user chose. That holds the days ahead only once it is done.
    private var own: [LocalDate: Pick] = [:]
    /// The last of each day, and for one that ended with "Not today" the one from before the tap. The days after it go
    /// on from that, as if the workout had simply been missed.
    private var last: [LocalDate: Pick] = [:]
    /// The first one this week with the settings and the race of now.
    private var first: Pick?
    private var firstOfLastWeek: Pick?
    /// What the user put on another day this week.
    private var moves: [WeekMove] = []
    /// Today's first one after the last move, if that was today. The days ahead are as they are there.
    private var moved: Pick?
    /// Today's last one from before last night was in.
    private var waiting: Pick?
    /// The one right after that, once it is kept.
    private var afterWaiting: Pick?
    /// This week as it stood when the user last took days of it from a suggestion.
    private(set) var base: Base?

    /// What a pick had for its week: what was done by then, and what was ahead.
    struct Base: Sendable {
        let done: [PlannedWorkout]
        let ahead: [PastPlan.Workout]

        fileprivate init(_ pick: Pick) {
            done = pick.week.days.flatMap { day in day.done.map { PlannedWorkout(day.day, $0) } }
            ahead = PastPlan.ahead(pick.week, from: pick.day)
        }
    }
    /// The run that each day was for, in `runDays`.
    private var planned: [LocalDate: Core::Workout] = [:]
    /// The kind of run that each was, by its ID. It goes back as far as runs count.
    private let runs: [RecordID: RunKind]

    init(_ reader: Reader, today: LocalDate, configVersion: Int, uses: PlanUses) throws {
        let all = try reader.all(Store::Pick.self, days: Day(today.adding(days: -Self.runDays))...Day(today))
            .filter { pick in !uses.undone.contains { $0.contains(pick.editedAt) } }
            .sorted { ($0.editedAt, $0.deviceID) < ($1.editedAt, $1.deviceID) }
        // One that can't be read was made by another version. Then that day's plan isn't known.
        func read(_ pick: Saved<Store::Pick>) -> Pick? {
            try? JSONDecoder().decode(Pick.self, from: Data(pick.body.output.text.utf8))
        }
        let oldest = today.adding(days: -HealthImport.months * 30)
        runs = try reader.pickKinds(days: Day(oldest)...Day(today)).compactMapValues {
            WorkoutKind(rawValue: $0.rawValue)?.runKind
        }
        for (day, picks) in Dictionary(grouping: all, by: \.body.day.date) {
            open[day] = picks.reversed().lazy.compactMap(read).first(where: \.isOpen)
            own[day] = picks.reversed().lazy.compactMap(read).first { $0.isOpen && $0.isByHand != true }
            meant[day] =
                open[day]?.isNotToday == true
                ? picks.reversed().lazy.compactMap(read).first { $0.isOpen && !$0.isNotToday } : open[day]
            let newest = picks.last.flatMap(read)
            last[day] = newest?.isNotToday == true ? meant[day] ?? newest : newest
        }
        for day in (0...Self.runDays).map({ today.adding(days: -$0) }) {
            planned[day] = workouts(on: day).first(where: \.kind.isRun)
        }
        // Everything else goes by the last two weeks.
        let from = today.adding(days: -Self.days)
        (last, open) = (last.filter { $0.key >= from }, open.filter { $0.key >= from })
        (own, meant) = (own.filter { $0.key >= from }, meant.filter { $0.key >= from })
        let saved = all.filter { $0.body.day.date >= from }
        let goalSet = try reader.goalChangedAt()
        func firstPick(ofWeek start: LocalDate) -> Pick? {
            saved.first {
                $0.body.day.date.weekStart == start && $0.body.configVersion == configVersion
                    && (goalSet == nil || $0.editedAt >= goalSet!)
            }.flatMap(read)
        }
        first = firstPick(ofWeek: today.weekStart)
        firstOfLastWeek = firstPick(ofWeek: today.weekStart.adding(days: -7))
        let todays = saved.filter { $0.body.day.date == today }
        let use = uses.newest(about: (0..<7).map { today.weekStart.adding(days: $0) })
        // What was moved before the user took days from a suggestion is in the week that they took them for.
        let handMoves = try reader.handMoves(weekStart: Day(today.weekStart)).filter { move in
            use.map { move.editedAt >= $0.at } ?? true
        }.sorted { ($0.editedAt, $0.id) < ($1.editedAt, $1.id) }
        moves = handMoves.compactMap { move in
            WorkoutKind(rawValue: move.body.kind.rawValue).map {
                WeekMove($0, from: move.body.fromDate.date, to: move.body.toDate.date)
            }
        }
        if let last = handMoves.last {
            moved = todays.first { $0.editedAt >= last.editedAt }.flatMap(read)
        }
        waiting = todays.prefix { !$0.body.hasLastNight }.last.flatMap(read)
        afterWaiting = todays.first(where: \.body.hasLastNight).flatMap(read)
        if let use {
            let ofWeek = saved.filter { $0.body.day.date.weekStart == today.weekStart }
            // Of a week that was still to come, nobody knew the other days. They are as its first day ended with them.
            let pick =
                ofWeek.last { $0.editedAt < use.at }.flatMap(read)
                ?? first.flatMap { $0.day < today ? own[$0.day] ?? last[$0.day] : nil }
            base = pick.map(Base.init)
        }
    }

    /// What today was for until last night was in, if that changed it.
    ///
    /// - Parameter now: The pick with last night in it. What the user chose after that is something else.
    func changedByLastNight(_ now: Core::Workout) -> Core::Workout? {
        let after = afterWaiting?.pick ?? now
        guard let waiting, !waiting.isDone, waiting.pick != after, after.kind == now.kind else { return nil }
        return waiting.pick
    }

    /// What the app had for a day before that day's workout was done, the main one first.
    fileprivate func workouts(on day: LocalDate) -> [Core::Workout] {
        open[day].map { [$0.pick, $0.second?.workout].compactMap(\.self).filter { $0.kind != .rest } }
            ?? planned(for: day)
    }

    /// The same, also if the user then took it off with "Not today".
    private func meant(on day: LocalDate) -> [Core::Workout] {
        meant[day].map { [$0.pick, $0.second?.workout].compactMap(\.self).filter { $0.kind != .rest } }
            ?? planned(for: day)
    }

    /// What a day was for if the app wasn't opened on it. A Monday is in no earlier pick of its week, but
    /// Sunday's says what tomorrow is. After a longer gap nobody knows.
    private func planned(for day: LocalDate) -> [Core::Workout] {
        let sunday = day.weekday == 1 ? last[day.adding(days: -1)] : nil
        return sunday?.tomorrow?.workouts ?? planned(for: day, before: day)
    }

    /// What an earlier day of the same week had for it.
    private func planned(for day: LocalDate, before end: LocalDate) -> [Core::Workout] {
        let earlier = last.keys.filter { day.weekStart <= $0 && $0 < end }.max()
        return earlier.flatMap { last[$0]?.workouts(on: day) } ?? []
    }

    /// The kind of a run that nobody named, from the pick of its day. `nil` if its length says that it
    /// was another run, or if it had no plan.
    func kind(ofRunOn day: LocalDate, km: Double?) -> RunKind? {
        guard let km, let run = planned[day], !run.isFree, let length = run.run?.km,
            (0.6 * length...1.5 * length).contains(km)
        else { return nil }
        return run.kind.runKind
    }

    /// Whether it went about as far as the run that the pick of its day had. Not if nobody knows how far that was.
    func isAsPlanned(on day: LocalDate, km: Double?, _ config: TrainingConfig) -> Bool {
        km ?? 0 <= config.raceAsksAbove * (planned[day]?.run?.km ?? 0)
    }

    /// The kind of a run that was started from a pick. The pick's ID is the ID of the plan.
    func kind(ofPlan id: RecordID) -> RunKind? { runs[id] }

    func has(_ kind: WorkoutKind, on day: LocalDate) -> Bool {
        workouts(on: day).contains { $0.kind == kind }
    }

    /// This week for the rules. `nil` before the first pick of the week.
    func week(on today: LocalDate) -> SavedWeek? {
        let start = today.weekStart
        let latest = (0..<7).map { start.adding(days: $0) }.flatMap { day in
            (day < today ? meant(on: day) : moved?.workouts(on: day) ?? planned(for: day, before: today))
                .map { PlannedWorkout(day, $0.kind) }
        }
        guard first != nil || !latest.isEmpty else { return nil }
        return SavedWeek(start: start, first: firstPlan, latest: latest, moves: moves)
    }

    /// The plan of the days that are over, for the rules.
    ///
    /// - Parameter keptRest: Usual rest days that the user keeps.
    func plan(before today: LocalDate, _ config: PlanConfig, keptRest: [LocalDate]) -> PastPlan {
        let days = (1...PastPlan.days).reversed().map { today.adding(days: -$0) }
        let latest = lastDay(before: today)
        let holds =
            first.flatMap { first in
                config.daysCanMove && first.day < today
                    ? latest.flatMap { last[$0] } : own[first.day] ?? last[first.day]
            }
        return PastPlan(
            workouts: days.flatMap { day in meant(on: day).map { .init(day, $0) } },
            week: holds.map { PastPlan.ahead($0.week, from: $0.day) } ?? [], madeOn: first?.day,
            lastWeek: Self.firstPlan(firstOfLastWeek), keptRest: keptRest, madeRoom: holds?.madeRoom)
    }

    /// The last day before `today` that this week's plan was looked at.
    func lastDay(before today: LocalDate) -> LocalDate? {
        first.flatMap { first in last.keys.filter { first.day <= $0 && $0 < today }.max() }
    }

    fileprivate var firstPlan: [PlannedWorkout] { Self.firstPlan(first) }

    /// A week as first made. If the first pick already moved something, it is put back.
    private static func firstPlan(_ first: Pick?) -> [PlannedWorkout] {
        guard let first else { return [] }
        var plan = first.week.days.filter { $0.day > first.day }.flatMap { day in
            day.workouts.map { PlannedWorkout(day.day, $0.kind) }
        }
        for change in first.changes {
            if let to = change.to, let index = plan.firstIndex(of: PlannedWorkout(to, change.kind)) {
                plan.remove(at: index)
            }
        }
        let today =
            first.changes.isEmpty
            ? [first.pick, first.second?.workout].compactMap(\.self).filter { $0.kind != .rest }.map(\.kind)
            : first.changes.map(\.kind)
        return today.map { PlannedWorkout(first.day, $0) } + plan
    }
}

// MARK: The pick

extension Known {
    /// All that is known, for the watch. On the watch it is what the phone sent.
    public var snapshot: DaySnapshot {
        sent?.snapshot ?? DaySnapshot(derive(history, config: config), config: config)
    }

    /// Everything `decide` is given. All that the phone knows is in the history, also what is from today.
    /// The watch adds what is new since the phone sent the day. The phone adds today's work if it hasn't
    /// looked at Health today.
    ///
    /// - Parameter choice: What the user chose under Change today.
    public func inputs(choosing choice: Core::Choice?) -> PickInputs {
        let plain = plainInputs(choosing: choice)
        return HeldWeek(self, plain.decide)?.inputs(plain) ?? plain
    }

    /// The same without what the user took from a suggestion. The limits of the day are in it.
    func plainInputs(choosing choice: Core::Choice?) -> PickInputs {
        var now = Today(at: moment, trainingThrough: history.through)
        now.hasNewSoreSpot = hasNewSoreSpot
        now.choice = choice
        now.lastNight = lastNight
        if let sent {
            now.add(sent.newer(in: history))
            now.trainingThrough = log.through
            now.checkIns = spots.flatMap(\.record.checkIns)
            now.visits = spots.flatMap(\.record.visits)
            now.wellbeing = history.wellbeing.days
            // The phone's own plan of today is the best there is. On the days after, the picks made since
            // say more.
            if sent.snapshot.derived.asOf < today {
                (now.week, now.past) = (history.week, history.past)
            } else {
                // An answer can be newer than the day.
                now.past = sent.snapshot.derived.past
                now.past?.keptRest = history.past?.keptRest ?? []
            }
        } else if history.through < today {
            // Not that of the days before. One workout would make such a day look known, as if there had
            // been no run.
            now.add(history.training(from: today))
        }
        return PickInputs(snapshot, now)
    }

    /// Today's pick, with what the user has chosen.
    public func decide() -> Recommendation { decide(choosing: choice, asItStands: true) }

    /// What a choice would do to today and the week. `nil` goes back to the app's own pick, also if what today has now
    /// was taken from a suggestion against a rule.
    public func decide(choosing choice: Core::Choice?) -> Recommendation {
        decide(choosing: choice, asItStands: false)
    }

    private func decide(choosing choice: Core::Choice?, asItStands: Bool) -> Recommendation {
        let inputs = plainInputs(choosing: choice)
        let plain = inputs.decide()
        return HeldWeek(self, asItStands: asItStands, { plain })?.pick(inputs, choosing: choice)
            ?? withTomorrowTaken(plain)
    }
}

extension Writer {
    /// Keeps today's pick as the user sees it, unless the last one kept says the same.
    public func keep(_ pick: Recommendation, _ known: Known) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let output = try JSON(parsing: encoder.encode(pick))
        let today = Day(known.today)
        // Only this device's own last one. If each answered the other's pick with another one, the phone
        // and the watch would go on forever.
        if let last = try reader.lastPick(on: today, madeOn: known.device)?.body,
            last.output.text == output.text,
            last.inputCounter == known.inputCounter
        {
            return
        }
        try savePick(
            Pick(
                day: today, kind: SessionKind(rawValue: pick.pick.kind.rawValue)!, output: output,
                engineVersion: String(pick.engineVersion), configVersion: pick.configVersion,
                madeOn: known.device,
                hasLastNight: known.hasLastNight(in: pick), inputCounter: known.inputCounter),
            inputs: JSON(parsing: known.inputs(choosing: known.choice).encoded()))
    }

    /// The pick of the device that it is started on. Returns its ID.
    func start(_ pick: Recommendation, _ known: Known) throws -> UUID {
        try keep(pick, known)
        guard let id = try reader.lastPick(on: Day(known.today), madeOn: known.device)?.id,
            let plan = UUID(uuidString: id.text)
        else { throw StoreError.refused("no pick to start") }
        try start(pick: id)
        return plan
    }

    /// Saves what the user chose under Change today. `nil` goes back to the app's own pick.
    /// Returns the ID of what was saved.
    @discardableResult
    public func choose(
        _ choice: Core::Choice?, insteadOf pick: Recommendation, _ known: Known
    ) throws -> RecordID {
        let kind: UserOverride.OverrideKind
        switch choice {
        case .some(.notToday): kind = .notToday
        case let choice? where choice.own != nil: kind = .somethingElse
        case let choice? where choice.kind.isHardRun && !pick.pick.kind.isHardRun: kind = .harder
        case let choice? where pick.alternatives.contains { $0.choice == choice }:
            kind = choice.isLight ? .easier : .swap
        case .some: kind = .somethingElse
        case nil: kind = .swap
        }
        return try save(
            UserOverride(
                day: Day(known.today), pickID: try reader.lastPick(on: Day(known.today))?.id, kind: kind,
                from: Core::Choice(pick.pick.kind, isLight: pick.pick.isLight).json(), to: choice?.json()))
    }
}

extension Store {
    /// The user starts today's run on the watch. Returns the ID that the finished run has to carry, so
    /// that it says which pick it was. `nil` for a run without a plan: with the ID it would count as the kind of
    /// the pick, however it went.
    ///
    /// The database keeps only the first start of a pick, so the time of the last one is in `file`.
    public func startRun(
        _ pick: Recommendation, _ known: Known, file: LocalStateFile, now: Date
    ) throws -> UUID? {
        var id: UUID?
        try write(now: now) {
            if pick.pick.isFree { try $0.keep(pick, known) } else { id = try $0.start(pick, known) }
        }
        try file.update { $0.runStarted = now }
        return id
    }
}

extension Known {
    /// Where it was worked out. Only the watch has a day from the other device.
    fileprivate var device: Device { sent == nil ? .phone : .watch }
}

extension Reader {
    fileprivate func lastPick(on day: Day, madeOn device: Device? = nil) throws -> Saved<Pick>? {
        try all(Pick.self, days: day...day).filter { device == nil || $0.body.madeOn == device }
            .max { ($0.editedAt, $0.deviceID) < ($1.editedAt, $1.deviceID) }
    }

    /// What the user last chose for a day, or took from a suggestion for it.
    func lastChoice(on day: Day) throws -> Saved<UserOverride>? {
        try PlanUses(self, today: day.date).last(on: day.date)
    }
}

// MARK: The week

/// One day of the week, as its picture shows it.
public struct WeekCell: Hashable, Sendable {
    public enum State: Hashable, Sendable { case planned, today, done, skipped }

    public var day: LocalDate
    public var kind: WorkoutKind
    /// `nil` for a workout that is over.
    public var workout: Core::Workout?
    /// Not of a lift that is over: how long it took says little.
    public var minutes: Int?
    /// The work sets of a lift that is over, if they are known.
    public var sets: Int?
    public var state: State
    /// What the week first had here, if that kind of workout gave way. One that only moved to another
    /// day isn't a change.
    public var insteadOf: WorkoutKind?
    /// Nothing that the week has was done, but another workout was.
    public var hasOther = false
}

extension Known {
    /// Monday to Sunday.
    public func cells(_ pick: Recommendation) -> [WeekCell] {
        let first = past.firstPlan
        let now = pick.week.days.flatMap { day in
            day.done + [day.main.kind, day.second?.workout.kind].compactMap(\.self)
        }
        return pick.week.days.map { day in
            var cell = cell(day, pick)
            if let was = first.first(where: { $0.day == day.day })?.kind, cell.kind != .rest,
                cell.state != .skipped, was != cell.kind,
                now.count(where: { $0 == was }) < first.count(where: { $0.kind == was })
            {
                cell.insteadOf = was
            }
            return cell
        }
    }

    private func cell(_ day: WeekDay, _ pick: Recommendation) -> WeekCell {
        // With two on a day, the one that is left is still ahead.
        if day.day >= today, day.main.kind != .rest {
            return WeekCell(
                day: day.day, kind: day.main.kind, workout: day.main, minutes: day.main.minutes,
                state: day.day == today ? .today : .planned)
        }
        if day.done.first == .lift {
            let sets = history.lifts.filter { $0.day == day.day }.map(\.sets)
            return WeekCell(
                day: day.day, kind: .lift,
                sets: sets.isEmpty || sets.contains(nil) ? nil : sets.reduce(0) { $0 + ($1 ?? 0) },
                state: .done)
        }
        if let done = day.done.first {
            var minutes = workouts.filter { $0.body.day.date == day.day && $0.body.isKind(done) }
                .reduce(0) { $0 + $1.body.minutes }
            // Ours, before Health has it.
            if minutes == 0, done.isRun {
                minutes = history.runs.filter { $0.day == day.day }.reduce(0) { $0 + $1.minutes }
            }
            return WeekCell(day: day.day, kind: done, minutes: Int(minutes.rounded()), state: .done)
        }
        let others = (history.others ?? []).filter { $0.day == day.day && $0.isTraining(config.training) }
        if !others.isEmpty {
            return WeekCell(
                day: day.day, kind: .rest, minutes: Int(others.reduce(0) { $0 + $1.minutes }.rounded()),
                state: .done, hasOther: true)
        }
        if day.day < today, let planned = past.workouts(on: day.day).first {
            return WeekCell(day: day.day, kind: planned.kind, state: .skipped)
        }
        return WeekCell(day: day.day, kind: .rest, state: day.day > today ? .planned : .done)
    }
}

/// What another choice does to a workout of this week. Without `to` it is left out, and without `from`
/// it is new.
public struct WeekShift: Hashable, Sendable {
    public var kind: WorkoutKind
    public var from: LocalDate?
    public var to: LocalDate?
}

extension WeekShift {
    public init(_ change: WorkoutChange) { self.init(kind: change.kind, from: change.from, to: change.to) }
}

/// What a screen says about today's workout at the tap on Start: what it is and, if the user chose it, what the
/// rules have against it. A new line can come while the workout stays, and it has to be read before the start.
public struct PickOnScreen: Hashable, Codable, Sendable {
    let workout: Core::Workout
    let line: Reason?
}

extension Recommendation {
    public var onScreen: PickOnScreen { PickOnScreen(workout: pick, line: isByHand ? reason : nil) }

    /// How the rest of the week differs from `other`, which is for the same day. What is chosen for
    /// today itself isn't in it.
    public func shifts(from other: Recommendation) -> [WeekShift] {
        func days(_ kind: WorkoutKind, _ week: WeekPlan) -> [LocalDate] {
            week.days.filter { $0.main.kind == kind || $0.second?.workout.kind == kind }.map(\.day)
        }
        return WorkoutKind.allCases.filter { $0 != .rest }.flatMap { kind -> [WeekShift] in
            let (before, after) = (days(kind, other.week), days(kind, week))
            let gone = before.filter { !after.contains($0) }
            let new = after.filter { !before.contains($0) }
            return (0..<max(gone.count, new.count)).map { index in
                WeekShift(
                    kind: kind, from: gone.indices.contains(index) ? gone[index] : nil,
                    to: new.indices.contains(index) ? new[index] : nil)
            }
        }.filter { $0.to != day }
    }
}

// MARK: The last 30 mornings

/// What the app would have picked on a morning that is over, beside what was done that day.
public struct Morning: Identifiable, Sendable {
    public let day: LocalDate
    public let pick: Recommendation
    public let done: [Saved<Store::Workout>]
    public var id: LocalDate { day }
}

extension Known {
    /// The newest first, each from only what was known that morning and with the settings of now. How the
    /// user felt and what was sore are left out, so each asks as on a day when they felt fine. A morning
    /// without any history before it isn't here.
    ///
    /// Each knows the week's plan from the mornings before it, back to that Monday, so a workout that was
    /// missed is given up when the app would have.
    public func mornings(_ count: Int = 30) -> [Morning] {
        guard let from = log.from else { return [] }
        let first = today.adding(days: -count)
        var week: SavedWeek?
        var past = PastPlan()
        var mornings: [Morning] = []
        for day in (0..<today.days(since: first.weekStart)).map({ first.weekStart.adding(days: $0) })
        where day > from {
            if week?.start != day.weekStart {
                past.lastWeek = week?.first ?? []
                week = nil
            }
            var morning = Today(at: LocalMoment(day: day, hour: 7), trainingThrough: day)
            morning.wellbeing = [WellbeingDay(day: day, feel: FeelAnswer(.fine, at: .distantPast))]
            (morning.week, morning.past) = (week, past)
            let pick = DaySnapshot(derive(history.morning(of: day), config: config), config: config)
                .decide(morning)
            let plan = pick.week.days.filter { $0.day >= day }.flatMap { ahead in
                ahead.workouts.map { PlannedWorkout(ahead.day, $0.kind) }
            }
            // As first made: with what the first pick moved put back.
            let made = plan.map { planned in
                pick.changes.first { $0.kind == planned.kind && $0.to == planned.day }
                    .map { PlannedWorkout($0.from, $0.kind) } ?? planned
            }
            week = SavedWeek(
                start: day.weekStart, first: week?.first ?? made,
                latest: (week?.latest.filter { $0.day < day } ?? []) + plan)
            past.add(pick, config.plan)
            if day >= first {
                mornings.append(
                    Morning(day: day, pick: pick, done: workouts.filter { $0.body.day.date == day }))
            }
        }
        return mornings.reversed()
    }
}
