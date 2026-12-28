import Foundation
import Testing

@testable import Core

/// The invented people of docs/vo2max.md. Day 0 is a Monday. Unless a test says otherwise,
/// they rest at 55 beats, reach 180, and walk at 5.6 km/h.
@Suite struct VO2ReportTests {
    static let start = LocalDate("2026-01-05")!
    var random = SeededRandom(11)

    private func date(_ day: Int) -> LocalDate { Self.start.adding(days: day) }

    private mutating func noise(_ spread: Double) -> Double {
        let (a, b) = (Double.random(in: 1e-9...1, using: &random), Double.random(in: 0...1, using: &random))
        return spread * (-2 * log(a)).squareRoot() * cos(2 * .pi * b)
    }

    private func workout(
        _ day: Int, _ hour: Double, _ heartRate: Double?, kmh: Double = 5.6, _ kind: VO2WorkoutKind = .walk,
        apple: Double? = 44, change: (inout VO2Conditions) -> Void = { _ in }
    ) -> VO2Workout {
        var conditions = VO2Conditions(
            kind: kind, day: date(day), startHour: hour, isOutdoor: true, minutes: 40, speed: kmh / 3.6,
            hoursSinceWorkout: 20, temperature: 9, climb: 6, netClimb: 0, stoppedShare: 0.02,
            heartRateCoverage: 1)
        change(&conditions)
        return VO2Workout(
            id: "\(kind) \(day) \(hour)", conditions: conditions, heartRate: heartRate, appleValue: apple)
    }

    /// Five a week, at a heart rate that differs a little from day to day.
    private mutating func walks(
        _ days: Range<Int>, at hour: Double = 7, _ heartRate: Double = 97, spread: Double = 3,
        kmh: (Int) -> Double = { _ in 5.6 }
    ) -> [VO2Workout] {
        days.filter { $0 % 7 < 5 }.map {
            workout($0, hour + noise(0.3), heartRate + noise(spread), kmh: kmh($0))
        }
    }

    private func report(
        _ workouts: [VO2Workout], on day: Int, maximum: Double = 180, chosen: VO2Habit? = nil,
        saved: VO2Lines = VO2Lines()
    ) -> VO2Report {
        let resting = Dictionary(uniqueKeysWithValues: (-30...day).map { (date($0), 55.0) })
        return VO2Report(
            for: date(day), workouts: workouts,
            person: VO2Person(maximumHeartRate: maximum, restingHeartRates: resting, height: 1.75),
            chosen: chosen, saved: saved)
    }

    private func figure(_ report: VO2Report) throws -> VO2Figure { try #require(report.reading?.figure) }

    @Test mutating func morningWalkerAndShiftWorker() throws {
        let morning = walks(0..<90)
        let base = report(morning, on: 89)
        #expect(base.habit == VO2Habit(kind: .walk, startHour: 7))
        #expect(abs(try figure(base).value - 44) < 1.5)
        #expect(base.trend == .steady)

        // What was done under other conditions changes nothing, and says why.
        let others = [
            workout(83, 20, 112), workout(84, 10, 150, kmh: 10, .run),
            workout(85, 7.1, 108) { $0.temperature = 27 },
            workout(86, 7.1, 97) { $0.hoursSinceWorkout = 1 },
            workout(87, 7.1, 97) { $0.temperature = nil }, workout(88, 7.1, 97) { $0.climb = nil },
            workout(89, 7.1, nil),
        ]
        let mixed = report(morning + others, on: 89)
        #expect(mixed.reading == base.reading && mixed.habit == base.habit)
        #expect(
            others.map { mixed.verdicts[$0.id] } == [
                .otherTime, .otherKind, .tooWarm, .soonAfterWorkout, .unknownTemperature, .unknownClimb,
                .heartRateMissing,
            ])

        // Four walks a week at three changing times: no usual time, and less sure.
        let shifts = (0..<90).filter { [0, 2, 4, 5].contains($0 % 7) }.map { day in
            workout(day, [6.5, 14.5, 22][day / 7 % 3] + noise(0.3), 97 + noise(3))
        }
        let shift = report(shifts, on: 89)
        #expect(shift.habit == VO2Habit(kind: .walk, startHour: nil))
        #expect(try figure(shift).band >= 1.2 * figure(base).band)
    }

