import Core
import Foundation
import Store

/// Everything that the user can do with a suggestion from Claude, on the phone.
///
/// Nothing is used without a tap. What is used becomes the user's own choice for each of its days, and from then on all
/// rules look at it as at any other plan, every morning and on the watch. Claude is never asked about it, and nothing in
/// a suggestion can change a limit.
public struct SuggestionFlow: Sendable {
    private let store: Store
    private let file: LocalStateFile
    private let zone: TimeZone
    private let check: any SuggestionCheck
    /// For one suggestion, and only until the app is closed.
    private var leftOut: (id: RecordID, days: Set<LocalDate>)?

    public init(
        _ store: Store, _ file: LocalStateFile, in zone: TimeZone, check: any SuggestionCheck = NoCheckYet()
    ) {
        (self.store, self.file, self.zone, self.check) = (store, file, zone, check)
    }

    /// What waits, for the row on Today and for its page. `nil` if nothing does, or if the app has no plan yet. Also as
    /// long as the user hasn't said yes to all that goes to their server now: the answer would never get there.
    ///
    /// Call it again after everything that changes the day, and after `leaveOut` and `take`: the words hold only for
    /// exactly the days that are taken.
    public func look(_ known: Known) throws -> Suggestion? { try store.read { try look($0, known) } }

    private func look(_ reader: Reader, _ known: Known) throws -> Suggestion? {
        guard known.sent == nil, known.hasPlan, try reader.server()?.asksForMore != true,
            let proposal = try reader.proposal(on: Day(known.today))?.body
        else { return nil }
        let leftOut = leftOut?.id == proposal.proposalID ? leftOut?.days ?? [] : []
        let suggestion = try Suggestion(proposal, known, leftOut: leftOut, check: check, reader)
        // All of it is in the plan by itself by now.
        return suggestion.changes.isEmpty ? nil : suggestion
    }

    /// The day keeps what it has. So do the other days of a move.
    public mutating func leaveOut(_ day: LocalDate, of shown: Suggestion) {
        set(day, of: shown) { $0.formUnion($1) }
    }

    /// Takes a day again that was left out.
    public mutating func take(_ day: LocalDate, of shown: Suggestion) {
        set(day, of: shown) { $0.subtract($1) }
    }

    private mutating func set(
        _ day: LocalDate, of shown: Suggestion, _ change: (inout Set<LocalDate>, [LocalDate]) -> Void
    ) {
        guard let one = shown.days.first(where: { $0.day == day }), one.canBeLeftOut else { return }
        var days = leftOut?.id == shown.id ? leftOut?.days ?? [] : []
        change(&days, [day] + one.goesWith)
        leftOut = (shown.id, days)
    }

    public enum Outcome: Hashable, Sendable {
        /// It is in the plan. Read the day again.
        case used
        /// Something is different from what was on the screen, so nothing was used. This is how it is now.
        case changed(Suggestion?)
    }

    /// "Use it". All of it is saved, or nothing is. Throws if it didn't reach the disk, and then nothing has changed.
    ///
    /// The words are asked for once more, with everything that is known by now. If anything is different from what the
    /// user looked at, nothing is used.
    ///
    /// - Parameter shown: What was on the screen at the tap.
    public func use(_ shown: Suggestion, now: Date) throws -> Outcome {
        var outcome = Outcome.used
        try store.write(now: now) { writer in
            let known = try known(writer.reader, now)
            let suggestion = try look(writer.reader, known)
            guard let suggestion, suggestion == shown, suggestion.canUse else {
                outcome = .changed(suggestion)
                return
            }
            // The week as it stands now is what the other days are held to.
            let pick = known.decide()
            try writer.keep(pick, known)
            let use = UUID().uuidString.lowercased()
            let today = Day(known.today)
            try writer.choose(
                suggestion.days.filter { $0.state == .taken }.map { day in
                    let was = day.before?.first
                    return try UserOverride(
                        on: day.day,
                        .init(
                            workouts: day.workouts, told: Set(day.word!.reasons.compactMap(\.rule?.rawValue))),
                        insteadOf: Core::Choice(was?.kind ?? .rest, isLight: was?.isLight ?? false), use: use,
                        suggestion.id)
                }, on: today)
            try writer.answer(
                suggestion.id,
                ProposalAnswer(
                    answeredOn: today, answer: .used, days: suggestion.days.compactMap(\.result)))
            let after = try self.known(writer.reader, now)
            try writer.keep(after.decide(), after)
        }
        return outcome
    }

