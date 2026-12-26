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

    public let id = UUID()
    public let file: StrongLiftsFile
    /// In the order of `file.lifts`.
    public let fates: [Fate]
    private let old: [String: RecordID]
    public var names: [Name]
    /// The user's own, and the ones that are chosen here.
    public private(set) var exercises: [RecordID: SavedExercise]
    /// Only for a user without workouts.
    public var offers: [Offer] = []
    public var takesOffers = true
    /// What the user typed, by the ID of a `Start`.
    public var weights: [String: Weight] = [:]
    private let hasWorkouts: Bool
    private let now: Date
    private let timeZone: TimeZone

    public init(_ file: StrongLiftsFile, _ reader: Reader, now: Date, in timeZone: TimeZone) throws {
        self.file = file
        self.now = now
        self.timeZone = timeZone
        let here = try reader.importedLifts(from: StrongLiftsFile.source)
        old = here.mapValues(\.id)
        let imported = Set(here.values.map(\.id))
        let ours = try reader.lifts().filter {
            $0.state == .finished && $0.doneSets > 0 && !imported.contains($0.id)
        }
        var place: [LocalDate: Int] = [:]
        fates = try file.lifts.map { lift in
            let times = LiftTimes(lift, place: &place, now: now, in: timeZone)
            if let old = here[lift.key] {
                guard reader.hasChanged(old, content: lift.content) else { return .here }
                return try reader.isEdited(old) ? .edited : .changed
            }
            return ours.contains(where: times.isSame) ? .logged : .new
        }

        exercises = Dictionary(
            uniqueKeysWithValues: try reader.all(SavedExercise.self).map { ($0.id, $0.body) })
        let before = Dictionary(
            try reader.importedNames(from: StrongLiftsFile.source).map { ($0.key.folded, $0.value) },
            uniquingKeysWith: { $1 })
        var count: [String: Int] = [:]
        var texts: [(key: String, text: String)] = []
        for (lift, fate) in zip(file.lifts, fates) where fate == .new || fate == .changed {
            for text in Set(lift.exercises.map(\.name)).sorted() {
                if count[text.folded] == nil { texts.append((text.folded, text)) }
                count[text.folded, default: 0] += 1
            }
        }
        let list = exercises
        names = texts.map { key, text in
            let known = before[key].flatMap { list[$0] == nil ? nil : $0 } ?? Self.match(text, list)
            return Name(text: text, lifts: count[key]!, choice: known.map { .exercise($0) })
        }
        hasWorkouts = try !reader.workouts().isEmpty
        for case .exercise(let id) in names.map(\.choice) { keep(id) }
        makeOffers()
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
        guard let index = names.firstIndex(where: { $0.id == name }) else { return }
        names[index].choice = choice
        if case .exercise(let id) = choice { keep(id) }
        makeOffers()
    }

    /// An exercise that the user makes up for it.
    public mutating func make(_ exercise: SavedExercise, for name: Name.ID) {
        let id = RecordID.new()
        exercises[id] = exercise
        choose(.exercise(id), for: name)
    }

    /// To choose from: the user's own first, then the ones that the app knows.
    public var allExercises: [ListedExercise] { ListedExercise.all(exercises) }

    private func exercise(_ name: String) -> RecordID? {
        guard case .exercise(let id) = names.first(where: { $0.id == name.folded })?.choice else {
            return nil
        }
        return id
    }

    // MARK: What it comes to

    public func count(_ fate: Fate) -> Int { fates.count { $0 == fate } }

    /// Every exercise is known or left out.
    public var isMatched: Bool { names.allSatisfy { $0.choice != nil } }
    public var isReady: Bool {
        isMatched
            && (!takesOffers || offers.flatMap(\.slots).allSatisfy { !$0.asksAboutTop || $0.hasTop != nil })
    }

    /// Everything that doesn't come in, and how often.
    public var unread: [StrongLiftsFile.Unread: Int] {
        var unread = file.unread
        for (lift, fate) in zip(file.lifts, fates) where fate == .new || fate == .changed {
            for part in lift.exercises {
                let missing = part.sets.count - done(part).count
                if exercise(part.name) != nil, missing > 0 { unread[.weight, default: 0] += missing }
            }
        }
        return unread
    }

    /// The sets with a weight that can be right. None is right only for an exercise with the body.
    private func done(_ part: StrongLiftsFile.Exercise) -> [ImportedLift.Done] {
        guard let exercise = exercise(part.name).flatMap({ exercises[$0] }) else { return [] }
        let isWithBody = exercise.rules.equipment == .added
        return part.sets.compactMap { set in
            guard isWithBody || set.milli ?? 0 > 0 else { return nil }
            return .init(reps: set.reps, weight: Weight(milli: set.milli ?? 0, unit: file.unit))
        }
    }

    /// What `Writer.save` adds.
    public var lifts: [ImportedLift] {
        var place: [LocalDate: Int] = [:]
        return zip(file.lifts, fates).compactMap { lift, fate in
            let times = LiftTimes(lift, place: &place, now: now, in: timeZone)
            guard fate == .new || fate == .changed else { return nil }
            let parts = lift.exercises.compactMap { part -> ImportedLift.Exercise? in
                let sets = done(part)
                guard let id = exercise(part.name), !sets.isEmpty else { return nil }
                return .init(name: part.name, id: id, isSeconds: part.isSeconds, sets: sets)
            }
            guard !parts.isEmpty else { return nil }
            return ImportedLift(
                key: lift.key, content: lift.content, workoutName: lift.name, day: Day(lift.day),
                start: Moment(times.start), end: Moment(times.end), isTimed: lift.start != nil,
                note: lift.note,
                exercises: parts, replaces: fate == .changed ? old[lift.key] : nil)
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
                guard let exercise = exercise(part.name), !done(part).isEmpty, seen.insert(exercise).inserted
                else {
                    return nil
                }
                let times = lifts.compactMap { $0.exercises.first { $0.name.folded == part.name.folded } }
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
    let end: Date
    let day: LocalDate
    let isWhole: Bool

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
        day = lift.day
        guard let from = lift.start else {
            // Midday stands for a time that nobody knows. Two on a day stay in their order.
            let number = place[lift.day, default: 0]
            place[lift.day] = number + 1
            let length = 60 * (lift.length ?? 0)
            start = min(date(720 + number), now.addingTimeInterval(-length))
            end = start.addingTimeInterval(length)
            isWhole = false
            return
        }
        start = min(date(from), now)
        var end = lift.end.map(date) ?? start.addingTimeInterval(60 * (lift.length ?? 0))
        // It went on past midnight.
        if end < start { end = calendar.date(byAdding: .day, value: 1, to: end)! }
        self.end = min(end, max(start, now))
        isWhole = self.end > start
    }

    /// Whether the user logged this one in our app too.
    func isSame(as ours: LiftSummary) -> Bool {
        guard isWhole else { return ours.day.date == day }
        return ours.startedAt.date < end && start < (ours.endedAt ?? ours.startedAt).date
    }
}

