import Foundation
import HealthKit
import Observation

/// Counts how often Health woke the app in the background. Counts only: what changed isn't read.
@MainActor @Observable
final class WakeUps {
    struct Log: Codable {
        var since = Date()
        var counts: [String: Int] = [:]
        var last: Date?
    }

    private(set) var log: Log
    private(set) var problem: String?
    private var isRunning = false
    private static let key = "wakeUps"
    private static let allowedKey = "askedForHealth"

    static let kinds: [(name: String, type: HKSampleType)] = [
        ("Workouts", .workoutType()),
        ("Heart rate", HealthReader.heartRate),
        ("Beats", HealthReader.beats),
        ("Sleep", HealthReader.sleep),
    ]

    var total: Int { log.counts.values.reduce(0, +) }

    init() {
        let data = UserDefaults.standard.data(forKey: Self.key) ?? Data()
        log = (try? JSONDecoder().decode(Log.self, from: data)) ?? Log()
    }

    /// Call at every launch: Health only wakes an app whose queries are set up by then.
    func resume(_ health: HealthReader) {
        if UserDefaults.standard.bool(forKey: Self.allowedKey) { start(health) }
    }

    /// Call once Health access has been asked for.
    func start(_ health: HealthReader) {
        UserDefaults.standard.set(true, forKey: Self.allowedKey)
        guard !isRunning else { return }
        isRunning = true
        save()
        for (name, type) in Self.kinds {
            health.store.execute(observer(for: type, named: name))
            Task {
                do {
                    try await health.store.enableBackgroundDelivery(for: type, frequency: .immediate)
                } catch {
                    problem = "\(name): \(plainWords(error))"
                }
            }
        }
    }

    func reset() {
        log = Log()
        save()
    }

    // Health calls the handler on its own queue. Built outside the main actor, or Swift would
    // assume it runs there and stop the app.
    private nonisolated func observer(for type: HKSampleType, named name: String) -> HKObserverQuery {
        HKObserverQuery(sampleType: type, predicate: nil) { @Sendable _, done, error in
            nonisolated(unsafe) let done = done
            let failed = error != nil
            Task { @MainActor in
                if !failed { self.woken(by: name) }
                // Health stops waking an app that doesn't answer three times.
                done()
            }
        }
    }

    /// The query also fires when the app is open. Only wake-ups in the background count.
    private func woken(by name: String) {
        guard Platform.isInBackground else { return }
        log.counts[name, default: 0] += 1
        log.last = Date()
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(log), forKey: Self.key)
    }
}
