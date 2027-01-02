import Foundation
import Testing

@testable import Core

@Suite struct SleepNightTests {
    @Test func aNightAcrossMidnightBelongsToTheWakeDay() throws {
        let night = try #require(
            SleepNight.nights(from: [
                asleep("2026-02-02 22:30", "2026-02-03 07:30", stage: .inBed),
                asleep("2026-02-02 22:30", "2026-02-02 23:00", stage: .awake),
                asleep("2026-02-02 23:00", "2026-02-03 02:00"),
                asleep("2026-02-03 02:00", "2026-02-03 03:00", stage: .deep),
                asleep("2026-02-03 03:00", "2026-02-03 03:20", stage: .awake),
                asleep("2026-02-03 03:20", "2026-02-03 07:00", stage: .rem),
                asleep("2026-02-03 07:00", "2026-02-03 07:30", stage: .awake),
            ]).only)
        #expect(night.day == day("2026-02-03"))
        #expect(night.start == at("2026-02-02 23:00"))
        #expect(night.end == at("2026-02-03 07:00"))
        #expect(abs(try #require(night.hoursAsleep) - (7 + 2.0 / 3)) < 1e-9)
    }

    @Test func clockChangesCountRealHours() throws {
        let nights = SleepNight.nights(from: [
            asleep("2026-03-07 23:00", "2026-03-08 07:00"),
            asleep("2026-10-31 23:00", "2026-11-01 07:00"),
        ])
        #expect(nights.map(\.day) == [day("2026-03-08"), day("2026-11-01")])
        #expect(nights.map(\.hoursAsleep) == [7, 9])
    }

    @Test func aNightWhileTravelingUsesTheZoneAtTheWakeTime() throws {
        // Asleep on the plane from New York, awake in Tokyo. In New York it is still the 3rd.
        let night = try #require(
            SleepNight.nights(from: [
                asleep("2026-02-03 11:00", "2026-02-03 13:00", newYork),
                asleep("2026-02-04 03:30", "2026-02-04 08:00", tokyo),
            ]).only)
        #expect(night.day == day("2026-02-04"))
        #expect(night.hoursAsleep == 6.5)
        #expect(night.timeZone.identifier == tokyo)
    }

    @Test func theWatchWinsAndSourcesNeverMix() throws {
        let night = try #require(
            SleepNight.nights(from: [
                asleep("2026-02-02 22:30", "2026-02-03 07:30", by: phone, stage: .unspecified),
                asleep("2026-02-02 23:00", "2026-02-03 03:00"),
                asleep("2026-02-03 03:30", "2026-02-03 07:00"),
            ]).only)
        #expect(night.source == watch)
        #expect(night.hoursAsleep == 7.5)
    }

    @Test func aWatchThatMissedPartOfTheNightLeavesTheLengthUnknown() throws {
        func night(watchUntil end: String) throws -> SleepNight {
            try #require(
                SleepNight.nights(from: [
                    asleep("2026-02-02 23:00", "2026-02-03 07:00", by: phone, stage: .unspecified),
                    asleep("2026-02-02 23:00", end),
                ]).only)
        }
        let cutShort = try night(watchUntil: "2026-02-03 01:00")
        #expect(cutShort.source == watch)
        #expect(cutShort.missedSleep)
        #expect(cutShort.hoursAsleep == nil)

        let beats = steadyBeats(from: at("2026-02-03 00:00"), change: 50)
        let values = NightValues(night: cutShort, beats: [beats], sdnn: [], heartRate: [])
        let report = RecoveryReport(
            at: LocalMoment(day: day("2026-02-03"), hour: 7), lastNight: values,
            history: RecoveryHistory(for: today, nights: pastNights(30) { _ in (50, nil, 55) }))
        #expect(report.score?.value == 70, "the watch's readings still count")
        #expect(report.missedSleep)
        #expect(report.hoursAsleep == nil)
        #expect(report.cautions.isEmpty)

        #expect(try night(watchUntil: "2026-02-03 05:00").hoursAsleep == nil)
        #expect(try night(watchUntil: "2026-02-03 05:01").hoursAsleep != nil)
    }

    @Test func overlappingSegmentsCountOnceAndADeletedOneChangesTheNight() {
        let early = asleep("2026-02-02 23:00", "2026-02-03 04:00")
        let late = asleep("2026-02-03 03:00", "2026-02-03 07:00", stage: .rem)
        #expect(SleepNight.nights(from: [late, early, early]).map(\.hoursAsleep) == [8])
        #expect(SleepNight.nights(from: [early]).map(\.hoursAsleep) == [5])
    }

    @Test func noSleepGivesNoNight() {
        #expect(SleepNight.nights(from: []).isEmpty)
        let awake = [
            asleep("2026-02-02 23:00", "2026-02-03 07:00", stage: .inBed),
            asleep("2026-02-02 23:00", "2026-02-03 07:00", stage: .awake),
        ]
        #expect(SleepNight.nights(from: awake).isEmpty)
    }

    @Test(arguments: [
        ("2026-01-01 00:00", newYork, "2026-01-01", 0),
        ("2028-02-29 23:59", tokyo, "2028-02-29", 23),
        ("2026-12-31 05:44", "Asia/Kathmandu", "2026-12-31", 5),
        ("1969-12-31 12:00", newYork, "1969-12-31", 12),
        ("2100-03-01 00:00", "Pacific/Auckland", "2100-03-01", 0),
    ])
    func turnsMomentsIntoLocalDates(text: String, zone: String, date: String, hour: Int) throws {
        let moment = try #require(LocalMoment(at(text, zone), in: TimeZone(identifier: zone)!))
        #expect(moment == LocalMoment(day: day(date), hour: hour))
    }
}

extension Array {
    /// The element of an array that has exactly one.
    var only: Element? { count == 1 ? self[0] : nil }
}