// MARK: Saving

extension Writer {
    /// Adds the lifts, with their exercises, and the workouts and weights to go on with. All of it or nothing.
    public func save(_ draft: LiftImportDraft, tz: String) throws {
        try save(draft, draft.lifts, tz: tz)
    }

    fileprivate func save(_ draft: LiftImportDraft, _ lifts: [ImportedLift], tz: String) throws {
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
        try importLifts(lifts, from: StrongLiftsFile.source, batch: .new(), tz: tz)
        if let first = lifts.map(\.day).min(), let last = lifts.map(\.day).max() {
            try linkImports(days: first...last)
        }
        for slot in try reader.workouts().flatMap(\.workout.slots) {
            guard let weight = draft.weights[slot.id], let track = RecordID(slot.trackID) else { continue }
            if try reader.weight(of: track) != weight { try setWeight(weight, track: track) }
        }
    }

    /// Takes back what one `save` added. Workouts and weights that the user confirmed stay.
    public func undo(_ batch: LiftImport) throws {
        let gone = Set(try undoImport(batch.id))
        let days =
            Day(batch.days.lowerBound.date.adding(days: -1))...Day(batch.days.upperBound.date.adding(days: 1))
        for workout in try reader.all(Store::Workout.self, days: days)
        where workout.body.liftSessionID.map(gone.contains) == true {
            var body = workout.body
            body.liftSessionID = nil
            try save(body, id: workout.id)
        }
        // One that it had replaced is back.
        try linkImports(days: days)
    }

    /// Ties imported lifts to the workouts that the other app saved to Health for them, so that each counts once.
    /// By their times, or by the day if the file has none. It runs whenever either of the two comes in.
    func linkImports(days: ClosedRange<Day>) throws {
        let lifts = try reader.importedLifts(days: days)
        guard !lifts.isEmpty else { return }
        let range = Day(days.lowerBound.date.adding(days: -1))...Day(days.upperBound.date.adding(days: 1))
        let all = try reader.all(Store::Workout.self, days: range).filter {
            $0.body.type == "lift" && $0.body.counts
        }.sorted { $0.body.startedAt < $1.body.startedAt }
        let linked = Set(all.compactMap(\.body.liftSessionID))
        var free = all.filter { $0.body.liftSessionID == nil }
        for lift in lifts where !linked.contains(lift.id) {
            let index = free.firstIndex { workout in
                lift.isTimeUnknown ? workout.body.day == lift.day : lift.isMostly(workout.body)
            }
            guard let index else { continue }
            let workout = free.remove(at: index)
            var body = workout.body
            body.liftSessionID = lift.id
            try save(body, id: workout.id)
        }
    }
}

extension LiftSession {
    /// They overlap by at least half of the shorter one, as copies do. Without a length, it began during it.
    fileprivate func isMostly(_ workout: Store::Workout) -> Bool {
        let end = endedAt ?? startedAt
        guard end > startedAt else { return (workout.startedAt...workout.endedAt).contains(startedAt) }
        let overlap = min(end, workout.endedAt).date.timeIntervalSince(max(startedAt, workout.startedAt).date)
        let shorter = min(
            end.date.timeIntervalSince(startedAt.date),
            workout.endedAt.date.timeIntervalSince(workout.startedAt.date))
        return overlap > 0 && overlap >= shorter / 2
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
            for exercise in lift.exercises { last["\(lift.workoutName.folded) \(exercise.id)"] = lift }
        }
        var draft = draft
        draft.weights = [:]
        do {
            try write(now: now) { writer in
                try writer.save(draft, last.values.sorted { $0.start < $1.start }, tz: tz)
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
