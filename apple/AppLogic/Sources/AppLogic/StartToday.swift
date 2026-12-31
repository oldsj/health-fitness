import Core

/// Today's workout, as something that the button on the phone can lead to.
public enum StartToday: Equatable, Sendable { case run, lift }

extension Known {
    /// What Start on the phone is for today. `nil` where the watch wouldn't offer Start either: with an emergency sign,
    /// a possible blood clot, being sick, a sore spot that rules out runs, or nothing in the lift that is fine to do.
    ///
    /// - Parameter lift: Today's, from `Reader.nextLift`.
    public func start(_ pick: Recommendation, lift: NextLift?) -> StartToday? {
        guard hasPlan, !pick.isDone, wellbeing.emergencies.isEmpty, !hasPossibleClot, !wellbeing.isIll else {
            return nil
        }
        switch pick.pick.kind {
        case .lift: return lift?.plan.exercises.isEmpty == false ? .lift : nil
        case let kind where kind.isRun: return endsSteps ? nil : .run
        default: return nil
        }
    }
}
