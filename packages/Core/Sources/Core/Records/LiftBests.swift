/// One exercise of one lift, as it was logged, typed or imported.
public struct LiftedExercise: Hashable, Sendable {
    public enum Origin: Hashable, Sendable {
        case logged, typed, imported
    }

    public var exerciseID: String
    /// Of the session, or of the typed result.
    public var workoutID: String
    public var day: LocalDate
    public var sets: [LiftSetResult]
    /// Reps are seconds.
    public var isSeconds: Bool
    /// Light days set no record. Days held back for other reasons do.
    public var isLight: Bool
    public var origin: Origin
    /// Over a limit in any way, such as too much pain during it or the next morning.
    public var isOverLimit: Bool
    /// Only for the estimated max of a bodyweight exercise, from the last 60 days.
    public var bodyWeight: Weight?

    public init(
        exerciseID: String, workoutID: String, day: LocalDate, sets: [LiftSetResult],
        isSeconds: Bool = false, isLight: Bool = false, origin: Origin = .logged, isOverLimit: Bool = false,
        bodyWeight: Weight? = nil
    ) {
        self.exerciseID = exerciseID
        self.workoutID = workoutID
        self.day = day
        self.sets = sets
        self.isSeconds = isSeconds
        self.isLight = isLight
        self.origin = origin
        self.isOverLimit = isOverLimit
        self.bodyWeight = bodyWeight
    }
}

/// One set that was really lifted.
public struct LiftMark: Hashable, Sendable {
    public let exerciseID: String
    public let workoutID: String
    public let day: LocalDate
    /// As it was entered.
    public let weight: Weight
    /// The weaker side of a one-sided exercise. Seconds for a hold.
    public let reps: Int
    public let isSeconds: Bool
    public let origin: LiftedExercise.Origin
    public let isOverLimit: Bool
    let bodyWeight: Weight?
}

public struct RepBest: Hashable, Sendable {
    /// For at least this many reps.
    public let reps: Int
    public let best: LiftMark
    /// Comes first. Only there if the best ever is over a year old.
    public let bestInYear: LiftMark?
}

/// A point of the line over time. An estimate, never a record.
public struct EstimatedMax: Hashable, Sendable {
    public let value: Double
    public let from: LiftMark
}

public struct LiftCard: Hashable, Sendable {
    /// For 1, 3, 5, 8 and 10 reps, without those never done. Empty for holds.
    public var repBests: [RepBest]
    public var lately: Change?
    /// What the lifting rules plan next, if it is heavier than last time.
    public var next: Weight?
    /// During a cut: "Holding 80 kg for 5 is the job right now."
    public var holding: LiftMark?
    /// There is only one day with a result.
    public var isStartingPoint: Bool
}

/// Rep bests, reps at a weight and estimates, each exercise by itself.
public struct LiftBests: Sendable {
    private let exercises: [String: LiftExercise]
    private let config: RecordConfig
    /// Oldest first. Without warm-ups, light days and sets that weren't done.
    private let marks: [String: [LiftMark]]

    /// Entries of an exercise that isn't in `exercises` are left out.
    public init(
        _ entries: [LiftedExercise], exercises: [LiftExercise], config: RecordConfig = RecordConfig()
    ) {
        self.config = config
        let byID = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.exercises = byID
        var marks: [String: [LiftMark]] = [:]
        for entry in entries where !entry.isLight {
            guard let exercise = byID[entry.exerciseID] else { continue }
            for set in entry.sets where set.role != .warmup {
                guard let weight = set.lifted, let reps = set.counted(oneSided: exercise.oneSided), reps > 0
                else { continue }
                marks[exercise.id, default: []].append(
                    LiftMark(
                        exerciseID: exercise.id, workoutID: entry.workoutID, day: entry.day, weight: weight,
                        reps: reps, isSeconds: entry.isSeconds, origin: entry.origin,
                        isOverLimit: entry.isOverLimit, bodyWeight: entry.bodyWeight))
            }
        }
        self.marks = marks.mapValues { marks in
            marks.enumerated().sorted { ($0.element.day, $0.offset) < ($1.element.day, $1.offset) }
                .map(\.element)
        }
    }

    /// The heaviest set of each lift, or the longest hold with the most weight, oldest first.
    public func heaviestSets(_ exerciseID: String) -> [LiftMark] {
        var result: [LiftMark] = []
        for mark in marks[exerciseID] ?? [] {
            guard let index = result.lastIndex(where: { $0.workoutID == mark.workoutID }) else {
                result.append(mark)
                continue
            }
            result[index] = heaviest([result[index], mark], reps: 1)!
        }
        return result
    }

