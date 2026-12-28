import Core
import Foundation
import Store

// MARK: Opening one

/// The answers given when a sore spot was opened that have no column of their own.
struct Opening: Codable {
    var tissueAnswer = TissueAnswer.notSure
    /// The day of a sudden strain.
    var strainedOn: LocalDate?
    var isShortStrip = false
    var waitsUntilPainFree = false
    /// Every sign the user was asked about. One that isn't in the issue's signs was a no.
    var asked: [PainSign] = []
    var before = RunningBefore()

    static func read(_ json: JSON) throws -> Opening {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Self.self, from: Data(json.text.utf8))
    }

    func json() throws -> JSON {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try JSON(parsing: encoder.encode(self))
    }
}

/// A sore spot while the user describes it. `questions` says what to ask next.
public struct SpotDraft: Hashable, Sendable {
    public enum Question: Hashable, Sendable {
        case side, isNew
        /// "Any of these?"
        case signs
        /// The bone questions, one by one.
        case bone(PainSign)
        case tissue, shortStrip, suddenly
        case howLong, trend, usualDuring, usualMorning
    }

    public var area: BodyArea { didSet { if area != oldValue { self = SpotDraft(area: area) } } }
    public var side: BodySide?
    public var isNew: Bool?
    /// `nil` until "Any of these?" is answered. Empty is "None".
    public var signs: Set<PainSign>?
    public var bone: [PainSign: Bool] = [:]
    public var tissueAnswer: TissueAnswer?
    public var isShortStrip: Bool?
    public var cameSuddenly: Bool?
    public var days: Int?
    public var trend: Core::PainIssue.Trend?
    public var usualDuring: Int?
    public var usualMorning: Int?
    public var waitsUntilPainFree = false

    public init(area: BodyArea) { self.area = area }

    var allSigns: Set<PainSign> { (signs ?? []).union(bone.filter(\.value).keys) }

    /// What to show: every question up to and including the first one without an answer. A stop sign
    /// ends them.
    public var questions: [Question] { shown.questions }
    public var isComplete: Bool { shown.isComplete }

    private var shown: (questions: [Question], isComplete: Bool) {
        var shown: [Question] = []
        for (question, isAnswered) in all {
            shown.append(question)
            if !isAnswered { return (shown, false) }
            let signs: Set<PainSign> =
                switch question {
                case .signs: self.signs ?? []
                case .bone(let sign) where bone[sign] == true: [sign]
                default: []
                }
            if signs.contains(where: { $0.leads(to: area) == .stop }) { break }
        }
        return (shown, true)
    }

    private var all: [(question: Question, isAnswered: Bool)] {
        var all: [(question: Question, isAnswered: Bool)] = []
        if area.hasSides { all.append((.side, side != nil)) }
        all += [(.isNew, isNew != nil), (.signs, signs != nil)]
        all += area.boneQuestions(walkingHurts: bone[.walkingHurts] == true).map {
            (.bone($0), bone[$0] != nil)
        }
        if area.hasTissueQuestion { all.append((.tissue, tissueAnswer != nil)) }
        if area == .shin, tissueAnswer == .yes { all.append((.shortStrip, isShortStrip != nil)) }
        if isMuscle, isNew == true { all.append((.suddenly, cameSuddenly != nil)) }
        if isNew == false {
            all += [
                (.howLong, days != nil), (.trend, trend != nil), (.usualDuring, usualDuring != nil),
                (.usualMorning, usualMorning != nil),
            ]
        }
        return all
    }

    private var isMuscle: Bool {
        switch area {
        case .frontOfThigh, .backOfThigh, .calf: true
        case .shin: tissueAnswer == .fleshy
        case .groin: tissueAnswer == .yes
        default: false
        }
    }
}

extension Known {
    /// A calf that can be a blood clot. No training of any kind until someone has looked at it.
    public var hasPossibleClot: Bool { spots.contains(where: \.status.isPossibleClot) }
}

extension BodyArea {
    public var hasSides: Bool { self != .lowerBack && self != .upperBack }

    /// Whether one more question picks the limits.
    public var hasTissueQuestion: Bool { [.shin, .foot, .knee, .hip, .groin].contains(self) }

    /// The four bone questions where they matter most, and elsewhere only the first.
    /// Hopping isn't asked about if walking hurts already.
    public func boneQuestions(walkingHurts: Bool) -> [PainSign] {
        guard isBoneArea else { return [.oneSpotOnBone] }
        return [.oneSpotOnBone, .painAtRest, .walkingHurts] + (walkingHurts ? [] : [.sharpHop])
    }

