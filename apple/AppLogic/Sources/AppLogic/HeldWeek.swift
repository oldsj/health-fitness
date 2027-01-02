import Core
import Foundation
import Store

// A week with days that the user took from a suggestion. The rules look at it each morning like at any other week.

/// The days as they were taken, and the others as they stood then.
///
/// It is held like a week with "Keep my days": each day has what it is for or less, and what was missed is gone. That is
/// how `Core` holds a week, so all of its rules are asked. Afterwards the lengths and steps that the user took are put
/// in, as far as today's limits go.
struct HeldWeek {
    private struct Item {
        var slot: PastPlan.Workout
        /// `nil` for one that the app planned.
        var taken: Proposal.Workout?
        /// It was behind the user when they took the days.
        var wasDone = false

        var day: LocalDate { slot.day }
        var kind: WorkoutKind { slot.kind }
    }

    private let known: Known
    /// Without what was taken. Its limits hold in any case.
    private let plain: Recommendation
    private let today: LocalDate
    private let taken: [LocalDate: PlanUse.Taken]
    /// The days as they were taken, before anything was moved by hand since.
    private let items: [Item]
    /// With what was moved since.
    private let moved: [Item]
    /// What is still to be done, the harder one first.
    private let ahead: [LocalDate: [Item]]
    /// What was done on each day of the week.
    private let done: [(day: LocalDate, kind: WorkoutKind)]

    /// Today has what the user took for it, and they chose nothing else since. They may have been told of a rule against
    /// it, which doesn't change it then.
    private let isTodayStillTaken: Bool

    /// `nil` if nothing in this week was taken. Only if something was, the pick without it is needed.
    ///
    /// - Parameter asItStands: `false` for what today would have after one more choice.
    init?(_ known: Known, asItStands: Bool = true, _ plain: () -> Recommendation) {
        let today = known.today
        let week = (0..<7).map { today.weekStart.adding(days: $0) }
        let taken = week.reduce(into: [LocalDate: PlanUse.Taken]()) { $0[$1] = known.uses.taken(on: $1) }
        guard !taken.isEmpty else { return nil }
        let plain = plain()
        (self.known, self.plain, self.today, self.taken) = (known, plain, today, taken)
        isTodayStillTaken = asItStands && known.uses.isStillChosen(on: today)
        let done = plain.week.days.flatMap { day in day.done.map { (day: day.day, kind: $0) } }
        self.done = done

        var items: [Item]
        if let base = known.past.base {
            items =
                base.done.map { Item(slot: .init($0.day, $0.kind), wasDone: true) }
                + base.ahead.map { Item(slot: $0) }
        } else {
            // The first day of a week that was taken before it began. The app's own week fills the other days, but not
            // with a second one of what was taken.
            let others = PastPlan.ahead(plain.week, from: today)
            var room = Dictionary(grouping: others, by: \.kind).mapValues(\.count)
            for workout in taken.values.flatMap(\.workouts) { room[workout.core, default: 0] -= 1 }
            items = done.map { Item(slot: .init($0.day, $0.kind), wasDone: true) }
            for workout in others where taken[workout.day] == nil && room[workout.kind, default: 0] > 0 {
                room[workout.kind, default: 0] -= 1
                items.append(Item(slot: workout))
            }
        }
        items.removeAll { $0.kind == .race || !$0.wasDone && taken[$0.day] != nil }
        for (day, one) in taken {
            items += one.workouts.map { Item(slot: .init(day, taken: $0), taken: $0) }
        }
        items.sort(by: Self.isBefore)
        self.items = items

        // The same steps as in Core: the moves by hand, and then what was done.
        let moved = (known.history.week?.moves ?? []).reduce(items, Self.with).sorted(by: Self.isBefore)
        self.moved = moved
        var left = moved
        for (day, kind) in done {
            let index =
                left.firstIndex { $0.day <= day && $0.kind == kind }
                ?? (kind.isRun ? left.firstIndex { $0.day <= day && $0.kind.isRun } : nil)
                // It was done before its day.
                ?? left.firstIndex { $0.day >= day && $0.kind == kind }
            if let index { left.remove(at: index) }
        }
        ahead = Dictionary(grouping: left.filter { $0.day >= today && !$0.wasDone }, by: \.day)
    }

