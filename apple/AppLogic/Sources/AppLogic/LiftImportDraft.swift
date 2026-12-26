import Core
import Foundation
import Store

/// What bringing in a StrongLifts file would do, for the user to look over and change. Nothing is saved before
/// `Writer.save`.
public struct LiftImportDraft: Sendable, Identifiable {
    /// What happens to a lift in the file.
    public enum Fate: Sendable, Hashable {
        case new
        /// It is here already, and the file says the same as the last time.
        case here
        /// It is here, and the file says something else now. The new one takes its place.
        case changed
        /// The same, but the user has changed it here since, so it stays as it is.
        case edited
        /// The user logged it in this app too, and that one counts.
        case logged
    }

    /// An exercise as the file calls it.
    public struct Name: Sendable, Identifiable {
        public enum Choice: Sendable, Hashable {
            case exercise(RecordID)
            case leftOut
        }
        public let text: String
        /// In how many lifts it is.
        public let lifts: Int
        /// `nil` until the user says what it is.
        public var choice: Choice?
        public var id: String { text.folded }
    }

    /// A workout to go on with, made from the last lift of that name.
    public struct Offer: Sendable, Identifiable {
        public struct Slot: Sendable, Identifiable {
            public let id: String
            public let exerciseID: RecordID
            let sets: [StrongLiftsFile.Set]
            let isSeconds: Bool
            /// Lately the first set was heavier than the others. Whether that was the plan, only the user knows.
            public let asksAboutTop: Bool
            public var hasTop: Bool?
        }
        public let id: RecordID
        public let name: String
        public var slots: [Slot]
    }

    /// The weight that an exercise goes on with.
    public struct Start: Sendable, Identifiable {
        /// Of the first slot that has it.
        public let id: String
        public let exerciseID: RecordID
        public let isSeconds: Bool
        public let weight: Weight?
        public let last: LiftTrack.LastTime?
    }

    /// A lift in the file that is on the same day as others and shares no time with any of them. The file has the
    /// time on the clock and no time zone, so after a trip it can still be one of them.
    public struct Twin: Sendable, Identifiable {
        public struct Other: Sendable, Hashable, Identifiable {
            public let id: RecordID
            /// Of a lift that was logged in this app. `nil` for a workout from Health.
            public let name: String?
            public let start: Date
            public let end: Date
        }
        public enum Answer: Sendable, Hashable {
            case same(RecordID)
            case another
        }
        /// The key of the lift.
        public let id: String
        public let name: String
        public let day: LocalDate
        /// Minutes after midnight.
        public let start: Int?
        public let others: [Other]
        /// `nil` until the user says it. It starts with the only one there is, if there is only one.
        public internal(set) var answer: Answer?
    }

    public let id = UUID()
    public let file: StrongLiftsFile
    /// In the order of `file.lifts`.
    public private(set) var fates: [Fate]
    /// Without what the user says about `twins`.
    private let found: [Fate]
    private let times: [LiftTimes]
    /// The lifts that are here now and that one in the file replaces, by its place there.
    private let old: [Int: RecordID]
    /// How many that came from an earlier file aren't in this one. They stay.
    public let missing: Int
    public private(set) var twins: [Twin]
    public private(set) var names: [Name] = []
    private var choices: [String: Name.Choice] = [:]
    /// The exercise of each name that comes in.
    private var matched: [String: RecordID] = [:]
    /// The user's own, and the ones that are chosen here.
    public private(set) var exercises: [RecordID: SavedExercise]
    /// What `Writer.save` adds.
    public private(set) var lifts: [ImportedLift] = []
    /// Everything that doesn't come in, and how often.
    public private(set) var unread: [StrongLiftsFile.Unread: Int]
    /// Only for a user without workouts.
    public var offers: [Offer] = []
    public var takesOffers = true
    /// What the user typed, by the ID of a `Start`.
    public var weights: [String: Weight] = [:]
    private let hasWorkouts: Bool

