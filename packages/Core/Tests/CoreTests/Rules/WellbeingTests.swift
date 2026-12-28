import Foundation
import Testing

@testable import Core

private func moment(_ ago: Int, _ hour: Double) -> Date {
    at("2026-02-20 00:00").addingTimeInterval((Double(-ago) * 24 + hour) * 3_600)
}

private func clear(_ reason: Report.Clearing.Reason, _ ago: Int, hour: Double = 12) -> Report.Clearing {
    Report.Clearing(reason, day: today.adding(days: -ago), at: moment(ago, hour))
}

private func said(_ ago: Int, _ feel: Feel, hour: Double = 8) -> WellbeingDay {
    WellbeingDay(day: today.adding(days: -ago), feel: FeelAnswer(feel, at: moment(ago, hour)))
}

private func ill(
    _ ago: Int, hour: Double = 8, by device: String = "phone", _ cleared: Report.Clearing? = nil
) -> WellbeingDay {
    WellbeingDay(
        day: today.adding(days: -ago),
        ill: [Report(at: moment(ago, hour), deviceID: device, cleared: cleared)])
}

private func emergency(
    _ ago: Int, hour: Double = 9, by device: String = "phone", _ cleared: Report.Clearing? = nil
) -> WellbeingDay {
    WellbeingDay(
        day: today.adding(days: -ago),
        emergencies: [.chestPain: [Report(at: moment(ago, hour), deviceID: device, cleared: cleared)]])
}

@Suite struct WellbeingRules {
    private func status(_ days: [WellbeingDay], runs: [Run] = []) -> Wellbeing {
        let result = WellbeingLog(days: days).status(on: today, training: log(runs))
        #expect(WellbeingLog(days: days.reversed() + days).status(on: today, training: log(runs)) == result)
        return result
    }

    @Test func illLastsUntilTheUserSaysItHasPassed() {
        #expect(status([ill(9)]).isIll)
        #expect(status([ill(9), said(3, .tired), said(0, .fine)]).isIll, "the app has to ask")
        #expect(!status([ill(9, clear(.passed, 0))]).isIll)
        // One easy day first, and it has to be a day with training.
        #expect(status([ill(1, clear(.passed, 0))]).easyDaysLeft == 1)
        #expect(status([ill(5, clear(.passed, 4))]).needsEasyDay)
        #expect(!status([ill(5, clear(.passed, 4))], runs: [run(2, 5)]).needsEasyDay)
        #expect(status([ill(5, clear(.passed, 4))], runs: [run(5, 5)]).needsEasyDay)
        #expect(status([ill(5, clear(.passed, 4))], runs: [run(0, 5)]).needsEasyDay)
        #expect(status([ill(9, clear(.mistake, 9))]) == Wellbeing(), "as if it was never said")
        #expect(status([said(0, .ill)]).isIll, "without a report to clear")
        #expect(status([said(1, .ill)]).isIll && status([said(9, .ill), said(0, .fine)]).isIll)
        #expect(!status([said(5, .ill), ill(5, hour: 8, clear(.passed, 4))]).isIll)
        #expect(status([said(5, .ill), ill(5, hour: 8, clear(.passed, 4))]).needsEasyDay)
        let passed = ill(0, hour: 8, clear(.passed, 0, hour: 12))
        #expect(!status([passed, said(0, .ill, hour: 8)]).isIll)
        #expect(status([passed, said(0, .ill, hour: 18)]).isIll, "ill again in the evening")
    }

