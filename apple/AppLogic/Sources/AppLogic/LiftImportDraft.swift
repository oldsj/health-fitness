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
        public let choice: Choice
        /// Nobody here knew it, so it comes in as an exercise of its own. The user can say that it is another one.
        public let isMade: Bool
        public var id: String { text.folded }
    }

    /// A workout to go on with, made from the last lift of that name.
    public struct Offer: Sendable, Identifiable {
        public struct Slot: Sendable, Identifiable {
            public let id: String
            public let exerciseID: RecordID
            let sets: [StrongLiftsFile.Set]
            let isSeconds: Bool
            /// Lately the first set was heavier than the others. That was the plan, unless the user says otherwise.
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
        /// What the next lift is planned with, on a normal day. In the unit of the gym, which can be another one than
        /// that of the file.
        public let weight: Weight?
        /// The unit to show it in, and to type another one in.
        public let unit: WeightUnit
        /// How many days ago the exercise was last done, if the weight is lighter for it.
        public let daysAway: Int?
        public let last: LiftTrack.LastTime?
    }

    /// A lift in the file that is on the same day as some that were logged in this app, and shares no time with any
    /// of them. The file has the time on the clock and no time zone, so after a trip it can still be one of them. One
    /// from the day before or after is there too if the clock of the file seems to be off by that much. Only the user
    /// knows. For the workouts in Health nobody is asked: the nearest one of the day is it.
    public struct Twin: Sendable, Identifiable {
        public struct Other: Sendable, Hashable, Identifiable {
            public let id: RecordID
            public let name: String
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
        /// `nil` until the user says it. If the file has no time for the lift, it starts with the only one of ours.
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
    /// The workout in Health that each lift is, by its place in the file.
    private let ties: [Int: RecordID]
    /// How many that came from an earlier file aren't in this one. They stay.
    public let missing: Int
    public private(set) var twins: [Twin]
    public private(set) var names: [Name] = []
    private var choices: [String: Name.Choice] = [:]
    /// Those that only the file knows.
    private var made: Set<RecordID> = []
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
        (found, ties, twins) = try reader.compare(file.lifts, known.fates, times, known.old)
        (old, missing) = (known.old, known.missing)
        fates = found
        unread = file.unread
        exercises = Dictionary(
            uniqueKeysWithValues: try reader.all(SavedExercise.self).map { ($0.id, $0.body) })
        hasWorkouts = try !reader.workouts().isEmpty

        let before = Dictionary(
            try reader.importedNames(from: StrongLiftsFile.source).map { ($0.key.folded, $0.value) },
            uniquingKeysWith: { $1 })
        let parts = Dictionary(grouping: file.lifts.flatMap(\.exercises), by: \.key)
        for part in file.lifts.lazy.flatMap(\.exercises) where choices[part.key] == nil {
            let known = before[part.key].flatMap { exercises[$0] == nil ? nil : $0 }
            if let id = known ?? Self.match(part.name, exercises) {
                choices[part.key] = .exercise(id)
                keep(id)
            }
            // Nobody knows it, or here it has always had a weight and in the file never: "Lunge" can be either.
            let weights = parts[part.key]!.flatMap(\.sets).map { $0.milli ?? 0 }
            let match = Self.match(part.name, exercises).flatMap { exercises[$0] }
            guard known == nil,
                match.map({ $0.rules.equipment != .added && weights.allSatisfy { $0 == 0 } }) ?? true
            else { continue }
            let id = Self.madeID(part.key)
            choices[part.key] = .exercise(id)
            if exercises[id] == nil {
                let lightest = weights.min().flatMap { $0 > 0 ? Weight(milli: $0, unit: file.unit) : nil }
                exercises[id] =
                    match?.withoutWeight(named: part.name)
                    ?? SavedExercise(named: part.name, lightest: lightest)
                made.insert(id)
            }
        }
        update()
    }

    /// Works out what comes in after an answer, once, because the screen reads it again and again.
    private mutating func update() {
        fates = found
        let answers = Dictionary(uniqueKeysWithValues: twins.map { ($0.id, $0) })
        for (index, lift) in file.lifts.enumerated() {
            guard let twin = answers[lift.key], case .same = twin.answer else { continue }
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
        names = texts.map { key, text in
            let choice = choices[key]!
            let isMade = if case .exercise(let id) = choice { made.contains(id) } else { false }
            return Name(text: text, lifts: count[key]!, choice: choice, isMade: isMade)
        }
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
                key: lift.key, content: lift.content(in: file.unit), workoutName: lift.name,
                day: Day(lift.day),
                start: Moment(time.start), end: Moment(time.end), isTimed: lift.start != nil, note: lift.note,
                exercises: parts, replaces: old[index], isAlone: answers[lift.key]?.answer == .another)
        }
        makeOffers()
    }

    /// What the user says about one of `twins`.
    public mutating func answer(_ answer: Twin.Answer, for twin: Twin.ID) {
        guard let index = twins.firstIndex(where: { $0.id == twin }) else { return }
        // Two lifts in the file aren't the same one.
        if case .same = answer {
            for other in twins.indices where twins[other].answer == answer { twins[other].answer = nil }
        }
        twins[index].answer = answer
        update()
    }

    /// The workouts in Health that lifts belong to, by the key of the lift.
    fileprivate var chosenWorkouts: [String: RecordID] {
        Dictionary(uniqueKeysWithValues: ties.map { (file.lifts[$0].key, $1) })
    }

    // MARK: Exercises

    /// The user's own of that name, or one that the app knows.
    private static func match(_ text: String, _ own: [RecordID: SavedExercise]) -> RecordID? {
        own.filter { !$0.value.isArchived && $0.value.name.exerciseKey == text.exerciseKey }.map(\.key).min()
            ?? KnownExercise.named(text)
    }

    /// The same on every phone, so that two of them never make two of one name.
    private static func madeID(_ key: String) -> RecordID {
        ImportedLift.exerciseID(named: key, from: StrongLiftsFile.source)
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

    public var isReady: Bool {
        twins.allSatisfy { $0.answer != nil }
            && (!takesOffers || offers.flatMap(\.slots).allSatisfy { !$0.asksAboutTop || $0.hasTop != nil })
    }

    /// The sets with a weight that can be right. None is right only for an exercise with the body.
    private func done(_ part: StrongLiftsFile.Exercise) -> [ImportedLift.Done] {
        guard let exercise = matched[part.key].flatMap({ exercises[$0] }) else { return [] }
        let isWithBody = exercise.rules.equipment == .added
        let isHelped =
            isWithBody && part.name.split { !$0.isLetter }.contains { $0.lowercased() == "assisted" }
        return part.sets.compactMap { set in
            guard isWithBody || set.milli ?? 0 > 0 else { return nil }
            // Help is less than nothing here, whichever way the file writes it.
            let milli = isHelped ? -abs(set.milli ?? 0) : set.milli ?? 0
            return .init(reps: set.reps, weight: Weight(milli: milli, unit: file.unit))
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
                    isSeconds: part.isSeconds, asksAboutTop: asks,
                    hasTop: answers["\(id) \(exercise)"] ?? (asks ? true : nil)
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

/// By how many seconds the clock in a file can be off, because it has no time zone. 0 comes first.
///
/// If most of the lifts are at the time of a workout once they are all moved by the same half hours, the file is from
/// another time zone. An hour more or less is right for a part of the year, because summer time doesn't begin
/// everywhere at once.
private func clockShifts(of lifts: [(start: Date, end: Date)], to others: [(start: Date, end: Date)])
    -> [TimeInterval]
{
    let day = 86_400.0
    let byDay = Dictionary(grouping: others) { ($0.start.timeIntervalSince1970 / day).rounded(.down) }
    var (counts, voters) = ([Double: Int](), 0)
    for lift in lifts {
        let place = (lift.start.timeIntervalSince1970 / day).rounded(.down)
        let near = [place - 1, place, place + 1].flatMap { byDay[$0] ?? [] }
        let isRight = near.contains { areCopies(lift, $0) }
        let found = Set(
            near.map { ($0.start.timeIntervalSince(lift.start) / 1_800).rounded() * 1_800 }.filter { shift in
                abs(shift) <= 14 * 3_600 && near.contains { areCopies(moved(lift, by: shift), $0) }
            })
        for shift in isRight ? [0] : found { counts[shift, default: 0] += 1 }
        if isRight || !found.isEmpty { voters += 1 }
    }
    guard let most = counts.max(by: { ($0.value, -abs($0.key)) < ($1.value, -abs($1.key)) }), most.key != 0,
        most.value > 1, 2 * most.value > voters
    else { return [0] }
    return [0, most.key, most.key - 3_600, most.key + 3_600]
}

/// Which of the others each lift is, by the day alone: the nearest ones first, and each of them only once.
private func nearest<Lift: Hashable, Other: Hashable>(
    _ lifts: [(id: Lift, day: LocalDate, start: Date)], _ others: [(id: Other, day: LocalDate, start: Date)]
) -> [Lift: Other] {
    let byDay = Dictionary(grouping: others.sorted { $0.start < $1.start }, by: \.day)
    let pairs = lifts.flatMap { lift in
        (byDay[lift.day] ?? []).map { (lift.id, $0.id, abs($0.start.timeIntervalSince(lift.start))) }
    }
    var (result, taken): ([Lift: Other], Set<Other>) = ([:], [])
    // A sort keeps the order of those that are as far away as each other, so the answer is always the same.
    for (lift, other, _) in pairs.sorted(by: { $0.2 < $1.2 }) where result[lift] == nil {
        if taken.insert(other).inserted { result[lift] = other }
    }
    return result
}

private func moved(_ span: (start: Date, end: Date), by shift: TimeInterval) -> (start: Date, end: Date) {
    (span.start.addingTimeInterval(shift), span.end.addingTimeInterval(shift))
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
            !reader.hasChanged(old, content: lift.content(in: file.unit))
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
        let isSameLog = open.count < file.lifts.count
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
            // Help is saved as less than nothing, and the file can have it either way.
            let sets = exercise.plan.sets.map {
                [$0.reps, $0.weight?.unit == unit ? abs($0.weight!.milli) : -1]
            }
            let name = exercise.plan.importedName?.folded
            let index = parts.firstIndex { part in
                // Sets that had no weight didn't come in.
                part.key == name
                    && (part.sets.map { [$0.reps, abs($0.milli ?? 0)] } == sets
                        || part.sets.filter { $0.milli != nil }.map { [$0.reps, abs($0.milli!)] } == sets)
            }
            index.map { _ = parts.remove(at: $0) }
            return index != nil
        }
    }
}

extension Reader {
    /// Which of the lifts in a file the user logged in this app too, which workout in Health each one is, and which
    /// could be one of ours at another time.
    fileprivate func compare(
        _ lifts: [StrongLiftsFile.Lift], _ fates: [LiftImportDraft.Fate], _ times: [LiftTimes],
        _ old: [Int: RecordID]
    ) throws -> (fates: [LiftImportDraft.Fate], ties: [Int: RecordID], twins: [LiftImportDraft.Twin]) {
        typealias Other = LiftImportDraft.Twin.Other
        var fates = fates
        let coming = lifts.indices.filter { fates[$0] == .new || fates[$0] == .changed }
        guard !coming.isEmpty, let first = lifts.map(\.day).min(), let last = lifts.map(\.day).max() else {
            return (fates, [:], [])
        }
        let days = Day(first.adding(days: -1))...Day(last.adding(days: 1))
        let spans = try importedSpans(days: days)
        let imported = Set(spans.map(\.id))
        var ours = Dictionary(
            grouping: try self.lifts(days: days).filter {
                $0.state == .finished && $0.hasWork && !imported.contains($0.id)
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
            $0.map { Other(id: $0.workout.id, name: "", start: $0.span.start, end: $0.span.end) }
        }

        // By time, which can be on the day before or after for one around midnight. All of the file says how its
        // clock is set, also the lifts that are here already.
        let shifts = clockShifts(
            of: times.filter(\.isTimed).map { ($0.start, $0.end) },
            to: workouts.map(\.span) + ours.values.joined().map { ($0.start, $0.end) })
        func take(_ others: inout [LocalDate: [Other]], _ index: Int, _ shift: TimeInterval) -> RecordID? {
            let (day, time) = (lifts[index].day, moved((times[index].start, times[index].end), by: shift))
            for day in [day, day.adding(days: -1), day.adding(days: 1)] {
                if let place = others[day]?.firstIndex(where: { areCopies(time, ($0.start, $0.end)) }) {
                    return others[day]!.remove(at: place).id
                }
            }
            return nil
        }
        var ties: [Int: RecordID] = [:]
        var open = coming.filter { old[$0].map(taken.contains) != true }
        for shift in shifts {
            for index in open where times[index].isTimed {
                // That a clock is off is only likely, and a lift that is left out is lost. So it decides nothing
                // about our own.
                if shift == 0, fates[index] == .new, take(&ours, index, shift) != nil {
                    fates[index] = .logged
                } else if let workout = take(&health, index, shift) {
                    ties[index] = workout
                } else {
                    continue
                }
                open.removeAll { $0 == index }
            }
        }

        // By day. A lift that Health has at another time is the nearest one of that day.
        let near = nearest(
            open.map { ($0, lifts[$0].day, times[$0].start) },
            health.flatMap { day, others in others.map { ($0.id, day, $0.start) } })
        ties.merge(near) { first, _ in first }

        // One of ours at another time can be another lift. Without a time in the file, the only one of ours is it.
        let alone = Set(spans.filter(\.isAlone).map(\.id))
        var known: Set<RecordID> = []
        /// Those of ours that it can be: all of its day, and what is at its time on another clock.
        func ownOnes(_ index: Int) -> [Other] {
            let day = lifts[index].day
            let around = [-1, 1].flatMap { ours[day.adding(days: $0)] ?? [] }
            let near = around.filter { other in
                times[index].isTimed
                    && shifts.contains {
                        areCopies(
                            moved((times[index].start, times[index].end), by: $0), (other.start, other.end))
                    }
            }
            return (ours[day] ?? []) + near
        }
        let twins = open.compactMap { index -> LiftImportDraft.Twin? in
            let lift = lifts[index]
            let others = fates[index] == .new ? ownOnes(index) : []
            guard !others.isEmpty else { return nil }
            var answer: LiftImportDraft.Twin.Answer?
            if old[index].map(alone.contains) == true {
                // The user said so about the one that it replaces.
                answer = .another
            } else if !times[index].isTimed, others.count == 1, known.insert(others[0].id).inserted {
                answer = .same(others[0].id)
            }
            return .init(
                id: lift.key, name: lift.name, day: lift.day, start: lift.start, others: others,
                answer: answer)
        }
        return (fates, ties, twins)
    }

    /// The lifts in Health that count, the first one first, and whose they are.
    ///
    /// - Parameter own: The bundle ID of this app.
    fileprivate func workoutsOfLifts(
        days: ClosedRange<Day>, own: String? = Bundle.main.bundleIdentifier
    ) throws -> [LiftWorkoutFound] {
        try all(Store::Workout.self, days: days).filter { $0.body.type == "lift" && $0.body.counts }
            .sorted { ($0.body.startedAt, $0.id) < ($1.body.startedAt, $1.id) }.map { workout in
                guard let lift = workout.body.liftSessionID else {
                    return .init(workout: workout, lift: nil, isFree: true)
                }
                // Our own lift can still be on its way from the watch when its workout is here.
                let isFree =
                    switch try state(of: lift) {
                    case .discarded: true
                    case nil: !isOurs(workout.body.sourceBundle, own: own)
                    default: false
                    }
                return .init(workout: workout, lift: lift, isFree: isFree)
            }
    }
}

/// A lift in Health.
private struct LiftWorkoutFound {
    let workout: Saved<Store::Workout>
    /// The one that it belongs to, also if that is gone.
    let lift: RecordID?
    /// No lift that is here has it.
    var isFree: Bool
    var span: (start: Date, end: Date) { (workout.body.startedAt.date, workout.body.endedAt.date) }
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

        try confirmWeights(of: draft)
    }

    /// What the user typed is their word, and so is what they saw next to the workouts that they go on with. Saved as
    /// such, it stays when the import is taken back, and no old date cuts it. Any other weight is still the file's.
    fileprivate func confirmWeights(of draft: LiftImportDraft) throws {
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
        guard draft.isReady else { throw StoreError.refused("not everything is answered") }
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
    /// By their times first, also if the file is from another time zone. What is left is the nearest one of its day. If
    /// one at the right time comes to Health later, that one takes its place.
    ///
    /// - Parameter chosen: The workouts that are known for some lifts.
    func linkImports(days: ClosedRange<Day>, chosen: [RecordID: RecordID] = [:]) throws {
        let range = Day(days.lowerBound.date.adding(days: -1))...Day(days.upperBound.date.adding(days: 1))
        let lifts = try reader.importedSpans(days: range)
        var all = try reader.workoutsOfLifts(days: range)
        // Tied by the day alone, and now there is one at its time.
        let byID = Dictionary(uniqueKeysWithValues: lifts.map { ($0.id, $0) })
        for index in all.indices where !all[index].isFree {
            guard let lift = all[index].lift.flatMap({ byID[$0] }), let start = lift.start else { continue }
            let time = (start.date, lift.end.date)
            if !areCopies(time, all[index].span),
                all.contains(where: { $0.isFree && areCopies(time, $0.span) })
            {
                all[index].isFree = true
            }
        }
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
        func link(at shift: TimeInterval) throws {
            try link { lift in
                guard let start = lift.start, shift == 0 || !lift.isAlone else { return nil }
                let time = moved((start.date, lift.end.date), by: shift)
                return all.firstIndex { $0.isFree && areCopies(time, $0.span) }
            }
        }
        try link(at: 0)
        if open.contains(where: { $0.start != nil && !$0.isAlone }), all.contains(where: \.isFree) {
            // Only all of the lifts together say that the file is from another time zone.
            let lifts = try reader.importedSpans()
            let days = lifts.map(\.day)
            let workouts = try reader.workoutsOfLifts(days: days.min()!...days.max()!)
            let timed = lifts.compactMap { lift in lift.start.map { ($0.date, lift.end.date) } }
            for shift in clockShifts(of: timed, to: workouts.map(\.span)).dropFirst() { try link(at: shift) }
        }
        let near = nearest(
            open.filter { !$0.isAlone }.map { ($0.id, $0.day.date, ($0.start ?? $0.end).date) },
            all.filter(\.isFree).map { ($0.workout.id, $0.workout.body.day.date, $0.span.start) })
        try link { lift in all.firstIndex { $0.isFree && $0.workout.id == near[lift.id] } }
        // One whose lift was taken back or replaced stands for itself again.
        for found in all where found.isFree {
            guard let lift = found.lift, try reader.lift(lift)?.imported != nil else { continue }
            var body = found.workout.body
            body.liftSessionID = nil
            try save(body, id: found.workout.id)
        }
    }
}

extension Store {
    /// The weights that the user's workouts would go on with, as the next lift would have them. Nothing is saved.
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
                let found = try writer.reader.workouts().flatMap(\.workout.slots).compactMap { slot in
                    try RecordID(slot.trackID).flatMap { track in
                        seen.insert(track).inserted ? try writer.reader.importedTrack(track) : nil
                    }.map { (slot, $0) }
                }
                try writer.confirmWeights(of: draft)
                let book = try Lifting(writer.reader).book
                let day = LocalMoment(now, in: TimeZone(identifier: tz) ?? .gmt)!.day
                let planned = Dictionary(
                    (book?.workouts ?? []).flatMap { workout in
                        book?.plan(workout.id, on: day, needs: LiftNeeds(minutes: Reader.anyMinutes))?
                            .exercises
                            ?? []
                    }.map { ($0.slotID, $0) }, uniquingKeysWith: { first, _ in first })
                for (slot, track) in found {
                    guard let exercise = RecordID(slot.exerciseID) else { continue }
                    let plan = planned[slot.id]
                    let weight =
                        plan?.sets.compactMap(\.weight).max { $0.isLighter(than: $1) } ?? track.weight
                    let days = plan?.notes.lazy.compactMap {
                        if case .afterGap(let days, _) = $0 { days } else { nil }
                    }
                    let isLighter = weight.flatMap { weight in track.weight.map(weight.isLighter) } ?? false
                    starts.append(
                        .init(
                            id: slot.id, exerciseID: exercise, isSeconds: slot.target.isSeconds,
                            weight: weight, unit: weight?.unit ?? draft.file.unit,
                            daysAway: isLighter ? days?.first : nil, last: track.last))
                }
                throw Undo()
            }
        } catch is Undo {}
        return starts
    }
}