    public init(_ file: StrongLiftsFile, _ reader: Reader, now: Date, in timeZone: TimeZone) throws {
        self.file = file
        let here = try reader.importedLifts(from: StrongLiftsFile.source)
        let known = try KnownLifts(file, here, reader, now: now)
        var place: [LocalDate: Int] = [:]
        times = file.lifts.map { LiftTimes($0, place: &place, now: now, in: timeZone) }
        (found, twins) = try reader.compare(file.lifts, known.fates, times, known.old)
        (old, missing) = (known.old, known.missing)
        fates = found
        unread = file.unread
        exercises = Dictionary(
            uniqueKeysWithValues: try reader.all(SavedExercise.self).map { ($0.id, $0.body) })
        hasWorkouts = try !reader.workouts().isEmpty

        let before = Dictionary(
            try reader.importedNames(from: StrongLiftsFile.source).map { ($0.key.folded, $0.value) },
            uniquingKeysWith: { $1 })
        for part in file.lifts.lazy.flatMap(\.exercises) where choices[part.key] == nil {
            let known = before[part.key].flatMap { exercises[$0] == nil ? nil : $0 }
            guard let id = known ?? Self.match(part.name, exercises) else { continue }
            choices[part.key] = .exercise(id)
            keep(id)
        }
        update()
    }

    /// Works out what comes in after an answer, once, because the screen reads it again and again.
    private mutating func update() {
        fates = found
        let answers = Dictionary(uniqueKeysWithValues: twins.map { ($0.id, $0) })
        for (index, lift) in file.lifts.enumerated() {
            guard let twin = answers[lift.key], case .same(let id) = twin.answer,
                twin.others.contains(where: { $0.id == id && $0.name != nil })
            else { continue }
            fates[index] = .logged
        }
        let coming = file.lifts.indices.filter { fates[$0] == .new || fates[$0] == .changed }

        var count: [String: Int] = [:]
        var texts: [(key: String, text: String)] = []
        for lift in coming.map({ file.lifts[$0] }) {
            var seen: Set<String> = []
            for part in lift.exercises where seen.insert(part.key).inserted {
                if count[part.key] == nil { texts.append((part.key, part.name)) }
                count[part.key, default: 0] += 1
            }
        }
        names = texts.map { Name(text: $0.text, lifts: count[$0.key]!, choice: choices[$0.key]) }
        matched = [:]
        for (key, _) in texts { if case .exercise(let id) = choices[key] { matched[key] = id } }

        unread = file.unread
        lifts = coming.compactMap { index in
            let lift = file.lifts[index]
            let parts = lift.exercises.compactMap { part -> ImportedLift.Exercise? in
                guard let id = matched[part.key] else { return nil }
                let sets = done(part)
                if sets.count < part.sets.count {
                    unread[.weight, default: 0] += part.sets.count - sets.count
                }
                return sets.isEmpty
                    ? nil : .init(name: part.name, id: id, isSeconds: part.isSeconds, sets: sets)
            }
            guard !parts.isEmpty else { return nil }
            let time = times[index]
            return ImportedLift(
                key: lift.key, content: lift.content, workoutName: lift.name, day: Day(lift.day),
                start: Moment(time.start), end: Moment(time.end), isTimed: lift.start != nil, note: lift.note,
                exercises: parts, replaces: old[index], isAlone: answers[lift.key]?.answer == .another)
        }
        makeOffers()
    }

    /// What the user says about one of `twins`.
    public mutating func answer(_ answer: Twin.Answer, for twin: Twin.ID) {
        guard let index = twins.firstIndex(where: { $0.id == twin }) else { return }
        twins[index].answer = answer
        update()
    }

    /// The workouts in Health that the user chose for lifts, by the key of the lift.
    fileprivate var chosenWorkouts: [String: RecordID] {
        twins.reduce(into: [:]) { result, twin in
            if case .same(let id) = twin.answer,
                twin.others.contains(where: { $0.id == id && $0.name == nil })
            {
                result[twin.id] = id
            }
        }
    }

    // MARK: Exercises

    /// Only the same words in the same order, whatever their case, spaces, hyphens and a plural. Anything else is
    /// for the user to say.
    private static func match(_ text: String, _ own: [RecordID: SavedExercise]) -> RecordID? {
        func simple(_ text: String) -> String {
            let text = text.folded
            return text.hasSuffix("s") && !text.hasSuffix("ss") ? String(text.dropLast()) : text
        }
        let name = simple(text)
        return own.filter { !$0.value.isArchived && simple($0.value.name) == name }.map(\.key).min()
            ?? KnownExercise.all.first { simple($0.name) == name }?.id
    }

    private mutating func keep(_ id: RecordID) {
        if exercises[id] == nil { exercises[id] = KnownExercise.byID[id]?.saved }
    }

