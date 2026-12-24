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

    @Test func aLongWakeUpSplitsTheNightOnlyPastTwoHours() throws {
        let first = asleep("2026-02-02 23:00", "2026-02-03 01:00")
        let twoHours = try #require(
            SleepNight.nights(from: [first, asleep("2026-02-03 03:00", "2026-02-03 07:00")]).only)
        #expect(twoHours.start == at("2026-02-02 23:00"))
        #expect(twoHours.hoursAsleep == 6)

        let longer = try #require(
            SleepNight.nights(from: [first, asleep("2026-02-03 03:01", "2026-02-03 07:00")]).only)
        #expect(longer.start == at("2026-02-03 03:01"))
    }

    @Test func napsLose() throws {
        let night = try #require(
            SleepNight.nights(from: [
                asleep("2026-02-03 14:00", "2026-02-03 15:30"),
                asleep("2026-02-03 00:10", "2026-02-03 06:40"),
            ]).only)
        #expect(night.start == at("2026-02-03 00:10"))
        #expect(night.hoursAsleep == 6.5)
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

    @Test func aTripDoesNotMoveEarlierNights() {
        let nights = SleepNight.nights(from: [
            asleep("2026-02-01 23:00", "2026-02-02 11:00", newYork),
            asleep("2026-02-03 23:00", "2026-02-04 07:00", tokyo),
        ])
        #expect(nights.map(\.day) == [day("2026-02-02"), day("2026-02-04")])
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

    @Test func aWatchNapDoesNotReplaceTheNightFromAnotherSource() throws {
        let night = try #require(
            SleepNight.nights(from: [
                asleep("2026-02-02 23:00", "2026-02-03 07:00", by: phone, stage: .unspecified),
                asleep("2026-02-03 13:00", "2026-02-03 14:00"),
            ]).only)
        #expect(night.source == phone)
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

    @Test func aNapIsNotANight() {
        func hours(_ start: String, _ end: String) -> [Double?] {
            SleepNight.nights(from: [asleep(start, end)]).map(\.hoursAsleep)
        }
        #expect(hours("2026-02-03 14:00", "2026-02-03 16:59") == [])
        #expect(hours("2026-02-03 09:30", "2026-02-03 12:00") == [])
        // Sleeping by day after a night shift, and a real but very short night.
        #expect(hours("2026-02-03 09:00", "2026-02-03 15:00") == [6])
        #expect(hours("2026-02-03 14:00", "2026-02-03 17:00") == [3])
        #expect(hours("2026-02-03 02:30", "2026-02-03 05:00") == [2.5])
    }

    @Test func napsAreKeptWithTheNightOfTheirDay() throws {
        let night = try #require(
            SleepNight.nights(from: [
                asleep("2026-02-02 23:00", "2026-02-03 05:00"),
                asleep("2026-02-03 13:00", "2026-02-03 14:30"),
                asleep("2026-02-03 13:00", "2026-02-03 15:00", by: phone, stage: .unspecified),
            ]).only)
        #expect(night.hoursAsleep == 6 && night.napHours == 1.5, "one source, not both")
        let values = NightValues(night: night, beats: [], sdnn: [], heartRate: [])
        #expect(values.hoursWithNaps == 7.5)
    }

    @Test func otherSourcesFollowTheFixedOrder() throws {
        let ring = SampleSource(id: "com.example.ring", isWatch: false)
        var config = RecoveryConfig()
        config.sourceOrder = [ring.id, phone.id]
        let night = try #require(
            SleepNight.nights(
                from: [
                    asleep("2026-02-02 22:00", "2026-02-03 08:00", by: phone),
                    asleep("2026-02-02 23:00", "2026-02-03 07:00", by: ring),
                ], config: config
            ).only)
        #expect(night.source == ring)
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

    @Test func wakeGraceStopsAtTheNextSession() throws {
        var config = RecoveryConfig()
        config.wakeGraceMinutes = 180
        let night = try #require(
            SleepNight.nights(
                from: [
                    asleep("2026-02-02 23:00", "2026-02-03 05:00"),
                    asleep("2026-02-03 07:30", "2026-02-03 08:30"),
                ], config: config
            ).only)
        #expect(night.readingsEnd == at("2026-02-03 07:30"))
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
