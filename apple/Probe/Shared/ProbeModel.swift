import Foundation
import Observation

#if os(watchOS)
    import RunRecorder
#endif

/// What every screen needs. Made once, at launch.
@MainActor @Observable
final class ProbeModel {
    let health = HealthReader()
    let lister = RunLister()
    let answers = Answers()
    let wakeUps = WakeUps()
    let connection = Connection()
    #if os(watchOS)
        let recorder = RecorderTest.recorder()
    #endif

    init() {
        connection.onAnswer = { [answers] in answers.add($0) }
        connection.onRemove = { [weak self] in
            Task { await self?.removeEverythingHere() }
        }
        connection.start()
        wakeUps.resume(health)
    }

    func allowHealth() async throws {
        try await health.askForAccess()
        wakeUps.start(health)
    }

    /// Saves an answer here, and on the watch also sends it to the phone.
    func record(_ test: String, _ text: String) {
        let answer = Answer(test: test, text: text, device: Platform.deviceName)
        answers.add(answer)
        if Platform.sendsAnswers { connection.send(answer) }
    }

    /// Runs listed ahead and test workouts, on this device.
    @discardableResult
    func removeEverythingHere() async -> String {
        await lister.removeAll()
        let left = await lister.count()
        let runs = left == 0 ? "no listed runs left" : "\(left) listed runs still there"
        let text: String
        do {
            text = "\(try await health.removeTestWorkouts()) test workouts removed, \(runs)"
        } catch {
            text = "Test workouts not removed (\(plainWords(error))), \(runs)"
        }
        record("Clean up", text)
        return text
    }
}
