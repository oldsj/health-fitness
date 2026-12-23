import Foundation
import HealthKit
import Testing
import WorkoutKit

@testable import RunPlan

private let intervals = RunSpec(
    title: "Short and fast",
    place: .outdoor,
    warmUp: .init(name: "Warm up", goal: .time(seconds: 600), heartRate: .init(ceiling: 145)),
    blocks: [
        .init(
            repeats: 5,
            steps: [
                .init(.work, .init(name: "Fast", goal: .distance(400, .meters))),
                .init(.recovery, .init(name: "Slow", goal: .time(seconds: 90))),
            ])
    ],
    coolDown: .init(goal: .open)
)

private func custom(_ plan: WorkoutPlan) throws -> CustomWorkout {
    guard case .custom(let workout) = plan.workout else { throw RunPlanError.notSupported }
    return workout
}

@Test func anEasyRunHasItsDistanceAndHeartRateLimit() throws {
    let id = UUID()
    let spec = RunSpec(
        title: "Easy run", place: .outdoor, goal: .distance(4, .miles), heartRate: .init(ceiling: 142))
    let plan = try WorkoutPlan(spec, id: id)
    let workout = try custom(plan)

    #expect(plan.id == id)
    #expect(workout.activity == .running)
    #expect(workout.location == .outdoor)
    #expect(workout.displayName == "Easy run")
    #expect(workout.warmup == nil && workout.cooldown == nil)
    let step = try #require(workout.blocks.first?.steps.first)
    #expect(step.purpose == .work)
    #expect(step.step.goal == .distance(4, .miles))
    #expect(step.step.alert as? HeartRateRangeAlert == .heartRate(40...142))
}

@Test func intervalsKeepTheirOrderRepeatsAndNames() throws {
    let workout = try custom(WorkoutPlan(intervals, id: UUID()))

    #expect(workout.warmup?.goal == .time(600, .seconds))
    #expect(workout.warmup?.displayName == "Warm up")
    #expect(workout.warmup?.alert as? HeartRateRangeAlert == .heartRate(40...145))
    #expect(workout.blocks.map(\.iterations) == [5])
    let steps = try #require(workout.blocks.first?.steps)
    #expect(steps.map(\.purpose) == [.work, .recovery])
    #expect(steps.map(\.step.goal) == [.distance(400, .meters), .time(90, .seconds)])
    #expect(steps.map(\.step.displayName) == ["Fast", "Slow"])
    #expect(steps.allSatisfy { $0.step.alert == nil })
    #expect(workout.cooldown?.goal == .open)
    #expect(intervals.allSteps.count == 12)
}

@Test func thePlanSurvivesAppleSavingAndReadingIt() throws {
    let plan = try WorkoutPlan(intervals, id: UUID())
    let back = try WorkoutPlan(from: plan.dataRepresentation)
    #expect(back == plan)
    #expect(back.id == plan.id)
}

@Test func theSpecSurvivesBeingSentToTheWatch() throws {
    let data = try JSONEncoder().encode(intervals)
    #expect(try JSONDecoder().decode(RunSpec.self, from: data) == intervals)
}

/// WorkoutKit crashes on some of these, so each has to be caught first.
@Test(arguments: [
    (RunSpec(title: "", place: .indoor, blocks: []), RunPlanError.noSteps),
    (RunSpec(title: "", place: .indoor, blocks: [.init(steps: [])]), .noSteps),
    (
        RunSpec(
            title: "", place: .indoor, blocks: [.init(repeats: 0, steps: [.init(.work, .init(goal: .open))])]),
        .repeatsBelowOne
    ),
    (RunSpec(title: "", place: .outdoor, goal: .distance(0, .kilometers)), .goalNotAboveZero),
    (RunSpec(title: "", place: .outdoor, goal: .distance(.nan, .miles)), .goalNotAboveZero),
    (RunSpec(title: "", place: .outdoor, goal: .time(seconds: -1)), .goalNotAboveZero),
    (
        RunSpec(title: "", place: .outdoor, goal: .open, heartRate: .init(floor: 150, ceiling: 150)),
        .heartRateLimitOutOfOrder
    ),
    (
        RunSpec(title: "", place: .outdoor, goal: .open, heartRate: .init(ceiling: 0)),
        .heartRateLimitOutOfOrder
    ),
])
func aBadRunIsAnErrorAndNotACrash(spec: RunSpec, expected: RunPlanError) {
    #expect(throws: expected) { try WorkoutPlan(spec, id: UUID()) }
}