    public mutating func choose(_ choice: Name.Choice, for name: Name.ID) {
        choices[name] = choice
        if case .exercise(let id) = choice { keep(id) }
        update()
    }

    /// An exercise that the user makes up for it.
    public mutating func make(_ exercise: SavedExercise, for name: Name.ID) {
        let id = RecordID.new()
        exercises[id] = exercise
        choose(.exercise(id), for: name)
    }

    /// To choose from: the user's own first, then the ones that the app knows.
    public var allExercises: [ListedExercise] { ListedExercise.all(exercises) }

    // MARK: What it comes to

    public func count(_ fate: Fate) -> Int { fates.count { $0 == fate } }

    /// Every exercise is known or left out.
    public var isMatched: Bool { names.allSatisfy { $0.choice != nil } }
    public var isReady: Bool {
        isMatched && twins.allSatisfy { $0.answer != nil }
            && (!takesOffers || offers.flatMap(\.slots).allSatisfy { !$0.asksAboutTop || $0.hasTop != nil })
    }

    /// The sets with a weight that can be right. None is right only for an exercise with the body.
    private func done(_ part: StrongLiftsFile.Exercise) -> [ImportedLift.Done] {
        guard let exercise = matched[part.key].flatMap({ exercises[$0] }) else { return [] }
        let isWithBody = exercise.rules.equipment == .added
        return part.sets.compactMap { set in
            guard isWithBody || set.milli ?? 0 > 0 else { return nil }
            return .init(reps: set.reps, weight: Weight(milli: set.milli ?? 0, unit: file.unit))
        }
    }

    // MARK: Workouts to go on with

    /// Those that were in use at the end of the file. A program from long ago isn't one of them.
    private static let recentDays = 45
    private static let lookedAt = 5

    private mutating func makeOffers() {
        guard !hasWorkouts, let newest = file.lifts.last?.day else { return }
        let recent = file.lifts.filter { newest.days(since: $0.day) <= Self.recentDays }
        let answers = Dictionary(
            offers.flatMap { offer in offer.slots.map { ("\(offer.id) \($0.exerciseID)", $0.hasTop) } },
            uniquingKeysWith: { $1 })
        let named = Dictionary(grouping: recent) { $0.name.folded }
        offers = named.keys.sorted().compactMap { key in
            let lifts = named[key]!.suffix(Self.lookedAt)
            let id = ImportedLift.workoutID(named: lifts.last!.name, from: StrongLiftsFile.source)
            var seen: Set<RecordID> = []
            let slots = lifts.last!.exercises.compactMap { part -> Offer.Slot? in
                guard let exercise = matched[part.key], !done(part).isEmpty, seen.insert(exercise).inserted
                else {
                    return nil
                }
                let times = lifts.compactMap { $0.exercises.first { $0.key == part.key } }
                let asks = 2 * times.count(where: \.startsHeavy) > times.count
                return Offer.Slot(
                    id: ImportedLift.slotID(of: exercise, in: id).text, exerciseID: exercise, sets: part.sets,
                    isSeconds: part.isSeconds, asksAboutTop: asks, hasTop: answers["\(id) \(exercise)"] ?? nil
                )
            }
            return slots.isEmpty ? nil : Offer(id: id, name: lifts.last!.name, slots: slots)
        }
    }

    /// What a slot is planned as from now on.
    public func slot(_ slot: Offer.Slot) -> LiftSlot {
        // Sets that climb to a heavy one aren't all meant at its weight. Only those that were at it count.
        let heaviest = slot.sets.compactMap(\.milli).max()
        let climbs = slot.sets.last?.milli == heaviest && slot.sets.first?.milli != heaviest
        let sets = climbs ? slot.sets.filter { $0.milli == heaviest } : slot.sets
        func usual(_ sets: some Collection<StrongLiftsFile.Set>) -> RepTarget {
            let counts = Dictionary(grouping: sets, by: \.reps).mapValues(\.count)
            let reps = counts.max { ($0.value, $0.key) < ($1.value, $1.key) }!.key
            return RepTarget(reps, isSeconds: slot.isSeconds)
        }
        let hasTop = slot.asksAboutTop && slot.hasTop == true && sets.count > 1
        return LiftSlot(
            id: slot.id, exerciseID: slot.exerciseID.text, trackID: RecordID.new().text,
            target: hasTop ? usual(sets.prefix(1)) : usual(sets),
            scheme: hasTop
                ? .topAndBackoff(backoffs: sets.count - 1, reps: usual(sets.dropFirst()))
                : .straight(sets: sets.count))
    }

