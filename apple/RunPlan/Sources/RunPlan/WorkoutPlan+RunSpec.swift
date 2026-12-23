import Foundation
import HealthKit
import WorkoutKit

/// WorkoutKit stops the app when a goal is zero or a block repeats zero times, so everything
/// is checked first and a bad run becomes an error instead.
public enum RunPlanError: Error, Equatable {
    case noSteps
    case repeatsBelowOne
    case goalNotAboveZero
    case heartRateLimitOutOfOrder
    /// WorkoutKit itself says it doesn't support this goal or alert.
    case notSupported
}

extension WorkoutPlan {
    /// `id` comes back on the finished workout, so keep it with the planned session.
    public init(_ spec: RunSpec, id: UUID) throws(RunPlanError) {
        self.init(.custom(try CustomWorkout(spec)), id: id)
    }
}

extension CustomWorkout {
    init(_ spec: RunSpec) throws(RunPlanError) {
        guard !spec.blocks.isEmpty else { throw .noSteps }
        let location: HKWorkoutSessionLocationType =
            switch spec.place {
            case .outdoor: .outdoor
            case .indoor: .indoor
            }
        var blocks: [IntervalBlock] = []
        for block in spec.blocks {
            guard !block.steps.isEmpty else { throw .noSteps }
            guard block.repeats >= 1 else { throw .repeatsBelowOne }
            var steps: [IntervalStep] = []
            for part in block.steps {
                let purpose: IntervalStep.Purpose =
                    switch part.kind {
                    case .work: .work
                    case .recovery: .recovery
                    }
                steps.append(IntervalStep(purpose, step: try workoutStep(part.step, at: location)))
            }
            blocks.append(IntervalBlock(steps: steps, iterations: block.repeats))
        }
        self.init(
            activity: .running,
            location: location,
            displayName: spec.title,
            warmup: try spec.warmUp.map { step throws(RunPlanError) in try workoutStep(step, at: location) },
            blocks: blocks,
            cooldown: try spec.coolDown.map { step throws(RunPlanError) in try workoutStep(step, at: location)
            }
        )
    }
}

/// The lower end of the alert when a run only has a ceiling. WorkoutKit has no "stay under"
/// alert for heart rate, and nobody runs below this.
let lowestHeartRate = 40

private func workoutStep(
    _ step: RunSpec.Step, at location: HKWorkoutSessionLocationType
) throws(RunPlanError) -> WorkoutStep {
    let goal: WorkoutGoal
    switch step.goal {
    case .distance(let amount, let unit):
        guard amount > 0, amount.isFinite else { throw .goalNotAboveZero }
        goal = .distance(amount, unit.unitLength)
    case .time(let seconds):
        guard seconds > 0, seconds.isFinite else { throw .goalNotAboveZero }
        goal = .time(seconds, .seconds)
    case .open:
        goal = .open
    }
    guard CustomWorkout.supportsGoal(goal, activity: .running, location: location) else {
        throw .notSupported
    }

    var alert: HeartRateRangeAlert?
    if let limit = step.heartRate {
        let floor = limit.floor ?? lowestHeartRate
        guard floor > 0, floor < limit.ceiling else { throw .heartRateLimitOutOfOrder }
        let range = HeartRateRangeAlert.heartRate(Double(floor)...Double(limit.ceiling))
        guard CustomWorkout.supportsAlert(range, activity: .running, location: location) else {
            throw .notSupported
        }
        alert = range
    }
    return WorkoutStep(goal: goal, alert: alert, displayName: step.name)
}

extension RunSpec.DistanceUnit {
    fileprivate var unitLength: UnitLength {
        switch self {
        case .meters: .meters
        case .kilometers: .kilometers
        case .miles: .miles
        }
    }
}
