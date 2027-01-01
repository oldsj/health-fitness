import Core

/// What a device says about a lift that is no event of it: which starts are one lift, and whether two logs are one set.
///
/// Each is the value of an `Answer`, for the reason in `PlateLooks`: a version from before this refuses an event that it
/// doesn't know, and passes on such an answer. Both devices may say the same, any number of times. Nothing is copied or
/// taken back for it. `LiftSession` reads all events of all starts, and comes to another lift.
struct LiftFacts {
    /// Whether two logs are one set.
    struct SetAnswer {
        let lift: RecordID
        let logs: Set<RecordID>
        let isOne: Bool
        /// Worked out from the times. What the user says counts more.
        let isByClock: Bool

        init(lift: RecordID, logs: Set<RecordID>, isOne: Bool, isByClock: Bool) {
            (self.lift, self.logs, self.isOne, self.isByClock) = (lift, logs, isOne, isByClock)
        }

        fileprivate init?(json: JSON) {
            guard case .object(let fields) = json, let lift = fields["lift"].flatMap(RecordID.init(json:)),
                let logs = fields["logs"].flatMap([RecordID].init(json:)), Set(logs).count == 2,
                case .bool(let isOne)? = fields["is_one"]
            else { return nil }
            self.init(
                lift: lift, logs: Set(logs), isOne: isOne, isByClock: fields["by_clock"] == .bool(true))
        }

        var json: JSON {
            .fields([
                "lift": lift.json, "logs": logs.sorted { $0.text < $1.text }.json, "is_one": .bool(isOne),
                "by_clock": isByClock ? .bool(true) : nil,
            ])
        }
    }

    private let same: [Set<RecordID>]
    /// The one that counts most is the last.
    let sets: [SetAnswer]

    init(_ answers: [Saved<Answer>]) {
        let answers = answers.sorted { Saved.isLater($1, $0) }
        same = answers.filter { $0.body.question == Answer.sameLift }.compactMap {
            [RecordID](json: $0.body.value).map(Set.init)
        }
        let sets = answers.filter { $0.body.question == Answer.sameSet }.compactMap {
            SetAnswer(json: $0.body.value)
        }
        self.sets = sets.filter(\.isByClock) + sets.filter { !$0.isByClock }
    }

    /// Every start of the lift that has this one, also one that isn't here yet.
    func starts(of lift: RecordID) -> Set<RecordID> {
        var starts: Set = [lift]
        var count = 0
        while count < starts.count {
            count = starts.count
            for lifts in same where !lifts.isDisjoint(with: starts) { starts.formUnion(lifts) }
        }
        return starts
    }

    /// The starts of each lift that has more than one.
    var joined: Set<Set<RecordID>> { Set(same.compactMap { $0.first.map(starts) }) }

    func sets(in starts: Set<RecordID>) -> [SetAnswer] { sets.filter { starts.contains($0.lift) } }

    /// The lifts whose rows an answer changes.
    static func lifts(changedBy answer: Answer) -> [RecordID] {
        switch answer.question {
        case Answer.sameLift: [RecordID](json: answer.value) ?? []
        case Answer.sameSet: SetAnswer(json: answer.value).map { [$0.lift] } ?? []
        default: []
        }
    }
}

/// Which logs of a lift are one set, by the set that each was logged for and by what was said of them.
///
/// A device that knows of a set never logs it again. So two logs of one set are from two devices that hadn't heard of each
/// other yet. They count as one, and unless somebody said so, that is asked about. And two sets that one device logged are
/// always two.
struct CountedLogs {
    typealias Log = LiftSession.Log

    /// The logs of each set.
    private(set) var logs: [RecordID: [Log]] = [:]
    /// Those that are no set that is there, by time. They still need a place.
    private(set) var others: [[Log]] = []
    private(set) var unsure: [LiftSession.Unsure] = []