    private static func isBefore(_ a: Item, _ b: Item) -> Bool {
        (a.day, a.kind.order) < (b.day, b.kind.order)
    }

    /// The two days of a move trade places.
    private static func with(_ items: [Item], _ move: WeekMove) -> [Item] {
        func has(_ day: LocalDate) -> Bool { items.contains { $0.day == day && $0.kind == move.kind } }
        guard has(move.from), !has(move.to) else { return items }
        return items.map { item in
            var item = item
            item.slot.day = item.day == move.from ? move.to : item.day == move.to ? move.from : item.day
            return item
        }
    }

    // MARK: What the rules are given

    func inputs(_ plain: PickInputs) -> PickInputs {
        var inputs = plain
        let yesterday = today.adding(days: -1)
        var past = inputs.today.past ?? inputs.snapshot.derived.past ?? PastPlan()
        past.week = items.map(\.slot)
        // On the day that a week is made, the app makes it anew each time. This one is made.
        past.madeOn = min(past.madeOn ?? yesterday, yesterday)
        inputs.today.past = past

        // What was missed is gone, and today still has what it was for before it was done.
        let days =
            done.filter { $0.day < today }.map { PlannedWorkout($0.day, $0.kind) }
            + moved.filter { $0.day >= today && !$0.wasDone }.map { PlannedWorkout($0.day, $0.kind) }
        inputs.today.week = SavedWeek(
            start: today.weekStart, first: days, latest: days, moves: known.history.week?.moves ?? [])
        for (day, one) in taken where day >= today && one.workouts.isEmpty && ahead[day] == nil {
            inputs.today.daysOff.insert(day)
        }

        var plan = inputs.snapshot.config.plan
        var mix = Mix()
        for kind in done.map(\.kind) + ahead.values.flatMap(\.self).map(\.kind) { mix[kind] += 1 }
        // A race that was run counts as the week's long run.
        if done.contains(where: { $0.kind == .race }) { mix.long += 1 }
        // One run in a week has looser rules for somebody who asked for one run a week. Nobody did here.
        plan.isMixGuessed = plan.isMixGuessed || mix.runs == 1 && plan.mix.runs != 1
        plan.ownLifts = plan.ownLifts ?? plan.mix.lift
        (plan.mix, plan.daysCanMove) = (mix, false)
        for (day, items) in ahead {
            if let index = plan.freeDays.firstIndex(where: { $0.weekday == day.weekday }) {
                if items.count > 1 { plan.freeDays[index].allowsTwo = true }
            } else {
                plan.freeDays.append(.init(weekday: day.weekday, allowsTwo: items.count > 1))
            }
        }
        plan.freeDays.sort { $0.weekday < $1.weekday }
        inputs.snapshot.config.plan = plan
        return inputs
    }

    // MARK: What comes out

    /// These say something about the body. What they leave of a day is never filled up again.
    fileprivate static let firm: Set<RuleID> = [
        .emergency, .ill, .stop, .gettingWorse, .afterRace, .painLimits, .backFromBreak, .raceWeek,
    ]
    /// These can be accepted days before. The others are about how somebody is on the day itself.
    private static let canBeToldEarly: Set<RuleID> = [.restDue, .spacing, .time]

