import Foundation
import RunPlan
import WorkoutKit

/// The one WorkoutKit call that exists only on the watch.
func openInWorkoutApp(_ spec: RunSpec, id: UUID) async throws {
    try await WorkoutPlan(spec, id: id).openInWorkoutApp()
}
