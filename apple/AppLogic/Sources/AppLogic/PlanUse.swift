import Core
import Foundation
import Store

// What the user took from a suggestion, as choices of their own. See "How it gets into the plan" in docs/planning.md.

/// One tap on "Use it": what each of its days is for since then.
///
/// Each day is saved as a `UserOverride` of that day, like a choice under Change today, with the workouts beside it. So
/// it goes to the watch and into a copy like any choice, and a version of the app that doesn't know the workouts still
/// knows the kind. None of Claude's words are in it.
struct PlanUse: Sendable {
    struct Taken: Equatable, Sendable {
        /// None on a day off.
        var workouts: [Proposal.Workout]
        /// The names of the rules that were against it, as the user was told.
        var told: Set<String>
    }

    let id: String
    let proposalID: RecordID
    let at: Moment
    let deviceID: RecordID
    fileprivate(set) var days: [LocalDate: Taken]
    /// What each day was for before.
    fileprivate(set) var was: [LocalDate: Core::Choice]
}

extension UserOverride {
    fileprivate static let planned = "planned"
    fileprivate static let use = "use"

    /// For `taken` from a suggestion on `day`.
    init(
        on day: LocalDate, _ taken: PlanUse.Taken, insteadOf was: Core::Choice, use: String,
        _ proposalID: RecordID
    ) throws {
        let main = taken.workouts.min { $0.core.order < $1.core.order }
        let choice = Core::Choice(main?.core ?? .rest, isLight: main?.isLight ?? false)
        guard case .object(var to) = try choice.json() else { throw StoreError.damaged("choice") }
        to[Self.planned] = .object([
            Self.use: .string(use), "proposal_id": proposalID.json,
            "workouts": .array(taken.workouts.map(\.json)),
            "told": .array(taken.told.sorted().map(JSON.string)),
        ])
        self.init(day: Day(day), kind: .somethingElse, from: try was.json(), to: .object(to))
    }

    /// Takes back a whole use. Without a `to`, so that a version that doesn't know this goes back to the app's own.
    init(undoing use: String, on today: LocalDate) {
        self.init(day: Day(today), kind: .swap, from: .object([Self.use: .string(use)]))
    }

    fileprivate var undone: String? {
        guard to == nil, case .object(let fields) = from, case .string(let use)? = fields[Self.use] else {
            return nil
        }
        return use
    }

    fileprivate var taken: (use: String, proposalID: RecordID, taken: PlanUse.Taken)? {
        guard case .object(let fields)? = to, case .object(let planned)? = fields[Self.planned],
            case .string(let use)? = planned[Self.use],
            let proposalID = planned["proposal_id"].flatMap(RecordID.init(json:)),
            let workouts = planned["workouts"].flatMap([Proposal.Workout].init(json:)),
            let told = planned["told"].flatMap([String].init(json:))
        else { return nil }
        return (use, proposalID, .init(workouts: workouts, told: Set(told)))
    }
}

extension Core::Choice {
    func json() throws -> JSON { try JSON(parsing: JSONEncoder().encode(self)) }
}

extension WorkoutKind {
    /// The harder one comes first on a day with two.
    var order: Int { Self.allCases.firstIndex(of: self)! }
}

/// What the user chose, day by day, with what they took from suggestions and without what they took back.
struct PlanUses: Sendable {
    /// The oldest first.
    let standing: [PlanUse]
    /// From a use that was taken back until then. The picks in between are as if they had never been.
    let undone: [Range<Moment>]
    /// Oldest first, without uses that don't count and without what took them back.
    private let choices: [Saved<UserOverride>]

    /// A proposal has 16 weeks at most, and waits for one.
    private static let days = 17 * 7

    init(_ reader: Reader, today: LocalDate) throws {
        let all = try reader.all(
            UserOverride.self,
            days: Day(today.adding(days: -Self.days))...Day(today.adding(days: Self.days))
        ).sorted { ($0.editedAt, $0.deviceID) < ($1.editedAt, $1.deviceID) }
        var uses: [PlanUse] = []
        var back: [String: Moment] = [:]
        for one in all {
            if let use = one.body.undone { back[use] = back[use] ?? one.editedAt }
            guard let (id, proposalID, taken) = one.body.taken else { continue }
            let day = one.body.day.date
            if !uses.contains(where: { $0.id == id }) {
                uses.append(
                    PlanUse(
                        id: id, proposalID: proposalID, at: one.editedAt, deviceID: one.deviceID, days: [:],
                        was: [:]))
            }
            let index = uses.firstIndex { $0.id == id }!
            uses[index].days[day] = taken
            uses[index].was[day] = try? JSONDecoder().decode(
                Core::Choice.self, from: Data(one.body.from.text.utf8))
        }
        // Two phones can both use the same one before they hear of each other. Its words held for one whole set of days,
        // so the days of both are never put together: the first use counts, as the first answer does.
        var seen: Set<RecordID> = []
        let first = uses.filter { seen.insert($0.proposalID).inserted }
        standing = first.filter { back[$0.id] == nil }
        undone = first.compactMap { use in
            back[use.id].flatMap { use.at < $0 ? use.at..<$0 : nil }
        }
        let counts = Set(standing.map(\.id))
        choices = all.filter { one in
            one.body.undone == nil && one.body.taken.map { counts.contains($0.use) } ?? true
        }
    }

    func last(on day: LocalDate) -> Saved<UserOverride>? { choices.last { $0.body.day.date == day } }

    /// What the user chose by hand. What they took from a suggestion isn't that: it is the plan.
    func choice(on day: LocalDate) throws -> Core::Choice? {
        guard let last = last(on: day), last.body.taken == nil else { return nil }
        return try last.body.to.map {
            try JSONDecoder().decode(Core::Choice.self, from: Data($0.text.utf8))
        }
    }

    /// What a day is for since the user took it. A choice by hand comes on top of it, and doesn't end it.
    func taken(on day: LocalDate) -> PlanUse.Taken? {
        choices.last { $0.body.day.date == day && $0.body.taken != nil }?.body.taken?.taken
    }

    /// Whether it was taken on its own day, knowing how that day is, and nothing was chosen since.
    func isStillChosen(on day: LocalDate) -> Bool { last(on: day)?.body.taken != nil }

    /// The newest that is about one of these days.
    func newest(about days: some Sequence<LocalDate>) -> PlanUse? {
        standing.last { use in days.contains { use.days[$0] != nil } }
    }
}
