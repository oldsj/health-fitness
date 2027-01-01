import Core
import Foundation
import Store

// What the past that is here is enough for, on both devices. "What opens when" in docs/recommendation.md.

extension Known {
    /// What the app may say by now, and what comes next.
    public var steps: PastSteps {
        PastSteps(pastFacts, usualWeekKm: log.usualWeekKm(on: today), on: today, config: config)
    }

    /// There is a pick, a week and a way to a race. Without them everything else goes on: recording, sore
    /// spots, stops and the limits of today.
    public var hasPlan: Bool { hasWeek && isPastEnough && !waitsForServer }

    /// The user or their past said what a week holds. Without that the rules have nothing to plan with.
    public var hasWeek: Bool { config.plan.mix != Mix() }

    /// The past is enough for a pick, but it shows no usual week. Only the user can say what they want in it.
    ///
    /// Also if only the lifts go back far enough: whether their week has anything else in it, only they can say.
    /// Not while the phone waits for its server, which may have it.
    public var needsWeek: Bool {
        !hasWeek && !waitsForServer && (isPastEnough || liftSteps.open.contains(.plan))
    }

    private var isPastEnough: Bool {
        isPastRead ? steps.open.contains(.plan) : hasOnlyLifts && liftSteps.open.contains(.plan)
    }

    /// What the lifts from a file and our own log are enough for. They count without Health, and say nothing about
    /// runs, rides or walks.
    private var liftSteps: PastSteps {
        PastSteps(
            PastFacts(from: pastFacts.liftsFrom, nothingOlder: pastFacts.nothingOlder), usualWeekKm: nil,
            on: today, config: config)
    }

    /// How far away the pick is. `nil` once it is there.
    public var waitForPlan: PastSteps.Wait? {
        (!isPastRead && hasOnlyLifts ? liftSteps : steps).waits.first { $0.step == .plan }
    }

    /// Whether the count of `waitForPlan` can be told. While Health isn't read, more can still come from it.
    public var isWaitKnown: Bool { isPastRead || hasOnlyLifts }

    /// The user's word that there is nothing older can open the pick, or the question about their week.
    public var canSayNothingOlder: Bool { isPastRead || hasOnlyLifts || !hasWeek }

    /// The nearest step that changes something on a screen. Nothing shows the longer trends yet.
    public var nextStep: PastSteps.Wait? { steps.waits.first { $0.step != .trends } }

    /// What may be recorded today without a pick, and how far. The stops and limits are those of now.
    ///
    /// Never while the watch `isBehind`: a stop is on its way. A phone that `waitsForServer` doesn't know of any, and
    /// recording always works.
    public func ownWorkouts() -> OwnWorkouts {
        let inputs = plainInputs(choosing: nil)
        return inputs.snapshot.ownWorkouts(inputs.today)
    }
}

/// What is known of why more of the past isn't here, which decides what can help.
public enum PastGap: Equatable, Sendable {
    /// Health wasn't read to the end yet.
    case notRead
    /// It was read, and no other app has a workout in it. That can also mean that this app may not read them:
    /// it always gets its own.
    case nothingFound
    /// The user shared only what is newer than this day.
    case sharedFrom(LocalDate)
    /// All there is of the last 90 days is here. More comes with time, from another app's file, or never.
    case allRead
}

extension Known {
    /// On the phone.
    ///
    /// - Parameter own: The bundle ID of this app.
    public func pastGap(
        _ health: HealthImport.Progress, in timeZone: TimeZone, own: String? = Bundle.main.bundleIdentifier
    ) -> PastGap {
        guard health.isComplete, health.lastRead != nil else { return .notRead }
        guard !workouts.allSatisfy({ isOurs($0.body.sourceBundle, own: own) }) else { return .nothingFound }
        guard health.isShort(in: timeZone),
            let day = health.sharedFrom.flatMap({ LocalMoment($0, in: timeZone)?.day })
        else { return .allRead }
        return .sharedFrom(day)
    }
}

extension HealthImport.Progress {
    /// Reads the 90 days again at the next chance, for when the user asks and only our own workouts are here.
    /// They may have let the app read more since, and Health doesn't say so.
    public mutating func readAgain() { isStale = true }
}

extension PastFacts {
    /// The training part, from what is saved. The nights come from the recovery score's own numbers.
    ///
    /// - Parameters:
    ///   - readFrom: The first day of Health that was read in full.
    ///   - onlyLifts: Lifts are all that the week has.
    ///   - answers: Oldest first.
    init(
        _ reader: Reader, readFrom: LocalDate?, onlyLifts: Bool, _ answers: [Saved<Answer>]
    ) throws {
        // Health doesn't say whether the app may read it. So before the first workout there is, it could as
        // well be closed to us as empty.
        var from = try reader.firstWorkout(ours: ourBundles()).map { max($0.date, readFrom ?? $0.date) }
        // Lifts have other sources: a file, and what was logged here. They know nothing of runs, rides and
        // walks, so for a week with any of those they aren't the past.
        let firstLift = try reader.firstLift()?.date
        if onlyLifts, let firstLift { from = min(from ?? firstLift, firstLift) }
        self.init(
            from: from,
            nothingOlder: Set(
                PastSource.allCases.filter { source in
                    answers.last { $0.body.question == Question.nothingOlder(source) }?.body.value
                        == .bool(true)
                }))
        liftsFrom = firstLift
    }

    /// From a day that a version of the app sent which didn't say more.
    init(_ derived: Derived) {
        self.init(from: derived.log.from, nights: derived.recovery?.baselines.nights)
    }
}
