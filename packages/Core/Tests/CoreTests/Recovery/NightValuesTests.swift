import Foundation
import Testing

@testable import Core

@Suite struct NightValuesTests {
    let night = SleepNight.nights(from: [
        asleep("2026-02-02 23:00", "2026-02-03 03:00"),
        asleep("2026-02-03 03:30", "2026-02-03 07:00"),
    ])[0]

    private func values(
        beats: [BeatSeries] = [], sdnn: [Reading] = [], heartRate: [Reading] = []
    ) -> NightValues {
        NightValues(night: night, beats: beats, sdnn: sdnn, heartRate: heartRate)
    }

    @Test func rmssdDropsMissedBeatsAndGaps() throws {
        let clean: [Double] = [1_000, 1_040, 1_000, 1_040, 1_000, 1_040]
        #expect(beats(clean + clean).rmssd().map { abs($0 - 40) < 1e-6 } == true)

        // A missed beat (2,040 ms), a false extra one (250 ms) and a jump of over 20% are left
        // out, and no difference is taken across them. 3 runs of 6 give 15 differences.
        let dropped = beats(clean + [2_040, 250] + clean + [1_300] + clean)
        #expect(dropped.rmssd().map { abs($0 - 40) < 1e-6 } == true)

        // A marked gap that looks like a normal interval.
        var gap = beats(clean + [1_100] + clean).beats
        gap[7] = Beat(time: gap[7].time, afterGap: true)
        let marked = BeatSeries(source: watch, start: night.start, beats: gap)
        #expect(marked.rmssd().map { abs($0 - 40) < 1e-6 } == true)
    }

    @Test func rmssdNeedsTenDifferences() {
        let intervals = (0..<11).map { $0.isMultiple(of: 2) ? 900.0 : 930 }
        #expect(beats(intervals).rmssd() != nil)
        #expect(beats(Array(intervals.dropLast())).rmssd() == nil)
        #expect(beats([]).rmssd() == nil)
    }

    @Test func hrvUsesTheNightsReadingsOnly() throws {
        let result = values(
            beats: [
                steadyBeats(from: at("2026-02-02 21:00"), change: 150),
                steadyBeats(from: at("2026-02-03 00:00"), change: 30),
                steadyBeats(from: at("2026-02-03 02:00"), change: 40),
                steadyBeats(from: at("2026-02-03 05:00"), change: 120),
                steadyBeats(from: at("2026-02-03 07:01"), change: 150),
                steadyBeats(from: at("2026-02-03 01:00"), change: 90, by: phone),
            ],
            sdnn: [
                Reading(source: watch, time: at("2026-02-03 00:00"), value: 50),
                Reading(source: watch, time: at("2026-02-03 02:00"), value: 80),
                Reading(source: watch, time: at("2026-02-03 09:00"), value: 200),
                Reading(source: phone, time: at("2026-02-03 02:00"), value: 200),
            ])
        // The median for RMSSD, the mean for SDNN.
        #expect(abs(try #require(result.rmssd) - 40) < 1e-6)
        #expect(result.sdnn == 65)
    }

    @Test func sleepingHeartRateAveragesFiveMinuteBins() throws {
        // One reading in each of 11 bins at 50, and 100 readings in one restless bin at 80.
        let quiet = (0..<11).map {
            Reading(source: watch, time: night.start.addingTimeInterval(Double($0) * 300), value: 50)
        }
        let restless = (0..<100).map {
            Reading(source: watch, time: night.start.addingTimeInterval(3_300 + Double($0)), value: 80)
        }
        let whileAwake = Reading(source: watch, time: at("2026-02-03 03:15"), value: 120)
        let result = values(heartRate: quiet + restless + [whileAwake])
        #expect(abs(try #require(result.sleepingHeartRate) - 52.5) < 1e-9)

        #expect(values(heartRate: quiet).sleepingHeartRate == nil, "11 bins are too few")
    }

    @Test func missingReadingsStayUnknown() {
        let result = values()
        #expect(result.hoursAsleep == 7.5)
        #expect(result.rmssd == nil)
        #expect(result.sdnn == nil)
        #expect(result.sleepingHeartRate == nil)
    }
}
