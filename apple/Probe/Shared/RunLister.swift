import Foundation
import RunPlan
import WorkoutKit

/// Lists runs in the Workout app ahead of time. Both devices can try it.
struct RunLister: Sendable {
    /// Needed later to remove the same run.
    struct Listed: Sendable {
        var plan: WorkoutPlan
        var date: DateComponents
    }

    /// nil when allowed, or the reason why not.
    func askForAccess() async -> String? {
        guard WorkoutScheduler.isSupported else { return "This device can't list runs" }
        return switch await WorkoutScheduler.shared.requestAuthorization() {
        case .authorized: nil
        case .denied: "Not allowed. Turn it on in Settings, under this app"
        case .restricted: "Restricted on this device"
        case .notDetermined: "Not answered yet"
        @unknown default: "Unknown answer from the system"
        }
    }

    func list(_ spec: RunSpec, in minutes: Int = 60) async throws -> Listed {
        let id = UUID()
        let plan = try WorkoutPlan(spec, id: id)
        let date = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: Date().addingTimeInterval(Double(minutes) * 60))
        IssuedPlans.add(id)
        await WorkoutScheduler.shared.schedule(plan, at: date)
        return Listed(plan: plan, date: date)
    }

    func remove(_ listed: Listed) async {
        await WorkoutScheduler.shared.remove(listed.plan, at: listed.date)
    }

    /// `schedule` reports no error, so ask what is really listed.
    func count() async -> Int {
        await WorkoutScheduler.shared.scheduledWorkouts.count
    }

    /// Removes this app's runs. Other apps' runs stay.
    func removeAll() async {
        await WorkoutScheduler.shared.removeAllWorkouts()
    }
}
