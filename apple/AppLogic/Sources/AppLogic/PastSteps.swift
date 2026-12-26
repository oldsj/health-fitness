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
    public var hasPlan: Bool { steps.open.contains(.plan) }

    /// What may be recorded today without a pick, and how far. The stops and limits are those of now.
    ///
    /// On the watch, never while it `isBehind`: a stop may be on its way.
    public func ownWorkouts() -> OwnWorkouts {
        let inputs = inputs(choosing: nil)
        return inputs.snapshot.ownWorkouts(inputs.today)
    }
}

extension PastFacts {
    /// From what is saved.
    ///
    /// - Parameters:
    ///   - readFrom: The first day of Health that was read in full.
    ///   - answers: Oldest first.
    init(
        _ reader: Reader, readFrom: LocalDate?, _ recovery: RecoveryHistory?, firstNight: LocalDate?,
        _ answers: [Saved<Answer>]
    ) throws {
        // Health doesn't say whether the app may read it. So before the first workout there is, it could as
        // well be closed to us as empty.
        let first = try reader.firstTraining()?.date
        self.init(
            from: first.map { max($0, readFrom ?? $0) }, nights: recovery?.baselines.nights,
            firstNight: firstNight,
            nothingOlder: Set(
                PastSource.allCases.filter { source in
                    answers.last { $0.body.question == Question.nothingOlder(source) }?.body.value
                        == .bool(true)
                }))
    }

    /// From a day that a version of the app sent which didn't say more.
    init(_ derived: Derived) {
        self.init(from: derived.log.from, nights: derived.recovery?.baselines.nights)
    }
}