    func pick(_ inputs: PickInputs, choosing choice: Core::Choice?) -> Recommendation {
        var pick = self.inputs(inputs).decide()
        let isFirm = pick.rulesFired.contains { Self.firm.contains($0.rule) }
        if choice == nil, !pick.isDone, pick.pick.kind != .race, let items = ahead[today] {
            if !Self.isSame(pick.todays, items), let chosen = chosen(items[0], over: pick, inputs) {
                pick = chosen
            }
            let maker = WorkoutMaker(known, pick)
            pick.todays = pick.todays.map { workout in
                items.first { $0.kind == workout.kind }?.taken.flatMap { item in
                    maker.make(item, like: workout, in: room(for: item, like: workout, pick, isFirm: isFirm))
                } ?? workout
            }
        }
        let limitsLater = pick.pain.map(\.laterLimits).contains {
            $0.isForThePlanner || !$0.blockedRuns.isEmpty
        }
        let maker = WorkoutMaker(known, pick)
        for index in pick.week.days.indices {
            let day = pick.week.days[index]
            guard day.day > today, day.main.kind != .race, let items = ahead[day.day] else { continue }
            let isSame = Self.isSame(day.workouts, items)
            // With a rule about the body on, and around a race, what the app has for the day stands.
            let isFirm = isFirm || limitsLater || pick.hasRace(near: day.day)
            guard isSame ? items.contains(where: { $0.taken != nil }) : !isFirm else { continue }
            let workouts = items.compactMap { item in
                let base = day.workouts.first { $0.kind == item.kind }
                guard let taken = item.taken ?? (base == nil ? Proposal.Workout(item.slot) : nil) else {
                    return base
                }
                let room = laterRoom(on: day.day, like: base, pick, isFirm: isFirm)
                return maker.make(taken, like: base, in: room) ?? base
            }
            if !workouts.isEmpty { pick.week.days[index].set(workouts) }
        }
        guard let tomorrow = pick.week[today.adding(days: 1)] else { return known.withTomorrowTaken(pick) }
        pick.tomorrow = tomorrow
        return pick
    }

    private static func isSame(_ workouts: [Core::Workout], _ items: [Item]) -> Bool {
        workouts.map(\.kind.order).sorted() == items.map(\.kind.order)
    }

    /// The workout that was taken for today, although the rules would rather have something else. Only if none of them
    /// rules it out, or the user was told of each one that does and it isn't about how they are today.
    private func chosen(
        _ item: Item, over pick: Recommendation, _ inputs: PickInputs
    ) -> Recommendation? {
        guard let day = taken[today], item.taken != nil, isTodayStillTaken else {
            return nil
        }
        // The reason names only the first rule. Behind one that was accepted days ago there can be a bad night.
        func mayBe(_ pick: Recommendation) -> Bool {
            pick.reason.rule != .start
                && pick.rulesFired.filter { !$0.limits.allows(item.kind) }.allSatisfy { fired in
                    day.told.contains(fired.rule.rawValue)
                        && (Self.canBeToldEarly.contains(fired.rule) && !isNews(fired) || isTakenToday)
                }
        }
        guard mayBe(pick), item.kind != .lift || isTakenToday || !hasNewLift(inputs) else { return nil }
        var inputs = self.inputs(inputs)
        inputs.today.choice = Core::Choice(item.kind, isLight: item.taken?.isLight == true)
        let chosen = inputs.decide()
        return chosen.isByHand && chosen.pick.kind == item.kind && mayBe(chosen) ? chosen : nil
    }

    /// A hard day yesterday that wasn't in the week when they took it. They were told of something else by the same rule,
    /// such as legs that are tired from a lift.
    private func isNews(_ fired: FiredRule) -> Bool {
        let yesterday = today.adding(days: -1)
        return fired.reasons.contains(.hardRunYesterday)
            && !items.contains { $0.day == yesterday && $0.kind.isHardRun }
    }

    /// A lift that wasn't in the week when they took this one, too short ago for another.
    private func hasNewLift(_ inputs: PickInputs) -> Bool {
        (1...inputs.snapshot.config.plan.liftRestDays).map { today.adding(days: -$0) }.contains { day in
            inputs.snapshot.derived.log[day]?.lifts ?? 0 > 0
                && !items.contains { $0.day == day && $0.kind == .lift }
        }
    }

