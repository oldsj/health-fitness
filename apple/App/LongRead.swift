import BackgroundTasks
import Foundation

/// Lets the past go on coming in after the user leaves the app. Only right after a tap that asked for it: iOS starts
/// it for nothing else. The system shows how far it is, and the user can stop it there.
///
/// It is only more time for `AppModel`, which reads in the foreground without it too. It doesn't work in the
/// simulator. The other long task of iOS, `BGProcessingTask`, runs while the phone lies unused, and then it is
/// locked and Health can't be read.
@MainActor
final class LongRead {
    /// Info.plist allows everything under "<bundle ID>.history.".
    private static let id = "\(Bundle.main.bundleIdentifier ?? "").history.older"
    /// iOS closes an app that registers one twice.
    private var isRegistered = false
    private var isWanted = false
    private var task: BGContinuedProcessingTask?
    /// The user or the system ended it early.
    var onStop: () -> Void = {}

    /// While it is, the app can read in the background.
    var isRunning: Bool { task != nil }

    func begin() {
        guard !isWanted else { return }
        isWanted = true
        if !isRegistered {
            isRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.id, using: .main) {
                [weak self] task in
                nonisolated(unsafe) let task = task
                MainActor.assumeIsolated { self?.take(task) }
            }
        }
        guard isRegistered else { return }
        let request = BGContinuedProcessingTaskRequest(
            identifier: Self.id, title: "Reading your history", subtitle: "From Apple Health")
        // Without it, reading goes on whenever the app is open.
        Task { try? await BGTaskScheduler.shared.submitTaskRequest(request) }
    }

    private func take(_ new: BGTask) {
        guard isWanted, task == nil, let new = new as? BGContinuedProcessingTask else {
            return new.setTaskCompleted(success: true)
        }
        task = new
        new.progress.totalUnitCount = 1_000
        new.expirationHandler = { [weak self] in
            Task { @MainActor in
                guard let self, self.task != nil else { return }
                self.end(isDone: false)
                self.onStop()
            }
        }
    }

    /// - Parameter share: Of all the days there are. It never goes back.
    func show(_ share: Double, backTo month: String?) {
        guard let task else { return }
        task.progress.completedUnitCount = max(task.progress.completedUnitCount, Int64(share * 1_000))
        task.updateTitle(task.title, subtitle: month.map { "Back to \($0)" } ?? task.subtitle)
    }

    func end(isDone: Bool) {
        guard isWanted else { return }
        isWanted = false
        guard let task else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.id) }
        self.task = nil
        if !isDone { task.updateTitle(task.title, subtitle: "Goes on when you open the app") }
        task.setTaskCompleted(success: isDone)
    }
}