    /// The choices under "Any of these?", in groups. All of them are asked, because leaving one out
    /// would read as "no". An arm isn't asked about walking.
    ///
    /// - Parameter isCheckIn: Bone areas repeat the bone questions in every check-in.
    public func signGroups(isCheckIn: Bool) -> [SignGroup] {
        guard affectsRunning else {
            return [
                .init(.swelling, [.swelling, .bigSwelling]), .init(.sudden, [.gaveWay, .pop, .numbness]),
            ]
        }
        let swelling: [PainSign] =
            self == .calf ? [.clotSigns, .swelling, .bigSwelling] : [.swelling, .bigSwelling, .clotSigns]
        let groups: [SignGroup] = [
            .init(.limping, [.limpRunning, .limpWalking, .cantBearWeight]), .init(.swelling, swelling),
            .init(.walkingOrHopping, isBoneArea ? [.dullHop] : [.walkingHurts, .dullHop]),
            .init(.sudden, [.gaveWay, .pop, .numbness]),
        ]
        if isCheckIn, isBoneArea { return [.init(.bone, boneQuestions(walkingHurts: false))] + groups }
        return self == .calf ? [groups[1], groups[0]] + groups[2...] : groups
    }
}

public struct SignGroup: Hashable, Sendable {
    public enum Name: Hashable, Sendable { case bone, limping, swelling, walkingOrHopping, sudden }
    public let name: Name
    public let signs: [PainSign]

    init(_ name: Name, _ signs: [PainSign]) {
        self.name = name
        self.signs = signs
    }
}

// MARK: Checking in

/// A check-in to fill in or to change.
public struct CheckInAsk: Hashable, Identifiable, Sendable {
    public let moment: PainCheck.Occasion
    /// After a session, the day of the session, also when it is past midnight now.
    public let day: LocalDate
    /// The session "worst pain during" is about. In the morning it isn't asked without one.
    public let session: Saved<Store::Workout>?
    public let asksDuring: Bool
    public let asksThisMorning: Bool
    /// What was saved before. The user has to see it, because only what they were shown changes.
    public let shown: Saved<PainCheck>?

    package init(
        moment: PainCheck.Occasion, day: LocalDate, session: Saved<Store::Workout>?, asksDuring: Bool,
        asksThisMorning: Bool,
        shown: Saved<PainCheck>?
    ) {
        self.moment = moment
        self.day = day
        self.session = session
        self.asksDuring = asksDuring
        self.asksThisMorning = asksThisMorning
        self.shown = shown
    }

    public var id: Self { self }
}

public struct CheckInAnswers: Hashable, Sendable {
    public var during: Int?
    public var thisMorning: Int?
    /// `nil` until "Any of these?" is answered. Empty is "None".
    public var signs: Set<PainSign>?

    public init(_ shown: PainCheck? = nil) {
        during = shown?.during?.value
        thisMorning = shown?.thisMorning?.value
        signs = shown?.signs.map { signs in
            Set(signs.on.compactMap(PainSign.init)).subtracting([.severePain])
        }
    }

    // One screen at a time doesn't show every sign next to its switch. There, a sign goes only when the user
    // takes back that one. Otherwise a stop could go without anyone having said so.

    /// "None" to "Any of these?". What was said before stays.
    public mutating func sayNothingNew() { signs = signs ?? [] }
    public mutating func say(_ sign: PainSign) { signs = (signs ?? []).union([sign]) }
    public mutating func takeBack(_ sign: PainSign) { signs?.remove(sign) }

    public func isComplete(for ask: CheckInAsk) -> Bool {
        signs != nil && (during != nil || !ask.asksDuring) && (thisMorning != nil || !ask.asksThisMorning)
    }
}