    /// They took it today, so they knew how today is.
    private var isTakenToday: Bool {
        guard isTodayStillTaken, let last = known.uses.last(on: today),
            let zone = TimeZone(identifier: known.history.timeZone)
        else { return false }
        return LocalMoment(last.editedAt.date, in: zone)?.day == today
    }

    private func wasTold(_ rule: RuleID, on day: LocalDate) -> Bool {
        taken[day]?.told.contains(rule.rawValue) == true
    }

    /// What today's limits leave, with what was taken and without it.
    private func room(
        for item: Proposal.Workout, like base: Core::Workout, _ pick: Recommendation, isFirm: Bool
    ) -> WorkoutRoom {
        let limits = pick.isByHand ? pick.limits : .strictest([pick.limits, plain.limits])
        var room = WorkoutRoom()
        room.allowsHard = limits.blockedRuns.isDisjoint(with: .quality) && limits.qualityPerWeek == nil
        room.tighten(km: limits.maxRunKm, minutes: nil)
        if !wasTold(.time, on: today) { room.tighten(km: nil, minutes: minutes(on: today, limits)) }
        if limits.plannedShare < 1 || isFirm || isMore(item, than: base, pick) {
            room.tighten(km: base.run?.km, minutes: base.minutes)
        }
        return room
    }

    private func minutes(on day: LocalDate, _ limits: Core::Limits? = nil) -> Int? {
        let free = known.config.plan.freeDays.first { $0.weekday == day.weekday }?.minutes
        return [free, limits?.maxMinutes].compactMap(\.self).min()
    }

    /// Whether the length that was taken makes today a day to take it easy, which the app's own length doesn't.
    private func isMore(
        _ item: Proposal.Workout, than base: Core::Workout, _ pick: Recommendation
    ) -> Bool {
        guard let whole = WorkoutMaker(known, pick).whole(item),
            whole.run?.km ?? 0 > base.run?.km ?? 0 || whole.minutes ?? 0 > base.minutes ?? 0
        else { return false }
        func caution(with workout: Core::Workout) -> Set<RuleID> {
            let training = known.config.training
            let effort =
                switch workout.kind {
                case .quality: training.qualityEffort
                case .long: training.longEffort
                case .lift: training.liftEffort
                default: training.easyEffort
                }
            var input = DailyInput(
                day: today, log: known.log, wellbeing: known.history.wellbeing, pain: known.history.pain,
                hasNewSoreSpot: known.hasNewSoreSpot, plannedKm: workout.run?.km ?? 0)
            input.plannedLoad = effort * Double(workout.minutes ?? 0)
            input.recovery = pick.facts.recovery
            let rules = DailyRules(input, config: known.config)
            return Set(rules.fired.map(\.rule)).intersection([.runDown, .takeItEasy])
        }
        let new = caution(with: whole).subtracting(caution(with: base))
        return !new.allSatisfy { isTakenToday && wasTold($0, on: today) }
    }

    /// For a day that is still to come: nobody knows its limits yet, so it is what would hold today.
    private func laterRoom(
        on day: LocalDate, like base: Core::Workout?, _ pick: Recommendation, isFirm: Bool
    ) -> WorkoutRoom {
        var room = WorkoutRoom(later: pick)
        if !wasTold(.time, on: day) { room.tighten(km: nil, minutes: minutes(on: day)) }
        if isFirm { room.tighten(km: base?.run?.km, minutes: base?.minutes) }
        return room
    }
}

extension WorkoutRoom {
    /// The distance that would hold today, for any day after it.
    fileprivate init(later pick: Recommendation) {
        km = pick.facts.running?.capKm ?? .infinity
        for status in pick.pain { tighten(km: status.laterLimits.maxRunKm, minutes: nil) }
    }
}

