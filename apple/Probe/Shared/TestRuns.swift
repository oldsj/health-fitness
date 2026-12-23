import Foundation
import RunPlan

/// Invented runs. The titles start with "Test", so they are easy to spot in the Workout app.
enum TestRuns {
    /// About 12 minutes. Walking it is fine.
    static let session = RunSpec(
        title: "Test session",
        place: .outdoor,
        warmUp: .init(name: "Easy", goal: .time(seconds: 180), heartRate: .init(ceiling: 150)),
        blocks: [
            .init(
                repeats: 3,
                steps: [
                    .init(.work, .init(name: "Faster", goal: .time(seconds: 60))),
                    .init(.recovery, .init(name: "Easy", goal: .time(seconds: 60))),
                ])
        ],
        coolDown: .init(name: "Last bit", goal: .distance(200, .meters))
    )

    static func listed(_ title: String, kilometers: Double) -> RunSpec {
        RunSpec(
            title: title, place: .outdoor, goal: .distance(kilometers, .kilometers),
            heartRate: .init(ceiling: 150))
    }

    /// Length of each step of the session, or nil where it depends on the runner.
    static var sessionStepLengths: [TimeInterval?] {
        session.allSteps.map { step in
            if case .time(let seconds) = step.goal { seconds } else { nil }
        }
    }
}

/// IDs of the plans started or listed by the test app. The finished workout should carry one of them.
enum IssuedPlans {
    private static let key = "issuedPlans"

    static func add(_ id: UUID) {
        UserDefaults.standard.set((all.map(\.uuidString) + [id.uuidString]).suffix(20), forKey: key)
    }

    static var all: [UUID] {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:))
    }
}