extension Known.Spot {
    /// The check-ins that make sense now. The first is the one to open with.
    public func asks(_ known: Known, now: Date) -> [CheckInAsk] {
        let area = record.issue.area
        let sessions = known.workouts.filter {
            $0.body.loadsBody && (area.affectsRunning || $0.body.type == "lift")
                && $0.body.day.date >= record.issue.openedOn
        }
        let checked = Set(checks.compactMap(\.body.workoutUUID))
        let morning = checks.last { $0.body.moment == .morning && $0.body.day.date == known.today }

        var asks: [CheckInAsk] = []
        let last = sessions.last
        // Someone who trains late checks in after midnight.
        let isRecent = last.map {
            $0.body.day.date == known.today || now.timeIntervalSince($0.body.endedAt.date) < 6 * 3_600
        }
        if let last, isRecent == true, !checked.contains(last.id) {
            asks.append(
                CheckInAsk(
                    moment: .afterSession, day: last.body.day.date, session: last, asksDuring: true,
                    asksThisMorning: morning == nil && last.body.day.date == known.today, shown: nil))
        }
        if morning == nil {
            let lastCheck = checks.compactMap { $0.body.lastAnswer }.max()
            let since = sessions.last {
                $0.body.day.date < known.today && !checked.contains($0.id)
                    && $0.body.endedAt > lastCheck ?? $0.body.startedAt
            }
            asks.append(
                CheckInAsk(
                    moment: .morning, day: known.today, session: since, asksDuring: since != nil,
                    asksThisMorning: true, shown: nil))
        }
        if !asks.contains(where: { $0.moment == .afterSession }) {
            asks.append(askOfNewSession(known))
        }
        return asks
    }

    /// The check-ins for something that hurts right now. During a run or a lift it can only be about that
    /// one.
    ///
    /// - Parameter runStarted: `LocalState.runStarted`.
    public func asks(
        _ known: Known, runStarted: Date?, isLifting: Bool = false, now: Date
    ) -> [CheckInAsk] {
        isLifting || known.isOutOnRun(since: runStarted, now: now)
            ? [askOfNewSession(known)] : asks(known, now: now)
    }

    /// About a workout that Health doesn't have yet.
    private func askOfNewSession(_ known: Known) -> CheckInAsk {
        let hasMorning = checks.contains {
            $0.body.moment == .morning && $0.body.day.date == known.today
        }
        return CheckInAsk(
            moment: .afterSession, day: known.today, session: nil, asksDuring: true,
            asksThisMorning: !hasMorning, shown: nil)
    }

    /// To correct a check-in. On the day itself and the next, because later on a mis-tap and a sore spot
    /// that feels fine again look the same.
    public func change(_ check: Saved<PainCheck>, _ known: Known) -> CheckInAsk? {
        guard known.canCorrect(check.body.day.date) else { return nil }
        let isMorning = check.body.moment == .morning
        return CheckInAsk(
            moment: check.body.moment, day: check.body.day.date,
            session: known.workouts.first { $0.id == check.body.workoutUUID },
            asksDuring: !isMorning || check.body.during != nil,
            asksThisMorning: isMorning || check.body.thisMorning != nil, shown: check)
    }

    /// The signs that are on, for a visit to look at.
    public var openSigns: Set<PainSign> {
        checks.reduce(into: Set(issue.body.signs.on.compactMap(PainSign.init))) {
            $0.formUnion(($1.body.signs ?? [:]).on.compactMap(PainSign.init))
        }.union(status.stopSigns)
    }
}

extension Known {
    /// The first sore spot that wants to know how today's workout went or, with none since, how it is.
    ///
    /// The workout itself may be only on the phone yet, so the day in the log says that there was one.
    public func spotToAskAbout(now: Date) -> (spot: Spot, ask: CheckInAsk)? {
        let done = log[today]
        for spot in spots where spot.status.state != .resolved {
            let asks = spot.asks(self, now: now)
            let isAbout = done.map { $0.lifts > 0 || $0.runs > 0 && spot.status.area.affectsRunning } ?? false
            let isChecked = spot.checks.contains {
                $0.body.moment == .afterSession && $0.body.day.date == today
            }
            if isAbout, !isChecked, let ask = asks.first(where: { $0.moment == .afterSession }) {
                return (spot, ask)
            }
            if spot.status.needsCheckIn, spot.status.state != .stop { return (spot, asks[0]) }
        }
        return nil
    }

    /// Whether something said about this day can still be called a mistake.
    public func canCorrect(_ day: LocalDate) -> Bool { today.days(since: day) <= 1 }
}

extension PainCheck {
    fileprivate var lastAnswer: Moment? { [during?.at, thisMorning?.at].compactMap(\.self).max() }
}