extension Known {
    /// With what was taken for the first day of next week, which is in no week yet. With a rule about the body on, what
    /// the app has for that day stands.
    func withTomorrowTaken(_ pick: Recommendation) -> Recommendation {
        let day = today.adding(days: 1)
        guard day.weekStart != today.weekStart, pick.tomorrow.main.kind != .race,
            let taken = uses.taken(on: day), pick.hasNothing(against: taken.workouts.map(\.core), on: day)
        else { return pick }
        var pick = pick
        let maker = WorkoutMaker(self, pick)
        let room = WorkoutRoom(later: pick)
        let planned = pick.tomorrow.workouts
        pick.tomorrow.set(
            taken.workouts.sorted { $0.core.order < $1.core.order }.compactMap { item in
                maker.make(item, like: planned.first { $0.kind == item.core }, in: room)
            })
        return pick
    }

    /// What the user asked of today's lift, with the workout from a suggestion if they asked for no other one.
    public func liftWishes(_ own: LiftWishes?) -> LiftWishes? {
        guard own?.day != today || own?.workoutID == nil, choice == nil,
            let id = uses.taken(on: today)?.workouts.first(where: { $0.core == .lift })?.workoutID
        else { return own }
        var wishes = own?.day == today ? own! : LiftWishes(day: today)
        wishes.workoutID = id.text
        return wishes
    }
}

extension Core::Limits {
    /// It counts runs and the days between them, or changes what a run is. Only the planner does that.
    fileprivate var isForThePlanner: Bool {
        runsPerWeek != nil || qualityPerWeek != nil || restDayBetweenRuns || isRunWalk || plannedShare < 1
    }
}

extension Recommendation {
    fileprivate func hasRace(near day: LocalDate) -> Bool {
        goal.map { abs(day.days(since: $0.day)) <= 7 } == true
    }

    /// Whether what the rules say today leaves room for these on a day that they weren't asked about yet.
    fileprivate func hasNothing(against kinds: [WorkoutKind], on day: LocalDate) -> Bool {
        // A mild sore spot says itself what it leaves of the days to come.
        let firm = HeldWeek.firm.subtracting([.painLimits])
        guard !rulesFired.contains(where: { firm.contains($0.rule) }), !hasRace(near: day) else {
            return false
        }
        // Nobody knows yet how far somebody may go who hasn't run for weeks.
        if kinds.contains(where: \.isRun), facts.running == nil || limits.isForThePlanner { return false }
        return pain.map(\.laterLimits).allSatisfy { later in
            !later.isForThePlanner && kinds.allSatisfy(later.allows)
        }
    }

    /// Today's workouts, here and in the week. Never none.
    fileprivate var todays: [Core::Workout] {
        get { [pick, second?.workout].compactMap(\.self).filter { $0.kind != .rest } }
        set {
            guard let first = newValue.first else { return }
            (pick, second) = (first, newValue.dropFirst().first.map { SecondWorkout($0, after: first) })
            guard let index = week.days.firstIndex(where: { $0.day == day }) else { return }
            (week.days[index].main, week.days[index].second) = (first, second)
        }
    }
}

extension WeekDay {
    /// The harder one first. None makes it a day off.
    fileprivate mutating func set(_ workouts: [Core::Workout]) {
        let first = workouts.first ?? .rest
        (main, second) = (first, workouts.dropFirst().first.map { SecondWorkout($0, after: first) })
        optional = nil
    }
}

extension PastPlan.Workout {
    /// What the week is held to. Only what was asked for sets a length, and a hard run has its own.
    fileprivate init(_ day: LocalDate, taken: Proposal.Workout) {
        self.init(day, taken.core)
        isLight = taken.isLight
        guard taken.core != .quality else { return }
        km = taken.length.km
        if km == nil { minutes = taken.length.seconds.map { max(1, $0 / 60) } }
    }
}

extension Proposal.Workout {
    /// One that the app had planned, if the planner leaves it out now.
    fileprivate init?(_ slot: PastPlan.Workout) {
        guard let kind = SessionKind(rawValue: slot.kind.rawValue) else { return nil }
        self.init(
            kind,
            length: .init(
                seconds: slot.minutes.map { $0 * 60 }, meters: slot.km.map { Int(($0 * 1_000).rounded()) }),
            isLight: slot.isLight == true)
    }
}