    fileprivate var workouts: [NamedWorkout] {
        guard takesOffers, !hasWorkouts else { return [] }
        return offers.map { offer in
            NamedWorkout(
                name: offer.name, workout: LiftWorkout(id: offer.id.text, slots: offer.slots.map(slot)))
        }
    }
}

extension StrongLiftsFile.Exercise {
    /// One heavy set, and then lighter ones that are all the same.
    fileprivate var startsHeavy: Bool {
        guard let first = sets.first?.milli, sets.count > 1, let second = sets[1].milli, second < first else {
            return false
        }
        return sets.dropFirst().allSatisfy { $0.milli == second }
    }
}

/// When a lift in the file was, as far as the file says.
private struct LiftTimes {
    let start: Date
    /// The same as the start if the length isn't known.
    let end: Date
    let isTimed: Bool

    /// - Parameter place: How many lifts without a time the day has had so far.
    init(_ lift: StrongLiftsFile.Lift, place: inout [LocalDate: Int], now: Date, in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        func date(_ minutes: Int) -> Date {
            calendar.date(
                from: DateComponents(
                    year: lift.day.year, month: lift.day.month, day: lift.day.day, hour: minutes / 60,
                    minute: minutes % 60))!
        }
        isTimed = lift.start != nil
        guard let from = lift.start else {
            // Midday stands for a time that nobody knows. Two on a day stay in their order.
            let number = place[lift.day, default: 0]
            place[lift.day] = number + 1
            let length = 60 * (lift.length ?? 0)
            start = min(date(720 + number), now.addingTimeInterval(-length))
            end = start.addingTimeInterval(length)
            return
        }
        start = min(date(from), now)
        var end = lift.end.map(date) ?? start.addingTimeInterval(60 * (lift.length ?? 0))
        // It went on past midnight.
        if end < start { end = calendar.date(byAdding: .day, value: 1, to: end)! }
        self.end = min(end, max(start, now))
    }
}

/// Whether two are copies of one: they share at least half of the shorter one. One without a length began during
/// the other, or a few minutes from it.
private func areCopies(_ a: (start: Date, end: Date), _ b: (start: Date, end: Date)) -> Bool {
    let shared = min(a.end, b.end).timeIntervalSince(max(a.start, b.start))
    let shorter = min(a.end.timeIntervalSince(a.start), b.end.timeIntervalSince(b.start))
    return shorter > 0 ? shared > 0 && shared >= shorter / 2 : shared >= -300
}

/// The lifts in a file next to those that came from an earlier one.
private struct KnownLifts {
    let fates: [LiftImportDraft.Fate]
    let old: [Int: RecordID]
    /// How many of the earlier ones the file doesn't have.
    let missing: Int

    init(_ file: StrongLiftsFile, _ here: [LiftSession], _ reader: Reader, now: Date) throws {
        var fates = file.lifts.map { _ in LiftImportDraft.Fate.new }
        var old: [Int: RecordID] = [:]
        var found: Set<RecordID> = []
        var open = Array(file.lifts.indices)
        let (days, keys) = (
            Dictionary(grouping: here, by: \.day.date), Dictionary(grouping: here) { $0.imported?.key }
        )
        func isSame(_ lift: StrongLiftsFile.Lift, _ old: LiftSession) -> Bool {
            !reader.hasChanged(old, content: lift.content)
        }
        /// Finds the one that each of the open ones is. One of the earlier ones is only ever one of them.
        func find(
            _ others: (StrongLiftsFile.Lift) -> [LiftSession]?,
            where fits: (StrongLiftsFile.Lift, LiftSession) -> Bool
        ) throws {
            for index in open {
                let lift = file.lifts[index]
                guard let other = others(lift)?.first(where: { !found.contains($0.id) && fits(lift, $0) })
                else { continue }
                found.insert(other.id)
                open.removeAll { $0 == index }
                if other.day.date == lift.day, isSame(lift, other) {
                    fates[index] = .here
                } else if try reader.isEdited(other) {
                    fates[index] = .edited
                } else {
                    (fates[index], old[index]) = (.changed, other.id)
                }
            }
        }
        // What is in it and when it was come before its number: StrongLifts can give a lift another one, for
        // example after one before it was deleted.
        try find({ keys[$0.key] }, where: isSame)
        try find({ days[$0.day] }, where: isSame)
        let isSameLog = open.count < file.lifts.count || here.count == 1
        try find({ keys[$0.key] }, where: { $0.isAt($1, now: now) })
        try find({ days[$0.day] }, where: { $0.isAt($1, now: now) })
        try find({ keys[$0.key] }, where: { _, _ in true })
        // The user can change its day. A number alone says nothing: after a fresh start in StrongLifts they begin
        // at 1 again. So the file has to be about the same lifts, and the sets have to be the same.
        if isSameLog { try find({ _ in here }, where: { $0.wasMoved(from: $1, unit: file.unit) }) }
        (self.fates, self.old, missing) = (fates, old, here.count - found.count)
    }
}