    public func repBests(_ exerciseID: String, today: LocalDate) -> [RepBest] {
        let all = known(exerciseID, today: today).filter { !$0.isSeconds }
        let year = all.filter { config.isInYear($0.day, before: today) }
        return config.repCounts.compactMap { reps in
            guard let best = heaviest(all, reps: reps) else { return nil }
            let isOld = !config.isInYear(best.day, before: today)
            return RepBest(reps: reps, best: best, bestInYear: isOld ? heaviest(year, reps: reps) : nil)
        }
    }

    /// The most reps at exactly this weight, or the most seconds.
    public func mostReps(_ exerciseID: String, at weight: Weight, isSeconds: Bool = false, today: LocalDate)
        -> LiftMark?
    {
        most(known(exerciseID, today: today).filter { $0.isSeconds == isSeconds }, at: weight)
    }

    /// The best estimate of each day, from sets of up to 10 reps, oldest first.
    public func estimates(_ exerciseID: String, in unit: WeightUnit, today: LocalDate) -> [EstimatedMax] {
        var result: [EstimatedMax] = []
        for mark in known(exerciseID, today: today) {
            guard let value = estimate(mark, in: unit) else { continue }
            if let last = result.last, last.from.day == mark.day {
                if value > last.value { result[result.count - 1] = EstimatedMax(value: value, from: mark) }
            } else {
                result.append(EstimatedMax(value: value, from: mark))
            }
        }
        return result
    }

    /// How much lower the best estimate of the last two weeks is than the one of about 6 weeks ago, in percent.
    /// `nil` when it isn't by more than `strengthDrop`, or when one of the two isn't known.
    public func strengthLost(_ exerciseID: String, today: LocalDate) -> Double? {
        let points = estimates(exerciseID, in: .kg, today: today)
        func best(_ isIn: (Int) -> Bool) -> Double? {
            points.filter { isIn(today.days(since: $0.from.day)) }.map(\.value).max()
        }
        guard let now = best({ $0 < config.strengthDays }), let before = best(config.strengthBefore.contains)
        else { return nil }
        let lost = (1 - now / before) * 100
        return lost > config.strengthDrop ? lost : nil
    }

    /// `book` is only read, for the weight that is planned anyway.
    public func card(
        _ exerciseID: String, book: LiftBook? = nil, today: LocalDate, state: CardState = CardState()
    ) -> LiftCard {
        let all = known(exerciseID, today: today)
        var card = LiftCard(
            repBests: repBests(exerciseID, today: today), isStartingPoint: Set(all.map(\.day)).count == 1)
        let points = estimates(exerciseID, in: .kg, today: today)
        func highest(_ points: [EstimatedMax]) -> EstimatedMax? {
            points.max { ($0.value, $1.from.day) < ($1.value, $0.from.day) }
        }
        if let (recent, earlier) = config.periods(
            points, day: \.from.day, today: today, state: state, recent: config.recentDays,
            earlier: config.earlierDays), let new = highest(recent), let old = highest(earlier)
        {
            card.lately = Change(
                recent: new.value, earlier: old.value, earlierDay: old.from.day, lessIsBetter: false,
                same: config.sameLift)
        }
        if state.showsNextMark(forLift: true, today: today, config: config) {
            card.next = book?.nextHeavierWeight(exerciseID, today: today)
        }
        if state.isCutting, !state.isSore {
            let days = config.earlierDays.upperBound
            card.holding =
                highest(points.filter { today.days(since: $0.from.day) < days })?.from
                ?? heaviest(all.filter { !$0.isSeconds && today.days(since: $0.day) < days }, reps: 1)
        }
        return card
    }