    @Test mutating func onlyRuns() throws {
        let runs = (0..<90).compactMap { day -> VO2Workout? in
            switch day % 7 {
            case 1, 3: workout(day, 18 + noise(0.3), 145 + noise(3), kmh: 9.6 + noise(0.2), .run, apple: nil)
            case 5: workout(day, 18 + noise(0.3), 165 + noise(3), kmh: 12.5, .run, apple: nil)
            default: nil
            }
        }
        let result = report(runs, on: 89)
        #expect(result.habit?.kind == .run && result.habit?.startHour == 18)
        let recent = runs.filter { $0.conditions.day > date(47) }
        #expect(
            recent.allSatisfy {
                result.verdicts[$0.id] == ($0.conditions.speed > 3.2 ? .unusualPace : .counts)
            })
        // Without Apple's values a run line uses the formula. A walk line has only its heart rate.
        #expect(try figure(result).levelSource == .formula)
        let bare = walks(0..<90).map {
            VO2Workout(id: $0.id, conditions: $0.conditions, heartRate: $0.heartRate, appleValue: nil)
        }
        #expect(report(bare, on: 89).answer == .heartRateOnly)
    }

    @Test func tooFewWorkouts() {
        let rare = report(stride(from: 5, to: 90, by: 15).map { workout($0, 9, 98) }, on: 89)
        #expect(rare.habit == nil && rare.answer == .nothing(.tooFewWorkouts))

        let days = [70, 71, 72, 73, 77, 78, 79, 80, 84, 85].map { workout($0, 7, 97) }
        #expect(report(Array(days.dropLast()), on: 85).reading == nil)
        #expect(report(days, on: 85).reading?.workouts == 10)
        // Fresh for two weeks, gray for one more, then gone.
        for (day, age) in [(99, VO2Answer.Age.fresh), (100, .gray), (106, .gray), (107, nil)] {
            guard case .figure(_, let found) = report(days, on: day).answer else {
                #expect(age == nil)
                continue
            }
            #expect(found == age)
        }
    }

    @Test mutating func newHabitStartsANewLine() throws {
        let all = walks(0..<100) + walks(100..<200, at: 12.5, 102)
        let result = report(all, on: 199)
        #expect(result.lines.map(\.habit.startHour) == [7, 12.5])
        #expect(result.lines.map(\.isCurrent) == [false, true])
        #expect(result.trend == .steady)
        // Each has its own level, so the five beats more at lunch don't look like a loss.
        let old = try #require(result.lines[0].parts.last?.last?.figure)
        #expect(abs(try figure(result).value - old.value) < 2.5)
        #expect(result.lines[0].parts.last!.last!.day < date(125))

        // Opened every few days, it gives the same lines as all at once.
        var saved = VO2Lines()
        for day in stride(from: 59, through: 199, by: 5) {
            saved =
                report(all.filter { $0.conditions.day <= date(day) }, on: day, saved: saved).saved
        }
        #expect(saved.lines.map(\.habit) == result.saved.lines.map(\.habit))

        // The user's choice wins, and the other is only offered.
        let morning = VO2Habit(kind: .walk, startHour: 7)
        let chosen = report(all, on: 199, chosen: morning)
        #expect(chosen.habit == morning && chosen.reading == nil)
        #expect(chosen.choices.first?.habit.startHour == 12.5)
    }

    @Test mutating func slowerWalksAreALossAndNotANewHabit() throws {
        let all = walks(0..<200, kmh: { 5.6 * (1 - 0.2 * min(max(Double($0 - 100) / 60, 0), 1)) })
        let before = report(all.filter { $0.conditions.day < date(100) }, on: 99)
        let after = report(all, on: 199, saved: before.saved)
        #expect(after.lines.count == 1)
        #expect(try figure(before).value - figure(after).value >= 6)
    }

    @Test mutating func resultsNeverDecideWhatCounts() {
        let all = walks(0..<100) + walks(100..<160, at: 12.5, 102) + [workout(159, 20, 110)]
        let base = report(all, on: 159)
        for change in [30.0, -30] {
            let other = report(
                all.map {
                    VO2Workout(
                        id: $0.id, conditions: $0.conditions, heartRate: $0.heartRate! + change,
                        appleValue: nil)
                }, on: 159)
            #expect(other.lines.map(\.habit) == base.lines.map(\.habit))
            #expect(other.choices == base.choices && other.verdicts == base.verdicts)
        }
    }

    @Test func realChangesShowAndOddOnesDoNot() throws {
        let even = (0..<90).filter { $0 % 7 < 5 }.map { workout($0, 7, 97) }
        let base = report(even, on: 89)
        func later(_ heartRate: Double) throws -> VO2Report {
            let more = (90..<132).filter { $0 % 7 < 5 }.map { workout($0, 7, heartRate) }
            let month = report(even + more, on: 117, saved: base.saved)
            #expect(try abs(figure(month).value - figure(base).value) >= 3)
            return report(even + more, on: 131, saved: base.saved)
        }
        #expect(try later(101).trend == .down)
        #expect(try later(93).trend == .up)

        for odd in [122.0, 77] {
            let one = report(even + [workout(89, 7, odd)], on: 89, saved: base.saved)
            #expect(try abs(figure(one).value - figure(base).value) < 0.5)
        }

        // Faster, at the heart rate which that speed should take.
        func cost(_ kmh: Double) -> Double { 7.35 + 5.97 * (kmh / 3.6) * (kmh / 3.6) / 1.75 }
        let heartRate = 55 + 42 * cost(6.2) / cost(5.6)
        let faster = (90..<132).filter { $0 % 7 < 5 }.map { workout($0, 7, heartRate, kmh: 6.2) }
        let fast = report(even + faster, on: 131, saved: base.saved)
        #expect(try abs(figure(fast).value / figure(base).value - 1) < 0.01)
    }

    @Test mutating func aWrongMaximumHardlyChangesTheMovement() throws {
        let all = walks(0..<90) + walks(90..<132, 101)
        let changes = try [170.0, 180, 190].map { maximum in
            let before = report(all.filter { $0.conditions.day < date(90) }, on: 89, maximum: maximum)
            let after = report(all, on: 131, maximum: maximum, saved: before.saved)
            return try figure(after).value / figure(before).value
        }
        #expect(changes.max()! - changes.min()! < 0.005)
    }

    @Test mutating func theLevelIsSetOnce() throws {
        let all = walks(0..<90)
        let base = report(all, on: 89)
        // What the app keeps is saved and read back. Then Apple's values rise, or are deleted.
        let saved = try JSONDecoder().decode(VO2Lines.self, from: JSONEncoder().encode(base.saved))
        for apple in [47.0, nil] {
            let changed = all.map {
                VO2Workout(
                    id: $0.id, conditions: $0.conditions, heartRate: $0.heartRate, appleValue: apple)
            }
            let after = report(changed, on: 89, saved: saved)
            #expect(after.reading?.figure == base.reading?.figure)
            #expect(after.reading?.appleValue.map { abs($0 - 47) < 1e-9 } == apple.map { _ in true })
        }
    }

    /// Whether our own line is shown depends on the scatter alone, not on a high or low result.
    @Test func unsteadyWorkoutsGiveApplesValues() throws {
        func every(_ beats: [Double], apple: Double?) -> VO2Report {
            let days = (0..<90).filter { $0 % 7 < 5 }
            return report(
                days.enumerated().map { workout($1, 7, beats[$0 % beats.count], apple: apple) }, on: 89)
        }
        for middle in [85.0, 97, 125] {
            let steady = every([0.95, 1, 1.05].map { 55 + (middle - 55) * $0 }, apple: 41)
            #expect(try #require(steady.reading).scatter < 0.12 && steady.reading?.figure != nil)

            let rough = every([0.8, 1, 1.2].map { 55 + (middle - 55) * $0 }, apple: 41)
            #expect(try #require(rough.reading).scatter > 0.12 && rough.reading?.figure == nil)
            guard case .tooUnsteady(let apple?) = rough.answer else {
                Issue.record("\(rough.answer)")
                continue
            }
            #expect(abs(apple - 41) < 1e-9)
        }
        #expect(every([80, 97, 114], apple: nil).answer == .tooUnsteady(apple: nil))
    }

    /// A line that is there stays through a slightly rougher time, and one that isn't doesn't start in it.
    @Test func theLineDoesNotComeAndGo() throws {
        func after(_ first: [Double]) throws -> VO2Reading {
            let days = (0..<120).filter { $0 % 7 < 5 }
            let rougher = [0.905, 1, 1.095]
            let last = report(
                days.enumerated().map { place, day in
                    let shares = day < 70 ? first : rougher
                    return workout(day, 7, 55 + 42 * shares[place % 3], apple: 41)
                }, on: 119)
            return try #require(last.reading)
        }
        let steady = try after([0.98, 1, 1.02])
        let rough = try after([0.7, 1, 1.3])
        #expect((0.12...0.16).contains(steady.scatter) && (0.12...0.16).contains(rough.scatter))
        #expect(steady.figure != nil && rough.figure == nil)
    }
}
