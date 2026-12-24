import Core
import RunPlan

extension RunSpec {
    /// The run of a pick, for whatever runs it. `nil` if the pick isn't a run with a distance or steps.
    ///
    /// The distance is in the user's unit and never longer than the pick says. A race keeps its own.
    public init?(_ workout: Core::Workout, unit: Core::DistanceUnit) {
        guard workout.kind.isRun, let run = workout.run, !run.blocks.isEmpty else { return nil }
        let ceiling = workout.maxHeartRate.map { HeartRateLimit(ceiling: $0) }

        func step(_ step: RunDetails.Step) -> Step {
            let goal: Goal =
                switch step.length {
                case .km(let km) where workout.kind == .race: .distance(km, .kilometers)
                case .km(let km): .distance(unit.amount(ofKm: km), unit == .km ? .kilometers : .miles)
                case .seconds(let seconds): .time(seconds: Double(seconds))
                case .tap: .open
                }
            // Hard parts are meant to go over it, and walking breaks bring it down.
            let hasLimit = step.kind == .run || step.kind == .easy
            return Step(name: step.kind.name, goal: goal, heartRate: hasLimit ? ceiling : nil)
        }
        func isCalm(_ block: RunDetails.Block?) -> Bool {
            block?.repeats == 1 && block?.steps.count == 1 && block?.steps[0].kind == .easy
        }

        var blocks = run.blocks
        var warmUp: Step?
        var coolDown: Step?
        if blocks.count > 1, isCalm(blocks.first) { warmUp = step(blocks.removeFirst().steps[0]) }
        if blocks.count > 1, isCalm(blocks.last) { coolDown = step(blocks.removeLast().steps[0]) }
        self.init(
            title: workout.title, place: .outdoor, warmUp: warmUp,
            blocks: blocks.map { block in
                Block(
                    repeats: block.repeats,
                    steps: block.steps.map {
                        Part($0.kind == .walk || $0.kind == .easy ? .recovery : .work, step($0))
                    })
            }, coolDown: coolDown)
    }
}

extension Core::DistanceUnit {
    /// Rounded down to a hundredth, so that rounding never breaks a cap.
    fileprivate func amount(ofKm km: Double) -> Double {
        // The nudge keeps 2.5 miles from becoming 2.49.
        ((km / (self == .km ? 1 : 1.609344)) * 100 + 1e-6).rounded(.down) / 100
    }
}

extension RunDetails.Step.Kind {
    fileprivate var name: String {
        switch self {
        case .run: "Run"
        case .hard: "Hard"
        case .easy: "Easy"
        case .walk: "Walk"
        }
    }
}
