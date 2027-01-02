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

    @Test func missingReadingsStayUnknown() {
        let result = values()
        #expect(result.hoursAsleep == 7.5)
        #expect(result.rmssd == nil)
        #expect(result.sdnn == nil)
        #expect(result.sleepingHeartRate == nil)
    }
}
