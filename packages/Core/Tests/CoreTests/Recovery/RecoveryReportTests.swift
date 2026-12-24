import Foundation
import Testing

@testable import Core

@Suite struct RecoveryReportTests {
    let morning = LocalMoment(day: today, hour: 7)
    let noon = LocalMoment(day: today, hour: 12)

    /// Baselines given directly, as the worked examples do.
    private func history(
        hrv: (Double, sd: Double), heartRate: (Double, sd: Double), usualHours: Double = 7.5,
        before: [Double?] = [], scores: [RecoveryScore] = []
    ) -> RecoveryHistory {
        RecoveryHistory(
            baselines: RecoveryBaselines(
                rmssd: Baseline(mean: log(hrv.0), sd: hrv.sd, nights: 40), sdnn: nil,
                heartRate: Baseline(mean: heartRate.0, sd: heartRate.sd, nights: 40),
                sleep: Baseline(mean: usualHours, sd: 1, nights: 40)),
            recentNights: before.enumerated().map { index, hours in
                NightValues(
                    day: today.adding(days: -1 - index), hoursAsleep: hours, rmssd: nil, sdnn: nil,
                    sleepingHeartRate: nil)
            }, recentScores: scores)
    }

    private func steady(_ count: Int) -> [NightValues] {
        pastNights(count) { _ in (50, 70, 55) }
    }

    @Test func example1NormalDay() throws {
        let report = RecoveryReport(
            at: morning, lastNight: lastNight(rmssd: 47, heartRate: 57, hours: 7 + 20.0 / 60),
            history: history(
                hrv: (45, sd: 0.16), heartRate: (58, sd: 2.2), usualHours: 7.25, before: [7.5, 7, 7.25]))
        let score = try #require(report.score)
        #expect(score.value == 81)
        #expect(score.band == .ready)
        #expect(abs(try #require(score.hrv).z - 0.27) < 0.005)
        #expect(abs(try #require(score.heartRate).z - 0.45) < 0.005)
        #expect(report.cautionPoints == 0)
    }

    @Test func example2LowAfterAShortNight() throws {
        let report = RecoveryReport(
            at: morning, lastNight: lastNight(rmssd: 30, heartRate: 63.5, hours: 5 + 25.0 / 60),
            history: history(
                hrv: (35, sd: 0.20), heartRate: (62, sd: 1.8), usualHours: 7, before: [7, 7.2, 6.8]))
        let score = try #require(report.score)
        #expect(score.value == 28 && score.heartBand == .low)
        #expect(score.isLowFromSleep && score.shortNights == 1)
        #expect(report.cautions == [.recoveryVeryLow])
    }