extension Writer {
    /// Saves a check-in, new or corrected. Every screen that asks about pain, on the phone and the watch,
    /// saves it here.
    ///
    /// Pain at the stop limit is saved together with the sign `severe_pain`, with the same time. For the
    /// number the later answer wins, so without the sign a lower answer on the other device would hide
    /// the stop. Correcting the number takes the sign back too.
    @discardableResult
    public func saveCheckIn(
        _ answers: CheckInAnswers, to ask: CheckInAsk, issue: RecordID, config: Core::Config, today: LocalDate
    ) throws -> RecordID {
        try savePainCheck(
            issue: issue, day: Day(ask.day), moment: ask.moment,
            workout: ask.moment == .afterSession ? ask.session?.id : nil,
            during: ask.asksDuring ? answers.during : nil,
            thisMorning: ask.asksThisMorning ? answers.thisMorning : nil,
            signs: answers.signs.map { signs in
                Self.names(signs, pain: [answers.during, answers.thisMorning], config)
            }, shown: ask.shown, today: Day(today))
    }

    private static func names(_ signs: Set<PainSign>, pain: [Int?], _ config: Core::Config) -> Set<String> {
        let isSevere = pain.contains { $0 ?? 0 >= config.pain.severe }
        return Set(signs.subtracting([.severePain]).union(isSevere ? [.severePain] : []).map(\.rawValue))
    }

    /// Saves what someone qualified said, or a correction of it.
    ///
    /// An end date on or before the visit is a typing mistake, so it is refused.
    @discardableResult
    public func saveVisit(_ visit: Store::Visit, correcting old: Saved<Store::Visit>? = nil) throws
        -> RecordID
    {
        for end in [visit.noRunUntil, visit.limitsUntil].compactMap(\.self) where end <= visit.date {
            throw StoreError.refused("the end date has to be after the visit")
        }
        var visit = visit
        visit.replacesID = old?.id
        return try save(visit)
    }

    /// Opens the sore spot that `draft` describes.
    @discardableResult
    public func openSpot(_ draft: SpotDraft, _ known: Known) throws -> RecordID {
        let today = known.today
        var issue = Core::PainIssue(
            id: "", area: draft.area, side: draft.side, openedOn: today,
            // Storage gives them their time and device.
            signs: Dictionary(
                uniqueKeysWithValues: draft.allSigns.map { ($0, [Report(at: .now, deviceID: "")]) }),
            tissueAnswer: draft.tissueAnswer ?? .notSure,
            strainedOn: draft.cameSuddenly == true ? today : nil,
            before: known.log.runningBefore(today, config: known.config.training),
            isShortStrip: draft.isShortStrip == true, waitsUntilPainFree: draft.waitsUntilPainFree)
        // After a stop sign these weren't asked.
        if draft.isNew == false, let days = draft.days, let trend = draft.trend,
            let during = draft.usualDuring, let morning = draft.usualMorning
        {
            issue.alreadyHad = .init(
                since: today.adding(days: -days), trend: trend, usualDuring: during, usualMorning: morning)
        }
        // The watch can only say that something new is sore. This is what it was about.
        let reported = try reader.answer(to: Answer.newSoreSpot, on: Day(today))?.body
        if reported?.value == .bool(true) {
            try answer(Answer.newSoreSpot, .bool(false), on: today)
        }
        return try open(
            issue, isNew: draft.isNew != false,
            asked: draft.area.signGroups(isCheckIn: false).flatMap(\.signs) + draft.bone.keys.sorted(),
            log: known.log, config: known.config)
    }

    /// Saves a sore spot as the rules see it, with what `asked` holds for the record.
    @discardableResult
    package func open(
        _ issue: Core::PainIssue, isNew: Bool, asked: [PainSign], log: DayLog, config: Core::Config
    ) throws -> RecordID {
        let opening = Opening(
            tissueAnswer: issue.tissueAnswer, strainedOn: issue.strainedOn, isShortStrip: issue.isShortStrip,
            waitsUntilPainFree: issue.waitsUntilPainFree, asked: asked, before: issue.before)
        let had = issue.alreadyHad
        let limits = PainRecord(issue: issue).status(on: issue.openedOn, log: log, config: config).tissue
        return try openIssue(
            Store::PainIssue(
                area: issue.area.rawValue, side: issue.side.flatMap { .init(rawValue: $0.rawValue) },
                tissue: .init(rawValue: limits.rawValue)!, openedOn: Day(issue.openedOn),
                openedAs: isNew ? .new : .alreadyHad, hadSince: had.map { Day($0.since) },
                trend: had.flatMap { .init(rawValue: $0.trend.rawValue) }, usualDuring: had?.usualDuring,
                usualMorning: had?.usualMorning, opening: try opening.json(),
                holdWeekKm: issue.before.twoWeekAverageKm, holdLongestKm: issue.before.longestKm),
            signs: Self.names(Set(issue.signs.keys), pain: [had?.usualDuring, had?.usualMorning], config))
    }