extension StrongLiftsFile.Lift {
    /// Whether an earlier one of the same day was at the same time. Without times, only the name can say it.
    fileprivate func isAt(_ old: LiftSession, now: Date) -> Bool {
        guard start != nil, !old.isTimeUnknown, let zone = TimeZone(identifier: old.start.tz) else {
            return name.folded == old.start.workoutName.folded
        }
        // By the clock on the wall where that one was imported, because that is all that the file has.
        var place: [LocalDate: Int] = [:]
        let times = LiftTimes(self, place: &place, now: now, in: zone)
        return areCopies(
            (times.start, times.end), (old.startedAt.date, (old.endedAt ?? old.startedAt).date))
    }

    /// Whether it has the number and all the sets of an earlier one that was on another day.
    fileprivate func wasMoved(from old: LiftSession, unit: WeightUnit) -> Bool {
        guard let number, old.imported?.key.split(separator: " ").last.map(String.init) == number else {
            return false
        }
        var parts = exercises
        return old.exercises.allSatisfy { exercise in
            let sets = exercise.plan.sets.map { [$0.reps, $0.weight?.unit == unit ? $0.weight!.milli : -1] }
            let name = exercise.plan.importedName?.folded
            let index = parts.firstIndex { part in
                // Sets that had no weight didn't come in.
                part.key == name
                    && (part.sets.map { [$0.reps, $0.milli ?? 0] } == sets
                        || part.sets.filter { $0.milli != nil }.map { [$0.reps, $0.milli!] } == sets)
            }
            index.map { _ = parts.remove(at: $0) }
            return index != nil
        }
    }
}

extension Reader {
    /// Which of the lifts in a file the user logged in this app too, and which could be another one of that day.
    fileprivate func compare(
        _ lifts: [StrongLiftsFile.Lift], _ fates: [LiftImportDraft.Fate], _ times: [LiftTimes],
        _ old: [Int: RecordID]
    ) throws -> (fates: [LiftImportDraft.Fate], twins: [LiftImportDraft.Twin]) {
        typealias Other = LiftImportDraft.Twin.Other
        var fates = fates
        let coming = lifts.indices.filter { fates[$0] == .new || fates[$0] == .changed }
        guard let first = coming.map({ lifts[$0].day }).min(), let last = coming.map({ lifts[$0].day }).max()
        else { return (fates, []) }
        let days = Day(first.adding(days: -1))...Day(last.adding(days: 1))
        let imported = Set(try importedSpans(days: days).map(\.id))
        var ours = Dictionary(
            grouping: try self.lifts(days: days).filter {
                $0.state == .finished && $0.doneSets > 0 && !imported.contains($0.id)
            }, by: \.day.date
        ).mapValues {
            $0.map {
                Other(
                    id: $0.id, name: $0.workoutName, start: $0.startedAt.date,
                    end: ($0.endedAt ?? $0.startedAt).date)
            }
        }
        let workouts = try workoutsOfLifts(days: days)
        // The one that a changed lift had is still its own.
        let replaced = Set(old.values)
        let taken = Set(workouts.compactMap(\.lift).filter(replaced.contains))
        var health = Dictionary(grouping: workouts.filter(\.isFree), by: \.workout.body.day.date).mapValues {
            $0.map {
                Other(
                    id: $0.workout.id, name: nil, start: $0.workout.body.startedAt.date,
                    end: $0.workout.body.endedAt.date)
            }
        }

        // By time, which can be on the day before or after for one around midnight.
        func take(_ others: inout [LocalDate: [Other]], _ index: Int) -> Bool {
            guard times[index].isTimed else { return false }
            let day = lifts[index].day
            for day in [day, day.adding(days: -1), day.adding(days: 1)] {
                let place = others[day]?.firstIndex {
                    areCopies((times[index].start, times[index].end), ($0.start, $0.end))
                }
                if let place {
                    others[day]!.remove(at: place)
                    return true
                }
            }
            return false
        }
        var open: [Int] = []
        for index in coming {
            if fates[index] == .new, take(&ours, index) {
                fates[index] = .logged
            } else if old[index].map(taken.contains) != true, !take(&health, index) {
                open.append(index)
            }
        }
        // By day. The only workout there is in Health is taken for it without a word, by `linkImports`.
        var twins: [LiftImportDraft.Twin] = []
        var known: Set<RecordID> = []
        for index in open {
            let lift = lifts[index]
            let others =
                ((fates[index] == .new ? ours[lift.day] : nil) ?? [])
                + (health[lift.day] ?? [])
            guard others.count > 1 || others.first?.name != nil else { continue }
            let only = others.count == 1 && known.insert(others[0].id).inserted ? others.first : nil
            twins.append(
                .init(
                    id: lift.key, name: lift.name, day: lift.day, start: lift.start, others: others,
                    answer: only.map { .same($0.id) }))
        }
        return (fates, twins)
    }