    /// Normal heart measures give 70, so what is under it comes from sleep.
    private func sleepOnly(_ hours: Double?, _ before: [Double?], napHours: Double = 0) throws
        -> RecoveryScore
    {
        try #require(
            RecoveryReport(
                at: morning,
                lastNight: NightValues(
                    day: today, hoursAsleep: hours, napHours: napHours, rmssd: 45, sdnn: nil,
                    sleepingHeartRate: 58),
                history: history(hrv: (45, sd: 0.16), heartRate: (58, sd: 2.2), before: before)
            ).score)
    }

    @Test func severalShortNightsWeighMoreThanOne() throws {
        let one = try sleepOnly(6.3, [7.5, 7.5, 7.5])
        let four = try sleepOnly(6.3, [6.3, 6.3, 6.3])
        #expect(one.value == 62 && one.band == .ready && !one.isLowFromSleep)
        #expect(four.value == 48 && four.isLowFromSleep && four.shortNights == 4)
        // However short, sleep alone never makes the score very low.
        #expect(try sleepOnly(1, [1, 1, 1]).value == 41)
        // A nap counts for its day.
        #expect(try sleepOnly(6.3, [7.5, 7.5, 7.5], napHours: 1.2).value == 70)
    }

    @Test func longSleepAddsNothingAndUnknownSleepChangesNothing() throws {
        #expect(try sleepOnly(11, [10, 10, 10]).value == 70)
        let unknown = try sleepOnly(nil, [5, 5, 5])
        #expect(unknown.value == 70 && unknown.sleep == nil && !unknown.isPartial)
        // An unknown night is left out, so it is neither short nor fine.
        let known = try #require(try sleepOnly(6.3, [6.3, nil, 6.3]).sleep)
        #expect(abs(known.z + 1.2 * 4 / 6.0.squareRoot()) < 1e-9)
    }

    /// Short nights for months are the usual.
    @Test func aNewParentIsNotToldEveryMorning() throws {
        let nights = (1...150).map { index in
            let hours = index <= 100 ? [5, 5.5, 5.2, 4.8][index % 4] : 7.5
            return NightValues(
                day: today.adding(days: -index), hoursAsleep: hours, rmssd: 45, sdnn: nil,
                sleepingHeartRate: 58)
        }
        let report = RecoveryReport(
            at: morning, lastNight: lastNight(rmssd: 45, heartRate: 58, hours: 5),
            history: RecoveryHistory(for: today, nights: nights))
        #expect(report.score?.band == .ready && report.cautions.isEmpty)
    }

    @Test func sleepCarriesAPartialScoreAtMostToLow() throws {
        let nights = pastNights(30) { _ in (nil, nil, nil) }
        let history = RecoveryHistory(for: today, nights: nights)
        func score(_ hours: Double) throws -> RecoveryScore {
            try #require(
                RecoveryReport(at: morning, lastNight: lastNight(hours: hours), history: history).score)
        }
        #expect(try score(10).value == 70)
        let short = try score(3)
        #expect(short.isPartial && short.heartBand == nil)
        #expect(short.value == 35 && short.band == .low && short.isLowFromSleep)
        // Someone with a heart baseline has readings coming, so the morning waits for them.
        let usual = RecoveryHistory(for: today, nights: steady(30))
        let early = RecoveryReport(at: morning, lastNight: lastNight(hours: 3), history: usual)
        #expect(early.status == .waiting && early.cautions.isEmpty)
        #expect(RecoveryReport(at: noon, lastNight: lastNight(hours: 3), history: usual).score?.value == 35)
    }

    /// Two mornings very low is a day of rest, but not when short sleep made them so.
    @Test func shortSleepDoesNotMakeTheSecondMorningCount() throws {
        let short = history(hrv: (45, sd: 0.16), heartRate: (58, sd: 2.2), before: [6, 6, 6])
        func night(_ date: LocalDate) -> NightValues {
            NightValues(day: date, hoursAsleep: 5.5, rmssd: 40, sdnn: nil, sleepingHeartRate: 58.5)
        }
        let yesterday = try #require(
            RecoveryScore(
                night: night(today.adding(days: -1)), before: short.recentNights, baselines: short.baselines))
        #expect(yesterday.band == .veryLow && yesterday.heartBand == .low)
        let report = RecoveryReport(
            at: morning, lastNight: night(today),
            history: RecoveryHistory(
                baselines: short.baselines, recentNights: short.recentNights, recentScores: [yesterday]))
        #expect(report.cautions == [.recoveryVeryLow])
    }

    @Test func example3VeryLowTwoMornings() throws {
        let usualHours = 6 + 40.0 / 60
        let baselines = history(
            hrv: (70, sd: 0.22), heartRate: (49, sd: 2.0), usualHours: usualHours
        ).baselines
        let yesterday = try #require(
            RecoveryScore(
                night: NightValues(
                    day: day("2026-02-19"), hoursAsleep: 7, rmssd: 52.2, sdnn: nil, sleepingHeartRate: 52),
                baselines: baselines))
        #expect(yesterday.value == 19)
        let report = RecoveryReport(
            at: morning, lastNight: lastNight(rmssd: 49, heartRate: 52.5, hours: usualHours),
            history: history(
                hrv: (70, sd: 0.22), heartRate: (49, sd: 2.0), usualHours: usualHours, scores: [yesterday]))
        #expect(report.score?.value == 12)
        #expect(report.cautions == [.recoveryVeryLow, .veryLowTwoMornings])
        #expect(report.cautionPoints == 4)
        // After a short night too, the heart measures are the cause, so sleep isn't named.
        let short = RecoveryScore(
            night: lastNight(rmssd: 49, heartRate: 52.5, hours: 5), baselines: baselines)
        #expect(short?.shortNights == 1 && short?.isLowFromSleep == false)

        // The day before yesterday doesn't count as yesterday.
        let later = LocalMoment(day: day("2026-02-21"), hour: 7)
        let nextNight = NightValues(
            day: later.day, hoursAsleep: 7, rmssd: 49, sdnn: nil, sleepingHeartRate: 52.5)
        let nextDay = RecoveryReport(
            at: later, lastNight: nextNight,
            history: history(hrv: (70, sd: 0.22), heartRate: (49, sd: 2.0), scores: [yesterday]))
        #expect(nextDay.cautions == [.recoveryVeryLow])
    }

    @Test func aMissingNightNeverUsesYesterdays() {
        let nights = steady(30)
        let history = RecoveryHistory(for: today, nights: nights)
        for stale in [nil, nights[0]] {
            let waiting = RecoveryReport(at: morning, lastNight: stale, history: history)
            #expect(waiting.status == .waiting)
            let missing = RecoveryReport(at: noon, lastNight: stale, history: history)
            #expect(missing.status == .noNight)
            #expect(missing.hoursAsleep == nil)
            #expect(missing.cautions.isEmpty)
            #expect(missing.trend?.nights == 6, "the trend doesn't need last night")
        }
        let empty = NightValues(day: today, hoursAsleep: nil, rmssd: nil, sdnn: nil, sleepingHeartRate: nil)
        #expect(RecoveryReport(at: noon, lastNight: empty, history: history).status == .noReadings)
    }

    @Test func thirteenNightsAreTooFewAndFourteenAreProvisional() {
        let night = lastNight(rmssd: 50, heartRate: 55, hours: 5)
        let thirteen = RecoveryReport(
            at: morning, lastNight: night, history: RecoveryHistory(for: today, nights: steady(13)))
        #expect(thirteen.status == .calibrating(nights: 13))
        #expect(thirteen.cautions == [.sleptShort], "sleep counts without a score")

        let fourteen = RecoveryReport(
            at: morning, lastNight: lastNight(rmssd: 50, heartRate: 55),
            history: RecoveryHistory(for: today, nights: steady(14)))
        #expect(fourteen.score?.value == 70)
        #expect(fourteen.score?.isProvisional == true)
        let settled = RecoveryReport(
            at: morning, lastNight: lastNight(rmssd: 50, heartRate: 55),
            history: RecoveryHistory(for: today, nights: steady(28)))
        #expect(settled.score?.isProvisional == false)
    }

    @Test func baselinesCoverSixtyCalendarDaysWithoutToday() throws {
        let nights = pastNights(70) { $0 < 60 ? (50, nil, 55) : (500, nil, 155) }
        let baselines = RecoveryBaselines(
            for: today, nights: nights + [lastNight(rmssd: 500, heartRate: 155)])
        #expect(baselines.heartRate == Baseline(mean: 55, sd: 0, nights: 60))
        #expect(baselines.rmssd?.nights == 60)
        #expect(baselines.sdnn == nil)

        let spread = RecoveryBaselines(
            for: today, nights: pastNights(20) { (nil, nil, $0.isMultiple(of: 2) ? 53 : 57) })
        #expect(spread.heartRate == Baseline(mean: 55, sd: 2, nights: 20))
    }

    @Test func aBaselineWithNoVariationUsesTheFloors() throws {
        let score = try #require(
            RecoveryReport(
                at: morning, lastNight: lastNight(rmssd: 49, heartRate: 55.5),
                history: RecoveryHistory(for: today, nights: steady(30))
            ).score)
        #expect(abs(try #require(score.hrv).z - log(49.0 / 50) / 0.05) < 1e-9)
        #expect(abs(try #require(score.heartRate).z + 0.5) < 1e-9)
    }

    @Test func rmssdAndSDNNAreNeverMixed() throws {
        let history = RecoveryHistory(for: today, nights: steady(30))
        let both = try #require(
            RecoveryScore(night: lastNight(rmssd: 50, sdnn: 20), baselines: history.baselines))
        #expect(both.hrvMeasure == .rmssd)
        #expect(abs(try #require(both.hrv).z) < 1e-9)
        let fallback = try #require(RecoveryScore(night: lastNight(sdnn: 70), baselines: history.baselines))
        #expect(fallback.hrvMeasure == .sdnn)
        #expect(abs(try #require(fallback.hrv).z) < 1e-9)

        // While the RMSSD baseline is still short, SDNN is compared with its own.
        let newToBeats = RecoveryHistory(for: today, nights: pastNights(30) { ($0 < 5 ? 50 : nil, 70, 55) })
        let early = RecoveryScore(night: lastNight(rmssd: 50, sdnn: 70), baselines: newToBeats.baselines)
        #expect(early?.hrvMeasure == .sdnn)

        // An SDNN reading has nothing to compare with when only RMSSD has a baseline.
        let onlyRMSSD = RecoveryHistory(for: today, nights: pastNights(30) { _ in (50, nil, nil) })
        let nothing = RecoveryScore(night: lastNight(sdnn: 70), baselines: onlyRMSSD.baselines)
        #expect(nothing?.hrv == nil && nothing?.heartBand == nil)
    }

    @Test func limitsOnTheScore() throws {
        let history = history(hrv: (50, sd: 0.2), heartRate: (55, sd: 2))
        func score(_ rmssd: Double?, _ heartRate: Double?) throws -> RecoveryScore {
            try #require(
                RecoveryScore(
                    night: lastNight(rmssd: rmssd, heartRate: heartRate), baselines: history.baselines))
        }
        // A very high HRV can't hide a very raised heart rate.
        let hidden = try score(200, 70)
        #expect(hidden.hrv?.z == 1.5)
        #expect(hidden.heartRate?.z == -3)
        #expect(hidden.value == 54)

        let partial = try score(20, nil)
        #expect(partial.isPartial)
        #expect(partial.value == 35)
        #expect(partial.band == .low)
        #expect(try score(20, 70).value == 1)
        #expect(try score(nil, 55).value == 70)
    }

    @Test func theTrendNeedsFourNightsAndHalfAStandardDeviation() {
        func report(_ recent: Int, _ rmssd: Double) -> RecoveryReport {
            // 3 to 6 recent nights at one value, then a gap, then an older baseline.
            let nights = pastNights(40) { index in
                index < recent
                    ? (rmssd, nil, 55)
                    : index < 6
                        ? (nil, nil, 55)
                        : (index.isMultiple(of: 2) ? 45 : 55, nil, 55)
            }
            return RecoveryReport(
                at: noon, lastNight: nil, history: RecoveryHistory(for: today, nights: nights))
        }
        #expect(report(3, 35).trend == nil)
        #expect(report(4, 35).trend?.isLow == true)
        #expect(report(4, 35).cautions == [.hrvTrendLow])
        #expect(report(4, 48).trend?.isLow == false)
    }

    @Test func aHistoryMadeEarlierGivesTheSameTrendAndNoStaleScore() {
        // Made for the 18th and used on the 20th: its scores are too old to be "yesterday".
        let nights = pastNights(40) { _ in (50, nil, 55) }
        let old = RecoveryHistory(for: day("2026-02-18"), nights: nights)
        #expect(old.recentScores.map(\.day) == [day("2026-02-16"), day("2026-02-17")])
        let report = RecoveryReport(
            at: morning, lastNight: lastNight(rmssd: 50, heartRate: 55), history: old)
        #expect(report.score?.value == 70)
        #expect(report.trend?.nights == 5)
    }

    @Test func theSnapshotSurvivesEncoding() throws {
        func copy<T: Codable>(_ value: T) throws -> T {
            try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
        }
        let nights = pastNights(40) { index in
            (rmssd: index < 5 ? 36.7 : Double(50 + index % 3), sdnn: nil, heartRate: index == 9 ? nil : 55.3)
        }
        let history = RecoveryHistory(for: today, nights: nights)
        let report = RecoveryReport(
            at: morning, lastNight: lastNight(rmssd: 38.2, heartRate: 58.9, hours: 5.4), history: history)
        #expect(report.score != nil && report.trend?.isLow == true)
        #expect(!history.recentScores.isEmpty)

        #expect(try copy(history) == history)
        #expect(try copy(RecoveryConfig()) == RecoveryConfig())
        #expect(try copy(report) == report)
        let fromCopy = RecoveryReport(
            at: morning, lastNight: try copy(lastNight(rmssd: 38.2, heartRate: 58.9, hours: 5.4)),
            history: try copy(history), config: try copy(RecoveryConfig()))
        #expect(fromCopy == report)

        #expect(try String(decoding: JSONEncoder().encode([today]), as: UTF8.self) == #"["2026-02-20"]"#)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([LocalDate].self, from: Data(#"["2026-02-30"]"#.utf8))
        }
    }
}