    /// Three days or more take three easy days and a short first run.
    @Test func moreEasyDaysAfterBeingIllForDays() {
        let long = ill(8, clear(.passed, 5))
        #expect(status([ill(7, clear(.passed, 5))]).easyDaysLeft == 1)
        #expect(!status([ill(7, clear(.passed, 5))]).isFirstRunShort)
        #expect(status([long]).easyDaysLeft == 3 && status([long]).daysIll == 3)
        #expect(status([long]).isFirstRunShort && status([long]).isFirstDayBack)
        let second = status([long], runs: [run(4, 3)])
        #expect(second.easyDaysLeft == 2 && !second.isFirstRunShort && !second.isFirstDayBack)
        #expect(!status([long], runs: [run(4, 3), run(3, 5), run(1, 5)]).needsEasyDay)
        // A hard run is none of them.
        #expect(status([long], runs: [run(4, 3), run(3, 5), run(1, 5, .quality)]).easyDaysLeft == 1)
        // Two reports are one time of being ill, and the days that nobody knows in between are part of it.
        #expect(status([ill(8, clear(.passed, 5)), ill(6, clear(.passed, 5))]).daysIll == 3)
        #expect(status([ill(9, clear(.passed, 0))]).daysIll == 9 && status([ill(9)]).daysIll == 10)
        // A day that felt fine isn't, unless they never said that it had passed.
        #expect(status([ill(3, clear(.passed, 0)), said(2, .fine)]).easyDaysLeft == 1)
        #expect(status([ill(4, clear(.passed, 0)), said(3, .fine), ill(1, clear(.passed, 0))]).daysIll == 3)
        // Another time that was short takes nothing from the easy days that are left.
        #expect(status([long, ill(3, clear(.passed, 2))]).easyDaysLeft == 3)
    }

    @Test func theLatestFeelOfADayCounts() {
        #expect(status([said(0, .tired, hour: 7), said(0, .fine, hour: 9)]).feel == .fine)
        #expect(status([said(0, .fine), said(0, .tired)]).feel == .tired, "the careful one of two")
        #expect(status([said(1, .fine)]).feel == nil, "yesterday's is never used")
    }

