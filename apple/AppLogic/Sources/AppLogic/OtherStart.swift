import Core
import Foundation
import Store

// A run or a lift that isn't today's pick, started with one tap on the watch.

/// One of them, as the screen says it.
public struct OtherStart: Equatable, Sendable {
    /// From the lists of Change today. With a `note`, the rules advise against it.
    public let option: Option
    /// What today is once it is chosen.
    public let onScreen: PickOnScreen
    /// The user's own workout, for a lift.
    public let lift: LiftToday?
    /// A sore spot to mind on a run, or that it's the first day back.
    public let toMind: String?
    /// What to watch for in the body.
    public let safety: [String]
}

/// The run and the lift that can start beside today's pick.
public struct OtherStarts: Equatable, Sendable {
    public var run: OtherStart?
    public var lift: OtherStart?
    /// Why one of them isn't there, a sentence each.
    public var whyNot: [String] = []
    /// The week has lifts, but there are no workouts in this app yet.
    public var needsWorkouts = false

    public init() {}
}

extension Store {
    /// What can start beside today's pick: a run, a lift, or both on a day of rest and once today is done.
    ///
    /// One tap starts it, so it has to pass twice: it is in the lists of Change today, and `OwnWorkouts` would let it
    /// start too. That one also holds back someone who is sick, and a sore spot that is getting worse.
    ///
    /// - Parameter runs: Whether anything on the watch is about running.
    public func otherStarts(
        _ pick: Recommendation, _ known: Known, runs: Bool, wishes: LiftWishes?, now: Date
    ) throws -> OtherStarts {
        var others = OtherStarts()
        // The whole screen is about that then.
        guard !known.hasPossibleClot, known.wellbeing.emergencies.isEmpty else { return others }
        let own = known.ownWorkouts()

        if runs, pick.isDone || !pick.pick.kind.isRun {
            let kind = own.race == nil ? WorkoutKind.easy : .race
            if own.race != nil || own.run != nil || own.runNote.isOneMore {
                // After a run it only says that there was one.
                let toMind = own.runNote.isOneMore ? nil : own.runNote?.text
                others.run = pick.option(kind).flatMap { known.start($0, toMind: toMind) { _ in nil } }
            }
            if others.run == nil {
                others.whyNot += [own.runNote.whyNot ?? pick.whyNot(kind)].compactMap(\.self)
            }
        }

        let hasWorkouts = try read { try !$0.workouts().isEmpty }
        if hasWorkouts || known.config.plan.mix.lift > 0, pick.isDone || pick.pick.kind != .lift {
            if own.lift != nil || own.liftNote.isOneMore, let option = pick.option(.lift) {
                let start = try known.start(option, toMind: nil) {
                    try liftToday($0, known, wishes: wishes, now: now)
                }
                switch start?.lift {
                case let lift? where lift.canStart: others.lift = start
                case let lift?: others.whyNot.append("Nothing in \(lift.name) is fine to do today.")
                case nil: others.needsWorkouts = start != nil
                }
            } else if let why = own.liftNote.whyNot ?? pick.whyNot(.lift), !others.whyNot.contains(why) {
                others.whyNot.append(why)
            }
        }
        return others
    }
}

/// A choice that one tap on Run or Lift made. If nothing comes of it, the day is as it was before.
public struct TappedStart: Codable, Equatable, Sendable {
    let day: LocalDate
    /// Of what was saved.
    let id: String
    let before: Core::Choice?
    let onScreen: PickOnScreen
}

extension Writer {
    /// Saves it like a choice under Change today.
    public func choose(
        _ start: OtherStart, insteadOf pick: Recommendation, _ known: Known
    ) throws -> TappedStart {
        let id = try choose(start.option.choice, insteadOf: pick, known)
        return TappedStart(day: known.today, id: id.text, before: known.choice, onScreen: start.onScreen)
    }

    /// Goes back to what was chosen before the tap. Changes nothing if the user or the day has moved on since: another
    /// choice, also the same one under Change today, or something that today says differently now.
    public func takeBack(_ tapped: TappedStart, _ pick: Recommendation, _ known: Known) throws {
        guard tapped.day == known.today, tapped.onScreen == pick.onScreen,
            try reader.lastChoice(on: Day(known.today))?.id.text == tapped.id
        else { return }
        try choose(tapped.before, insteadOf: pick, known)
    }
}

extension LocalState {
    public mutating func wasTapped(_ start: TappedStart?) { tapped = start }
}

extension Known {
    /// `nil` if choosing it would give another workout than the list says.
    fileprivate func start(
        _ option: Option, toMind: String?, lift: (Recommendation) throws -> LiftToday?
    ) rethrows -> OtherStart? {
        let result = decide(choosing: option.choice)
        guard result.isByHand, result.pick == option.workout else { return nil }
        return OtherStart(
            option: option, onScreen: result.onScreen, lift: try lift(result), toMind: toMind,
            safety: result.safety ?? [])
    }
}

extension Recommendation {
    /// The app's own comes before the user's, which can be harder.
    fileprivate func option(_ kind: WorkoutKind) -> Option? {
        (alternatives + somethingElse + (yourOwn ?? [])).first {
            $0.choice.kind == kind && $0.workout.run?.mostKm != 0
        }
    }

    fileprivate func whyNot(_ kind: WorkoutKind) -> String? {
        leftOut?.first { $0.kinds.contains(kind) }?.reason.text
    }
}

extension Reason? {
    /// It only says that there was one today. Without a pick there is one of a kind a day, but Change today has more.
    fileprivate var isOneMore: Bool { self?.rule == .daily(.alreadyTrained) }
    fileprivate var whyNot: String? { isOneMore ? nil : self?.text }
}
