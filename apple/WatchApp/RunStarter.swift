import Core
import Foundation
import RunFollowing
import RunPlan
import RunRecorder
import WorkoutKit

/// What runs a planned run after Start: our own recorder, or Apple's Workout app if this one can't save to
/// Health.
///
/// Whoever runs it has to put `id` on the finished workout, where `HealthKitSource` reads it as `planID`.
/// The run is matched to its pick by it.
@MainActor
protocol RunStarter {
    /// Shown while the run is on, if it isn't on our own screens.
    var whileRunning: String { get }
    /// What the user does instead if `start` throws.
    var byHand: String { get }

    /// - Parameter id: `nil` for a race on a day without a pick, and for a run without a plan.
    func start(_ workout: Core::Workout, unit: Core::DistanceUnit, isIndoor: Bool, id: UUID?) async throws
    /// A run without a plan or a pick. It only says when it reaches today's limit, and on an easy one when the
    /// heart rate is too high.
    func start(_ run: OwnWorkouts.Run, unit: Core::DistanceUnit, isIndoor: Bool) async throws
}

/// Hands the run to Apple's Workout app, which records it.
struct WorkoutAppStarter: RunStarter {
    let whileRunning = "The Workout app has it."
    let byHand = "Start a run in Workout"

    func start(_ workout: Core::Workout, unit: Core::DistanceUnit, isIndoor: Bool, id: UUID?) async throws {
        guard var run = RunSpec(workout, unit: unit) else { throw NotStarted() }
        if isIndoor { run.place = .indoor }
        try await WorkoutPlan(run, id: id ?? UUID()).openInWorkoutApp()
    }

    /// There is nothing to hand over, so the user starts it there.
    func start(_ run: OwnWorkouts.Run, unit: Core::DistanceUnit, isIndoor: Bool) async throws {
        throw NotStarted()
    }
}

#if DEBUG
    /// The test copy on a real watch. A run in the Workout app would be a real one in Health.
    struct NoStarter: RunStarter {
        let whileRunning = ""
        let byHand = "No runs in the test copy"

        func start(
            _ workout: Core::Workout, unit: Core::DistanceUnit, isIndoor: Bool, id: UUID?
        ) async throws {
            throw NotStarted()
        }
        func start(_ run: OwnWorkouts.Run, unit: Core::DistanceUnit, isIndoor: Bool) async throws {
            throw NotStarted()
        }
    }
#endif

/// Records it here.
struct RecorderStarter: RunStarter {
    let recorder: Recorder
    /// In the simulator, an invented run at this many times the speed. Nothing goes to Health.
    var replaySpeed: Double?
    private let workoutApp = WorkoutAppStarter()

    init(_ recorder: Recorder, replaySpeed: Double? = nil) {
        self.recorder = recorder
        self.replaySpeed = replaySpeed
    }

    var whileRunning: String { workoutApp.whileRunning }
    var byHand: String { workoutApp.byHand }

    func start(_ workout: Core::Workout, unit: Core::DistanceUnit, isIndoor: Bool, id: UUID?) async throws {
        guard let script = RunScript(workout, pickID: id, unit: unit, isIndoor: isIndoor) else {
            throw NotStarted()
        }
        try await record(script) {
            try await workoutApp.start(workout, unit: unit, isIndoor: isIndoor, id: id)
        }
    }

    func start(_ run: OwnWorkouts.Run, unit: Core::DistanceUnit, isIndoor: Bool) async throws {
        let script = RunScript(
            title: "Run", unit: unit, isIndoor: isIndoor, mostKm: run.mostKm, maxHeartRate: run.maxHeartRate,
            parts: [])
        try await record(script) {
            try await workoutApp.start(run, unit: unit, isIndoor: isIndoor)
        }
    }

    /// - Parameter instead: What to do if this app may not save it to Health.
    private func record(_ script: RunScript, orElse instead: () async throws -> Void) async throws {
        #if DEBUG && targetEnvironment(simulator)
            if let replaySpeed { return await recorder.replay(script, timesFaster: replaySpeed) }
        #endif
        await recorder.start(script)
        switch recorder.phase {
        case .failed(.healthRefused):
            recorder.done()
            // A stop or other news may have come while the watch asked for access.
            guard !recorder.mustStop(), !recorder.endsSteps(), recorder.mayStart() else { throw NotStarted() }
            try await instead()
        case .failed(.notStarted), .idle:
            recorder.done()
            throw NotStarted()
        default: break
        }
    }
}

private struct NotStarted: Error {}