    /// Clearing what the phone shows never clears what the watch reported meanwhile.
    @Test func eachReportIsClearedByItself() {
        let phone = clear(.passed, 1)
        #expect(status([ill(3, hour: 9, phone), ill(3, hour: 8, by: "watch")]).isIll)
        #expect(!status([ill(3, hour: 9, phone), ill(3, hour: 8, by: "watch", phone)]).isIll)
        let doctor = clear(.doctor, 1)
        #expect(
            status([emergency(3, doctor), emergency(3, hour: 8, by: "watch")]).emergencies == [.chestPain])
        #expect(status([emergency(3, doctor), emergency(2, by: "watch")]).emergencies == [.chestPain])
    }

    @Test func anEmergencyLastsUntilADoctorSaysOK() {
        #expect(status([emergency(0)]).emergencies == [.chestPain])
        #expect(status([emergency(50), said(0, .fine)]).emergencies == [.chestPain], "fine isn't enough")
        #expect(status([emergency(5, clear(.passed, 3))]).emergencies == [.chestPain])
        #expect(status([emergency(5, clear(.doctor, 3))]).emergencies.isEmpty)
        // Still nothing on the day itself.
        let sameDay = status([emergency(0, clear(.doctor, 0))])
        #expect(sameDay.emergencies == [.chestPain] && sameDay.isCleared)
        // Then one easy day.
        #expect(status([emergency(5, clear(.doctor, 3))]).needsEasyDay)
        #expect(status([emergency(5, clear(.doctor, 3))], runs: [run(4, 5)]).needsEasyDay)
        #expect(!status([emergency(5, clear(.doctor, 3))], runs: [run(1, 5)]).needsEasyDay)
    }

    /// It is a training day for everything else.
    @Test func aWalkIsNeverTheEasyDay() {
        let yesterday = today.adding(days: -1)
        var training = log()
        training.add(walks: [Walk(id: "walk", day: yesterday, minutes: 180)], config: TrainingConfig())
        #expect(training[yesterday]?.isTraining == true)
        for day in [ill(5, clear(.passed, 4)), emergency(5, clear(.doctor, 3))] {
            #expect(WellbeingLog(days: [day]).status(on: today, training: training).easyDaysLeft == 1)
            var withRun = training
            withRun.add(runs: [run(1, 5)], config: TrainingConfig())
            #expect(!WellbeingLog(days: [day]).status(on: today, training: withRun).needsEasyDay)
        }
    }

    @Test func aDoctorCanAllowOnlyEasyDays() {
        func only(_ daysAgo: Int, since: Int, _ cleared: Report.Clearing? = nil) -> WellbeingDay {
            var day = emergency(daysAgo, cleared)
            day.emergencies[.chestPain]![0].easyOnlySince = today.adding(days: -since)
            return day
        }
        let first = status([only(5, since: 3)])
        #expect(first.emergencies.isEmpty && first.isEasyOnly && first.wasEmergency)
        // It has no end of its own, however many easy days there were.
        let later = status([only(50, since: 48)], runs: (1...9).map { run($0, 5) })
        #expect(later.isEasyOnly && !later.needsEasyDay)
        // A copy that doesn't know the answer changes nothing, and neither does another sign's.
        #expect(status([only(5, since: 3), emergency(5)]).isEasyOnly)
        #expect(status([only(5, since: 3), emergency(2)]).emergencies == [.chestPain])
        // Still nothing on the day itself.
        #expect(status([only(0, since: 0)]).emergencies == [.chestPain])
        // Everything is allowed again, and the easy day was one of those.
        let over = status([only(9, since: 7, clear(.doctor, 1))], runs: [run(3, 5)])
        #expect(!over.isEasyOnly && !over.needsEasyDay && over.emergencies.isEmpty)
    }

    /// Nobody knows how hard a class was, so it isn't the easy day.
    @Test func anotherSportIsNoEasyDay() {
        var training = log([])
        let config = TrainingConfig()
        training.add(
            others: [OtherWorkout(id: "class", day: today.adding(days: -1), minutes: 16)], config: config)
        func status(_ day: WellbeingDay) -> Wellbeing {
            WellbeingLog(days: [day]).status(on: today, training: training)
        }
        let back = status(emergency(5, clear(.doctor, 3)))
        #expect(back.needsEasyDay && back.wasEmergency)
        #expect(status(ill(5, clear(.passed, 4))).needsEasyDay)
        // A run on that day is one, whatever came with it.
        training.add(runs: [run(1, 5)], config: config)
        #expect(!status(emergency(5, clear(.doctor, 3))).needsEasyDay)
    }

    /// The easy day has to have been one. Until then no race comes, and nothing hard.
    @Test(arguments: [RunKind.quality, .long, .race])
    func aHardRunIsNoEasyDay(kind: RunKind) {
        for day in [emergency(5, clear(.doctor, 3)), ill(5, clear(.passed, 4))] {
            #expect(status([day], runs: [run(1, 5, kind)]).needsEasyDay)
            #expect(status([day], runs: [run(2, 5, kind)]).wasEmergency == !day.emergencies.isEmpty)
            #expect(!status([day], runs: [run(2, 5, kind), run(1, 5)]).needsEasyDay)
        }
    }

    @Test func aMistapCountsOnlyAtOnce() {
        #expect(status([emergency(0, clear(.mistake, 0, hour: 9.1))]) == Wellbeing())
        #expect(status([emergency(0), emergency(0, clear(.mistake, 0, hour: 9.1))]) == Wellbeing())
        for late in [clear(.mistake, 0, hour: 9.2), clear(.mistake, 0, hour: 8.9)] {
            #expect(status([emergency(0, late)]).emergencies == [.chestPain])
        }
        #expect(status([emergency(3, clear(.mistake, 2))]).emergencies == [.chestPain])
    }

    /// Correcting a mis-tap leaves an older report and its OK as they were.
    @Test func aDoctorsOKSurvivesALaterMistap() {
        let real = emergency(5, clear(.doctor, 3))
        let slip = emergency(1, clear(.mistake, 1, hour: 9.1))
        #expect(status([real, slip]) == status([real]))
        #expect(status([real, slip]).emergencies.isEmpty)
        // One report, taken back too late on one device and cleared by a doctor on the other.
        let both = [emergency(5, clear(.mistake, 2)), emergency(5, clear(.doctor, 3))]
        #expect(status(both).emergencies.isEmpty)
    }
}