    /// The lifts in Health that count, the first one first, and whose they are.
    ///
    /// - Parameter own: The bundle ID of this app.
    fileprivate func workoutsOfLifts(
        days: ClosedRange<Day>, own: String? = Bundle.main.bundleIdentifier
    ) throws -> [(workout: Saved<Store::Workout>, lift: RecordID?, isFree: Bool)] {
        try all(Store::Workout.self, days: days).filter { $0.body.type == "lift" && $0.body.counts }
            .sorted { ($0.body.startedAt, $0.id) < ($1.body.startedAt, $1.id) }.map { workout in
                guard let lift = workout.body.liftSessionID else { return (workout, nil, true) }
                // Our own lift can still be on its way from the watch when its workout is here.
                let isFree =
                    switch try state(of: lift) {
                    case .discarded: true
                    case nil: !isOurs(workout.body.sourceBundle, own: own)
                    default: false
                    }
                return (workout, lift, isFree)
            }
    }
}

// MARK: Saving

extension Writer {
    /// Adds the lifts, with their exercises, and the workouts and weights to go on with. All of it or nothing.
    ///
    /// - Parameter onProgress: Called with how many of `draft.lifts` are in.
    public func save(_ draft: LiftImportDraft, tz: String, onProgress: (Int) -> Void = { _ in }) throws {
        // A lift that takes the place of another one on its day keeps the workout of that one.
        var chosen = draft.chosenWorkouts
        let replacing = draft.lifts.filter { $0.replaces != nil }
        if let first = replacing.map(\.day).min(), let last = replacing.map(\.day).max() {
            let workouts = Dictionary(
                try reader.workoutsOfLifts(days: first...last).compactMap { found in
                    found.lift.map { ($0, found.workout) }
                }, uniquingKeysWith: { first, _ in first })
            for lift in replacing where chosen[lift.key] == nil {
                guard let workout = workouts[lift.replaces!], workout.body.day == lift.day else { continue }
                chosen[lift.key] = workout.id
            }
        }

        let result = try add(draft, draft.lifts, tz: tz, onProgress: onProgress)
        if let days = result.days {
            let links = chosen.compactMap { key, workout in result.added[key].map { ($0, workout) } }
            try linkImports(days: days, chosen: Dictionary(uniqueKeysWithValues: links))
        }

        // What the user typed is their word, and so is what they saw next to the workouts that they go on with.
        // Saved as such, it stays when the import is taken back, and no old date cuts it.
        let offered = Set(draft.workouts.flatMap { $0.workout.slots.map(\.id) })
        var seen: Set<String> = []
        for slot in try reader.workouts().flatMap(\.workout.slots) where seen.insert(slot.trackID).inserted {
            guard let track = RecordID(slot.trackID) else { continue }
            let shown = offered.contains(slot.id) ? try reader.importedTrack(track)?.weight : nil
            if let weight = draft.weights[slot.id] ?? shown { try setWeight(weight, track: track) }
        }
    }