    /// A check-in after a workout that wasn't in Health yet gets it now, if there is only one it can be.
    ///
    /// It can't be one that began after the answer, or a run for a sore spot in the arm. And of several
    /// answers about one workout the last one counts, so they share it only if all of them came before its
    /// end. Otherwise one may be about another workout, which Health doesn't have yet.
    func linkCheckIns(today: Day) throws {
        for issue in try reader.issues() where issue.body.closedOn == nil {
            let checks = try reader.painChecks(issue: issue.id)
            func answered(_ check: Saved<PainCheck>) -> Moment { check.body.lastAnswer ?? check.editedAt }
            var answers: [RecordID: [Moment]] = [:]
            for check in checks {
                guard let workout = check.body.workoutUUID else { continue }
                answers[workout, default: []].append(answered(check))
            }
            let affectsRunning = BodyArea(rawValue: issue.body.area)?.affectsRunning ?? true
            for check in checks where check.body.moment == .afterSession && check.body.workoutUUID == nil {
                let day = check.body.day
                let time = answered(check)
                let sessions = try reader.all(Store::Workout.self, days: day...day).filter { session in
                    let others = answers[session.id] ?? []
                    return session.body.counts && session.body.loadsBody
                        && (affectsRunning || session.body.type == "lift") && session.body.startedAt <= time
                        && (others.isEmpty || (others + [time]).allSatisfy { $0 <= session.body.endedAt })
                }
                guard sessions.count == 1 else { continue }
                answers[sessions[0].id, default: []].append(time)
                try savePainCheck(
                    issue: issue.id, day: day, moment: .afterSession, workout: sessions[0].id, signs: nil,
                    shown: check, today: today)
            }
        }
    }
}

// MARK: States

extension Store {
    /// Works out the state of every sore spot from what is known now, and saves what changed. Call it
    /// after every change, when workouts came in, and on a new day. Returns what is known.
    @discardableResult
    public func refresh(
        health: HealthImport.Progress, now: Date, in timeZone: TimeZone, sent: SentDay? = nil
    ) throws -> Known {
        let (known, isCurrent) = try read { reader in
            let known = try Known(reader, health: health, now: now, in: timeZone, sent: sent)
            let isCurrent = try known.spots.allSatisfy { spot in
                try reader.painStates(issue: spot.id) == spot.changes(known)
            }
            return (known, try isCurrent && reader.painStatesDue().isEmpty)
        }
        guard !isCurrent else { return known }
        try write(now: now) { writer in
            let known = try Known(writer.reader, health: health, now: now, in: timeZone, sent: sent)
            try writer.markPainStatesDue()
            let spots = Dictionary(uniqueKeysWithValues: known.spots.map { ($0.id, $0) })
            // One that isn't here yet stays due.
            let here = Set(try writer.reader.issues().map(\.id))
            for due in try writer.reader.painStatesDue() where here.contains(due.issueID) {
                // Without a spot it was closed as a mistake, and then it has no state.
                try writer.savePainStates(try spots[due.issueID]?.changes(known) ?? [], due: due)
            }
        }
        // A new state raises the input counter, and a pick is offered only with the present one.
        return try read { try Known($0, health: health, now: now, in: timeZone, sent: sent) }
    }
}

extension Store {
    /// What would be known after a change, which isn't saved.
    public func preview(
        health: HealthImport.Progress, now: Date, in timeZone: TimeZone, sent: SentDay? = nil,
        _ change: (Writer) throws -> Void
    ) throws -> Known {
        struct Undo: Error {}
        var known: Known?
        do {
            try write(now: now) { writer in
                try change(writer)
                known = try Known(writer.reader, health: health, now: now, in: timeZone, sent: sent)
                throw Undo()
            }
        } catch is Undo {}
        return known!
    }
}

extension Known.Spot {
    fileprivate func changes(_ known: Known) throws -> [PainStateChange] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try record.changes(through: known.today, log: known.log, config: known.config).map { change in
            PainStateChange(
                fromDay: Day(change.day), state: .init(rawValue: change.state.rawValue)!,
                rule: String(decoding: try encoder.encode(change.cause), as: UTF8.self),
                engineVersion: String(engineVersion))
        }
    }
}
