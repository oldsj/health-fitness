import Core
import Foundation

extension Known {
    /// The one that ended today. Never an older one. The watch has it from the phone.
    public var lastNight: NightValues? {
        if let sent {
            sent.lastNight?.day == today ? sent.lastNight : nil
        } else {
            nights?.last { $0.day == today }
        }
    }

    /// Sleep alone isn't enough if the readings of the heart may still come.
    func hasLastNight(in pick: Recommendation) -> Bool {
        lastNight != nil && pick.facts.recovery?.status != .waiting
    }

    /// What today was for until last night was in, if that changed it. `nil` once the workout is done.
    public func beforeLastNight(_ pick: Recommendation) -> Core::Workout? {
        pick.isDone || !hasLastNight(in: pick) ? nil : past.changedByLastNight(pick.pick)
    }

    /// What the app said about each of the last 14 nights, the oldest first, each against the usual of
    /// its own time. Empty as long as there are no nights.
    public var lastRecoveries: [RecoveryReport] {
        guard let nights else { return [] }
        return (0..<14).reversed().map { today.adding(days: -$0) }.map { day in
            RecoveryReport(
                // A morning that is over waits for nothing.
                at: day == today ? moment : LocalMoment(day: day, hour: 23),
                lastNight: nights.last { $0.day == day },
                history: RecoveryHistory(for: day, nights: nights, config: config.recovery),
                config: config.recovery)
        }
    }
}

/// One of the three things that recovery is made of, beside the user's usual.
public struct NightPart: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// In milliseconds. The two measures are on different scales.
        case hrv(HRVMeasure)
        /// Beats a minute.
        case heartRate
        /// Hours, with naps.
        case sleep
    }

    public var kind: Kind
    /// Last night's. `nil` if it isn't known.
    public var value: Double?
    /// One standard deviation to each side of the average. `nil` before there are enough nights.
    public var usual: ClosedRange<Double>?
}

extension Known {
    /// Apple's measure, to compare with Health and other apps. It is no part of the score. `nil` if the score goes by it
    /// already, or if there is none.
    public var appleHRV: NightPart? {
        guard let nights, nightParts.contains(where: { $0.kind == .hrv(.rmssd) }) else { return nil }
        let part = hrv(.sdnn, RecoveryBaselines(for: today, nights: nights, config: config.recovery))
        return part.value == nil ? nil : part
    }

    private func range(_ baseline: Baseline?, minSD: Double) -> ClosedRange<Double>? {
        guard let baseline, baseline.nights >= config.recovery.minBaselineNights else { return nil }
        let sd = max(baseline.sd, minSD)
        return baseline.mean - sd...baseline.mean + sd
    }

    private func hrv(_ measure: HRVMeasure, _ usual: RecoveryBaselines) -> NightPart {
        // The average and its deviation are of the logarithm.
        let usual = range(usual.hrv(measure), minSD: config.recovery.minSDLnHRV)
        return NightPart(
            kind: .hrv(measure), value: measure == .rmssd ? lastNight?.rmssd : lastNight?.sdnn,
            usual: usual.map { exp($0.lowerBound)...exp($0.upperBound) })
    }

    /// HRV, sleeping heart rate and sleep.
    public var nightParts: [NightPart] {
        guard let nights else { return [] }
        let config = config.recovery
        let usual = RecoveryBaselines(for: today, nights: nights, config: config)
        // The same one as in the score: the first that has both, or else the first that has one.
        let measures = HRVMeasure.allCases.map { hrv($0, usual) }
        return [
            measures.first { $0.value != nil && $0.usual != nil } ?? measures.first { $0.value != nil }
                ?? measures.first { $0.usual != nil } ?? measures[0],
            NightPart(
                kind: .heartRate, value: lastNight?.sleepingHeartRate,
                usual: range(usual.heartRate, minSD: config.minSDHeartRate)),
            NightPart(
                kind: .sleep, value: lastNight?.hoursWithNaps,
                usual: range(usual.sleep, minSD: config.minSDSleepHours)),
        ]
    }

    /// Hours asleep with naps: last night and the three before it, the newest first. `nil` where they
    /// aren't known.
    public var lastSleep: [(day: LocalDate, hours: Double?)] {
        config.recovery.sleepNightWeights.indices.map { ago in
            let day = today.adding(days: -ago)
            return (day, nights?.last { $0.day == day }?.hoursWithNaps)
        }
    }
}
