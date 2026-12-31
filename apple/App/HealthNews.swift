import HealthKit
import UIKit

/// Health says when something new is in it, and wakes the app in the background for that. It doesn't say what.
///
/// It is only a hint. The system decides when it wakes the app, and whether at all, so opening the app always
/// reads. It doesn't work in the simulator's background.
@MainActor
final class HealthNews {
    /// What the pick is made from. HRV and its beats come in all day long, so they wake the app once an hour at most.
    private static let kinds: [(type: HKSampleType, often: HKUpdateFrequency)] = [
        (.workoutType(), .immediate), (HKCategoryType(.sleepAnalysis), .immediate),
        (HKQuantityType(.heartRateVariabilitySDNN), .hourly), (HKSeriesType.heartbeat(), .hourly),
    ]
    /// It would wake the app every hour, day and night, and the pick needs only that of the last night and of a
    /// workout. Those come in with the sleep, the beats and the workout. What is late is read with the next news,
    /// on opening, or when the watch asks because last night is still missing. An earlier version asked for it, and
    /// Health remembers that.
    private static let silent = HKQuantityType(.heartRate)

    /// Reads it. Health stops waking an app that doesn't answer three times, so this has to come back also if
    /// Health can't be read.
    var onNews: () async -> Void = {}
    private let store = HKHealthStore()
    private var running: [HKSampleType: HKObserverQuery] = [:]
    /// Those that had an error. Apple doesn't say whether they still listen.
    private var failed: Set<HKSampleType> = []

    init() {
        // The app can still be running when the user unlocks the phone.
        NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.failed.isEmpty else { return }
                self.start()
            }
        }
    }

    /// Call it at every launch, because Health only wakes an app that asks by then, and again once the user was
    /// asked for access. It never asks them. A kind they weren't asked about is an error and starts the next time.
    /// So does one with any other error, such as on a locked phone, but until then it stays: it may still listen.
    func start() {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        if running.isEmpty { Task { try? await store.disableBackgroundDelivery(for: Self.silent) } }
        for (type, often) in Self.kinds where running[type] == nil || failed.contains(type) {
            running[type].map(store.stop)
            failed.remove(type)
            let query = observer(of: type, isRare: often == .immediate)
            running[type] = query
            store.execute(query)
            Task { try? await store.enableBackgroundDelivery(for: type, frequency: often) }
        }
    }

    // Health calls the handler on its own queue. Built outside the main actor, or Swift would assume it runs there
    // and stop the app.
    private nonisolated func observer(of type: HKSampleType, isRare: Bool) -> HKObserverQuery {
        HKObserverQuery(sampleType: type, predicate: nil) { @Sendable query, done, error in
            nonisolated(unsafe) let done = done
            let wasNeverAsked = (error as? HKError)?.code == .errorAuthorizationNotDetermined
            Task { @MainActor in
                if error != nil {
                    // Another one may have taken its place by now.
                    if self.running[type] === query {
                        if wasNeverAsked {
                            self.running.removeValue(forKey: type).map(self.store.stop)
                        } else {
                            self.failed.insert(type)
                        }
                    }
                } else if isRare || UIApplication.shared.applicationState == .background {
                    await self.onNews()
                }
                done()
            }
        }
    }
}

/// Some time for the app in the background. The system closes an app that goes on after it.
@MainActor
final class BackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid
    private(set) var isOver = false

    /// - Parameter onOver: Ends what is going on. It has a few seconds.
    init(_ onOver: @escaping @MainActor () -> Void = {}) {
        task = UIApplication.shared.beginBackgroundTask { [weak self] in
            onOver()
            self?.end()
        }
    }

    func end() {
        isOver = true
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