    /// "Not now". It doesn't come back. Returns `false` if it was gone already, or if another one waits by now.
    public func notNow(_ shown: Suggestion, now: Date) throws -> Bool {
        guard let today = LocalMoment(now, in: zone)?.day else { return false }
        var isPutAway = false
        try store.write(now: now) { writer in
            guard try writer.reader.proposal(on: Day(today))?.body.proposalID == shown.id else { return }
            try writer.answer(shown.id, ProposalAnswer(answeredOn: Day(today), answer: .notNow))
            isPutAway = true
        }
        return isPutAway
    }

    /// Deletes a suggestion that nobody answered for 7 days. Call it once a day. It isn't shown before that either.
    public func forgetOld(now: Date) throws {
        guard let today = LocalMoment(now, in: zone)?.day else { return }
        try store.write(now: now) { try $0.forgetOldProposal(today: Day(today)) }
    }

    // MARK: After "Use it"

    /// The last one that was used, as long as one of its days isn't over.
    public func lastUsed(_ known: Known) throws -> UsedSuggestion? {
        guard let use = known.uses.standing.last, use.days.keys.contains(where: { $0 >= known.today }) else {
            return nil
        }
        return try store.read { reader in
            UsedSuggestion(
                id: use.id, days: use.days.keys.sorted(), was: use.was,
                canUndo: try canUndo(use, reader, known))
        }
    }

    private func canUndo(_ use: PlanUse, _ reader: Reader, _ known: Known) throws -> Bool {
        guard known.sent == nil, known.uses.standing.last?.id == use.id,
            use.days.keys.allSatisfy({ $0 >= known.today }), try reader.liveLift() == nil
        else { return false }
        let changed = try reader.lastChange(of: [
            .userOverride, .handMove, .goal, .config, .profile, .availability,
        ])
        if let changed, changed > use.at { return false }
        let at = use.at.date
        let lifts = try reader.lifts(days: Day(known.today.adding(days: -1))...Day(known.today))
        // A walk to the shops isn't part of any plan.
        return !known.workouts.contains { $0.body.startedAt.date >= at && $0.body.type != "walk" }
            && !known.history.runs.contains { $0.start >= at } && !lifts.contains { $0.startedAt.date >= at }
    }

    /// Puts back exactly what stood before. Returns `false` if something was done or changed since: then nothing has
    /// changed, and it can't be taken back any more. The suggestion doesn't come back.
    public func undo(_ used: UsedSuggestion, now: Date) throws -> Bool {
        var isUndone = false
        try store.write(now: now) { writer in
            let known = try known(writer.reader, now)
            guard let use = known.uses.standing.last, use.id == used.id,
                try canUndo(use, writer.reader, known)
            else { return }
            try writer.choose([UserOverride(undoing: use.id, on: known.today)], on: Day(known.today))
            let after = try self.known(writer.reader, now)
            try writer.keep(after.decide(), after)
            isUndone = true
        }
        return isUndone
    }

    private func known(_ reader: Reader, _ now: Date) throws -> Known {
        try Known(reader, health: file.state.health, now: now, in: zone)
    }
}

extension Suggestion.Day {
    /// What Claude is told about it later. The reason only as the group that it is from, and the server says that only
    /// if the user shares the group.
    fileprivate var result: ProposalAnswer.DayResult? {
        let result: ProposalAnswer.DayResult.Result? =
            switch (state, word) {
            case (.same, _): nil
            case (.leftOut, _): .changedByHand
            case (.cannot, _): .notPossible
            case (.taken, .madeSmaller): .madeSmaller
            case (.taken, .fitsBut): .fitsBut
            case (.taken, _): .fits
            }
        let groups = word?.reasons.compactMap(\.group) ?? []
        // With reasons from several groups, the one that is the most private.
        let group = [ClaudeGroup.painAndIllness, .weightAndFood, .sleepAndHeart].first(where: groups.contains)
        return result.map {
            .init(day: Day(day), result: $0, group: group.flatMap { .init(rawValue: $0.rawValue) })
        }
    }
}