    fileprivate func add(
        _ draft: LiftImportDraft, _ lifts: [ImportedLift], tz: String, onProgress: (Int) -> Void = { _ in }
    ) throws -> ImportResult {
        guard draft.isReady else { throw StoreError.refused("not everything is matched") }
        let saved = Set(try reader.all(SavedExercise.self).map(\.id))
        for id in Set(lifts.flatMap { $0.exercises.map(\.id) }).subtracting(saved).sorted() {
            guard let exercise = draft.exercises[id] else { throw StoreError.refused("no such exercise") }
            try save(exercise, id: id)
        }
        // Before the lifts, which look for their weights here.
        for workout in draft.workouts {
            try save(WorkoutDraft(workout, in: Lifting(reader), unit: draft.file.unit))
        }
        return try importLifts(
            lifts, from: StrongLiftsFile.source, batch: .new(), tz: tz, onProgress: onProgress)
    }

    /// Takes back what one `save` added. Workouts and weights that the user confirmed stay.
    public func undo(_ batch: LiftImport) throws {
        if let days = try undoImport(batch.id).days { try linkImports(days: days) }
    }

    /// Ties imported lifts to the workouts that the other app saved to Health for them, so that each counts once.
    /// It runs whenever either of the two comes in.
    ///
    /// By their times first. The file has no time zone, so one without a match is the only free one of its day.
    /// With more of them nobody knows which, and `LiftImportDraft.twins` asks.
    ///
    /// - Parameter chosen: The workouts that are known for some lifts.
    func linkImports(days: ClosedRange<Day>, chosen: [RecordID: RecordID] = [:]) throws {
        let range = Day(days.lowerBound.date.adding(days: -1))...Day(days.upperBound.date.adding(days: 1))
        let lifts = try reader.importedSpans(days: range)
        var all = try reader.workoutsOfLifts(days: range)
        let taken = Set(all.filter { !$0.isFree }.compactMap(\.lift))
        var open = lifts.filter { !taken.contains($0.id) }
        func link(_ find: (ImportedSpan) -> Int?) throws {
            for lift in open {
                guard let index = find(lift) else { continue }
                let workout = all[index].workout
                var body = workout.body
                body.liftSessionID = lift.id
                try save(body, id: workout.id)
                all[index].isFree = false
                open.removeAll { $0.id == lift.id }
            }
        }
        try link { lift in all.firstIndex { $0.isFree && $0.workout.id == chosen[lift.id] } }
        try link { lift in
            guard let start = lift.start else { return nil }
            return all.firstIndex {
                $0.isFree
                    && areCopies(
                        (start.date, lift.end.date),
                        ($0.workout.body.startedAt.date, $0.workout.body.endedAt.date))
            }
        }
        try link { lift in
            let ofDay = all.indices.filter { all[$0].isFree && all[$0].workout.body.day == lift.day }
            return lift.isAlone || ofDay.count != 1 ? nil : ofDay[0]
        }
        // One whose lift was taken back or replaced stands for itself again.
        for (workout, lift, isFree) in all where isFree {
            guard let lift, try reader.lift(lift)?.imported != nil else { continue }
            var body = workout.body
            body.liftSessionID = nil
            try save(body, id: workout.id)
        }
    }
}

extension Store {
    /// The weights that the user's workouts would go on with. Nothing is saved.
    public func starts(after draft: LiftImportDraft, now: Date, tz: String) throws -> [LiftImportDraft.Start]
    {
        struct Undo: Error {}
        var starts: [LiftImportDraft.Start] = []
        // Only the last lift with each exercise in each workout says anything about them.
        var last: [String: ImportedLift] = [:]
        for lift in draft.lifts {
            let name = lift.workoutName.folded
            for exercise in lift.exercises { last["\(name) \(exercise.id)"] = lift }
        }
        do {
            try write(now: now) { writer in
                _ = try writer.add(draft, Set(last.values).sorted { $0.start < $1.start }, tz: tz)
                var seen: Set<RecordID> = []
                for slot in try writer.reader.workouts().flatMap(\.workout.slots) {
                    guard let track = RecordID(slot.trackID), let exercise = RecordID(slot.exerciseID),
                        seen.insert(track).inserted, let state = try writer.reader.importedTrack(track)
                    else { continue }
                    starts.append(
                        .init(
                            id: slot.id, exerciseID: exercise, isSeconds: slot.target.isSeconds,
                            weight: state.weight, last: state.last))
                }
                throw Undo()
            }
        } catch is Undo {}
        return starts
    }
}