    /// The one line after a lift, or after typing one. `lastSaid` has the day of the last
    /// new best for each subject.
    public func line(for workoutID: String, lastSaid: [RecordSubject: LocalDate] = [:]) -> RecordLine? {
        var lines: [RecordLine] = []
        for (exerciseID, all) in marks.sorted(by: { $0.key < $1.key }) {
            let new = all.filter { $0.workoutID == workoutID }
            guard let first = new.first, !new.contains(where: { $0.isOverLimit || $0.origin == .imported })
            else { continue }
            let subject = RecordSubject.lift(exerciseID)
            func add(_ kind: RecordLine.Kind, _ mark: LiftMark, _ gain: Double = 0) {
                lines.append(RecordLine(subject: subject, kind: kind, result: .lift(mark), gain: gain))
            }
            let earlier = all.filter {
                $0.workoutID != workoutID && $0.day <= first.day && $0.isSeconds == first.isSeconds
            }
            if earlier.isEmpty {
                if let start = heaviest(new, reps: 1) { add(.startingPoint, start) }
                continue
            }
            guard
                config.allowsNewBest(
                    on: first.day, after: earlier.map(\.day),
                    hasOlderTypedOrImported: earlier.contains { $0.origin != .logged && $0.day < first.day },
                    lastSaid: lastSaid[subject])
            else { continue }
            let year = earlier.filter { config.isInYear($0.day, before: first.day) }
            for mark in new where mark.isSeconds == first.isSeconds {
                if let gain = gain(of: mark, over: earlier) {
                    add(.newBest, mark, gain)
                } else if let gain = gain(of: mark, over: year) {
                    add(.bestInAYear, mark, gain)
                }
            }
        }
        return RecordLine.biggest(lines)
    }

    // MARK: Sets

    private func known(_ exerciseID: String, today: LocalDate) -> [LiftMark] {
        (marks[exerciseID] ?? []).filter { $0.day <= today }
    }

    /// The heaviest weight for at least `reps`. The most reps, then the first time, win a tie.
    private func heaviest(_ marks: [LiftMark], reps: Int) -> LiftMark? {
        var best: LiftMark?
        for mark in marks where mark.reps >= reps {
            if let best, (mark.weight.mass, mark.reps) <= (best.weight.mass, best.reps) { continue }
            best = mark
        }
        return best
    }

    private func most(_ marks: [LiftMark], at weight: Weight) -> LiftMark? {
        var best: LiftMark?
        for mark in marks where mark.weight.mass == weight.mass && mark.reps > best?.reps ?? 0 { best = mark }
        return best
    }

    private func estimate(_ mark: LiftMark, in unit: WeightUnit) -> Double? {
        guard !mark.isSeconds, mark.reps <= config.estimatedMaxReps, var exercise = exercises[mark.exerciseID]
        else { return nil }
        // `reps` is already the weaker side.
        exercise.oneSided = false
        return exercise.estimatedMax(
            [LiftSetResult(weight: mark.weight, reps: mark.reps)], bodyWeight: mark.bodyWeight, in: unit)
    }

    /// `nil` unless the set beats a rep best or the most reps at its weight, and nothing
    /// earlier was at least as heavy for at least as many reps.
    private func gain(of mark: LiftMark, over earlier: [LiftMark]) -> Double? {
        guard !earlier.contains(where: { $0.weight.mass >= mark.weight.mass && $0.reps >= mark.reps })
        else { return nil }
        // Without the body weight, the share of an added weight means nothing.
        let isAdded = exercises[mark.exerciseID]?.equipment == .added
        var gains: [Double] = []
        for reps in config.repCounts where !mark.isSeconds && reps <= mark.reps {
            guard let old = heaviest(earlier, reps: reps)?.weight.mass, old < mark.weight.mass else {
                continue
            }
            gains.append(isAdded || old <= 0 ? 0 : Double(mark.weight.mass) / Double(old) - 1)
        }
        if let old = most(earlier, at: mark.weight)?.reps {
            let base = mark.isSeconds ? 0.0 : 30.0
            gains.append((base + Double(mark.reps)) / (base + Double(old)) - 1)
        }
        return gains.max()
    }
}

extension LiftBook {
    /// The weight planned for the next time this exercise comes up, if it is heavier than
    /// what was lifted last time.
    func nextHeavierWeight(_ exerciseID: String, today: LocalDate) -> Weight? {
        guard let loads = loads(for: exerciseID) else { return nil }
        let trackIDs = Set(workouts.flatMap(\.slots).filter { $0.exerciseID == exerciseID }.map(\.trackID))
        // With a track in each workout, the one done longest ago comes next.
        let next = trackIDs.sorted().compactMap { tracks[$0] }.filter { $0.last != nil }
            .min { $0.last!.date < $1.last!.date }
        guard let next, let last = next.last,
            let planned = next.afterGap(on: today, loads: loads, config: config).0.weight,
            let weight = loads.fit(planned),
            last.sets.compactMap(\.lifted).allSatisfy({ $0.isLighter(than: weight) })
        else { return nil }
        return weight
    }
}
