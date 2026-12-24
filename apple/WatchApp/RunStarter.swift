import Foundation
import RunPlan
import WorkoutKit

/// What runs a planned run after Start. It is the one place that knows who does: Apple's Workout app for
/// now, and later a recorder of our own, which takes its place in `WatchModel.starter`.
///
/// Whoever runs it has to put `id` on the finished workout, where `HealthKitSource` reads it as `planID`.
/// The run is matched to its pick by it.
@MainActor
protocol RunStarter {
    /// Shown while the run is on.
    var whileRunning: String { get }
    /// What the user does instead if `start` throws.
    var byHand: String { get }

    func start(_ run: RunSpec, id: UUID) async throws
}

/// Hands the run to Apple's Workout app, which records it.
struct WorkoutAppStarter: RunStarter {
    let whileRunning = "The Workout app has it."
    let byHand = "Start an outdoor run in Workout"

    func start(_ run: RunSpec, id: UUID) async throws {
        try await WorkoutPlan(run, id: id).openInWorkoutApp()
    }
}
