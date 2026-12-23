import Foundation
import Testing

@testable import Core

@Suite struct RecoveryReportTests {
    let morning = LocalMoment(day: today, hour: 7)
    let noon = LocalMoment(day: today, hour: 12)

    /// Baselines given directly, as the worked examples do.
    private func history(
        hrv: (Double, sd: Double), heartRate: (Double, sd: Double), scores: [RecoveryScore] = []
    ) -> RecoveryHistory {
        RecoveryHistory(
            baselines: RecoveryBaselines(
                rmssd: Baseline(mean: log(hrv.0), sd: hrv.sd, nights: 40), sdnn: nil,
                heartRate: Baseline(mean: heartRate.0, sd: heartRate.sd, nights: 40)),
            recentNights: [], recentScores: scores)
    }

    private func steady(_ count: Int) -> [NightValues] {
        pastNights(count) { _ in (50, 70, 55) }
    }

    @Test func example1NormalDay() throws {
        let report = RecoveryReport(
            at: morning, lastNight: lastNight(rmssd: 47, heartRate: 57, hours: 7 + 20.0 / 60),
            history: history(hrv: (45, sd: 0.16), heartRate: (58, sd: 2.2)))
        let score = try #require(report.score)
        #expect(score.value == 81)
        #expect(score.band == .ready)
        #expect(abs(try #require(score.hrv).z - 0.27) < 0.005)
        #expect(abs(try #require(score.heartRate).z - 0.45) < 0.005)
        #expect(report.cautionPoints == 0)
    }

    @Test func example2LowAndShortSleep() {
        let report = RecoveryReport(
            at: morning, lastNight: lastNight(rmssd: 30, heartRate: 63.5, hours: 5 + 25.0 / 60),
            history: history(hrv: (35, sd: 0.20), heartRate: (62, sd: 1.8)))
        #expect(report.score?.value == 39)
        #expect(report.cautions == [.recoveryLow, .sleptShort])
        #expect(report.cautionPoints == 2)
    }

    @Test func example3VeryLowTwoMornings() throws {
        let baselines = history(hrv: (70, sd: 0.22), heartRate: (49, sd: 2.0)).baselines
        let yesterday = try #require(
            RecoveryScore(
                night: NightValues(
                    day: day("2026-02-19"), hoursAsleep: 7, rmssd: 52.2, sdnn: nil, sleepingHeartRate: 52),
                baselines: baselines))
        #expect(yesterday.value == 19)
        let bad = lastNight(rmssd: 49, heartRate: 52.5, hours: 6 + 40.0 / 60)
        let report = RecoveryReport(
            at: morning, lastNight: bad,
            history: history(hrv: (70, sd: 0.22), heartRate: (49, sd: 2.0), scores: [yesterday]))
        #expect(report.score?.value == 12)
        #expect(report.cautions == [.recoveryVeryLow, .veryLowTwoMornings])
        #expect(report.cautionPoints == 4)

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
        #expect(
            RecoveryReport(at: noon, lastNight: lastNight(), history: history).status == .noReadings)
    }

    @Test func thirteenNightsAreTooFewAndFourteenAreProvisional() {
        let night = lastNight(rmssd: 50, heartRate: 55, hours: 5)
        let thirteen = RecoveryReport(
            at: morning, lastNight: night, history: RecoveryHistory(for: today, nights: steady(13)))
        #expect(thirteen.status == .calibrating(nights: 13))
        #expect(thirteen.cautions == [.sleptShort], "sleep counts without a score")

        let fourteen = RecoveryReport(
            at: morning, lastNight: night, history: RecoveryHistory(for: today, nights: steady(14)))
        #expect(fourteen.score?.value == 70)
        #expect(fourteen.score?.isProvisional == true)
        let settled = RecoveryReport(
            at: morning, lastNight: night, history: RecoveryHistory(for: today, nights: steady(28)))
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
        #expect(RecoveryScore(night: lastNight(sdnn: 70), baselines: onlyRMSSD.baselines) == nil)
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

    @Test(arguments: [
        (6.0, [RecoveryCaution]()), (5.9, [.sleptShort]), (4.5, [.sleptShort]), (4.4, [.sleptVeryShort]),
    ])
    func shortSleep(hours: Double, expected: [RecoveryCaution]) {
        let report = RecoveryReport(
            at: morning, lastNight: lastNight(rmssd: 50, heartRate: 55, hours: hours),
            history: RecoveryHistory(for: today, nights: steady(30)))
        #expect(report.cautions == expected)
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