    /// - Parameter rows: The sets in their order, each time those that come after each other in one exercise.
    init(_ all: [Log], _ answers: [LiftFacts.SetAnswer], rows: [[RecordID]]) {
        var isOne: [Set<RecordID>: Bool] = [:]
        for answer in answers { isOne[answer.logs] = answer.isOne }
        func share(_ a: [Log], _ b: [Log], _ isSame: (Log, Log) -> Bool) -> Bool {
            a.contains { a in b.contains { isSame(a, $0) } }
        }

        var groups = all.map { [$0] }
        for answer in answers.reversed() where isOne[answer.logs] == true {
            let found = groups.indices.filter { groups[$0].contains { answer.logs.contains($0.id) } }
            guard found.count == 2, !share(groups[found[0]], groups[found[1]], { $0.device == $1.device })
            else { continue }
            groups[found[0]] += groups.remove(at: found[1])
        }

        // Logged for two sets, it is the first: the other device had heard of it, and was tapped as well once it showed the
        // next. But if the first has another log, this is the later one, and the other device still showed the one before.
        // What that device logged for the later one afterwards is then the next.
        var (place, next): ([RecordID: Int], [RecordID: RecordID]) = ([:], [:])
        for (index, set) in rows.joined().enumerated() { place[set] = index }
        for row in rows { for (set, following) in zip(row, row.dropFirst()) { next[set] = following } }
        let inOrder = groups.map { group in
            let sets = Set(group.map(\.set)).sorted { place[$0] ?? 0 < place[$1] ?? 0 }
            let ids = Set(group.map(\.id))
            let free = sets.first { set in !all.contains { $0.set == set && !ids.contains($0.id) } }
            let set = free ?? sets.last
            return (
                set: set, place: set.flatMap { place[$0] } ?? 0, count: sets.count,
                logs: group.sorted(by: Log.isEarlier)
            )
        }.sorted {
            guard ($0.place, -$0.count) == ($1.place, -$1.count) else {
                return ($0.place, -$0.count) < ($1.place, -$1.count)
            }
            return Log.isEarlier($0.logs[0], $1.logs[0])
        }
        for (first, _, _, group) in inOrder {
            var set = first
            while let here = set, let one = logs[here],
                share(one, group, { $0.device == $1.device && $0.set != $1.set })
            {
                set = next[here]
            }
            guard let set else {
                others.append(group)
                continue
            }
            let one = logs[set] ?? []
            let pairs = one.flatMap { log in group.map { (log, $0) } }
            let known = pairs.compactMap { isOne[[$0.id, $1.id]] }
            if known.contains(false) {
                others.append(group)
                continue
            }
            if known.isEmpty, let (first, second) = pairs.first(where: { $0.device != $1.device }) {
                unsure.append(LiftSession.Unsure(first: first, second: second))
            }
            logs[set] = one + group
        }
        others.sort { Log.isEarlier($0[0], $1[0]) }
    }
}

extension Reader {
    func liftFacts() throws -> LiftFacts { LiftFacts(try liftAnswers()) }

    func liftAnswers() throws -> [Saved<Answer>] {
        try fetch(Answer.self, where: "question IN (?, ?)", [Answer.sameLift, Answer.sameSet])
    }
}

extension Record {
    /// The lift that it is an event of, or that it says something about.
    public var lift: RecordID? {
        guard let body, case .object(let fields) = body else { return nil }
        switch kind {
        case .liftEvent: return fields["session_id"].flatMap(RecordID.init(json:))
        case .answer: return (try? Answer.read(body)).flatMap { LiftFacts.lifts(changedBy: $0).first }
        default: return nil
        }
    }
}

extension Writer {
    /// Says that these are one lift, started on two devices that hadn't heard of each other.
    public func join(_ lifts: [LiftSession]) throws {
        guard let day = lifts.first?.start.day else { return }
        let ids = Set(lifts.flatMap(\.starts).map(\.id)).sorted { $0.text < $1.text }
        try put(Answer(day: day, question: Answer.sameLift, value: ids.json), id: .new())
        try settleLifts()
    }

    /// For one that isn't `Reader.isUpToDate`.
    public func workOutAgain(_ lift: LiftSession) throws {
        unsettled.lifts.insert(lift.id)
        try settleLifts()
    }

    /// Says whether two logs are one set. The other way round is another answer, and the later one counts.
    ///
    /// - Parameter isByClock: The user wasn't asked. If they are, their answer counts.
    @discardableResult
    public func settle(
        _ first: LiftSession.Log, _ second: LiftSession.Log, areOne: Bool, isByClock: Bool = false,
        in lift: LiftSession
    ) throws -> LiftSession {
        let answer = LiftFacts.SetAnswer(
            lift: lift.id, logs: [first.id, second.id], isOne: areOne, isByClock: isByClock)
        // Later than what was said before, whatever the clocks of the two devices say.
        try put(
            Answer(day: lift.start.day, question: Answer.sameSet, value: answer.json), id: .new(),
            laterThan: reader.liftAnswers().map(\.editedAt))
        try settleLifts()
        return try find(lift.id, orDiscarded: true)
    }
}
