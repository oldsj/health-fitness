import Foundation
import Testing

@testable import Core

/// What the run recorder reads in a pick: the parts of a run, and how far it may go.
@Suite struct RunSteps {
    /// Saved by version 0.1 of the app, which had no roles, targets or most km (G13).
    @Test func aRunFromBeforeThereWereRolesStillOpens() throws {
        let saved = """
            {"kind": "run_quality", "title": "Quality run", "minutes": 32, "isLight": false,
             "run": {"km": 4.3, "effort": 6, "noHills": false, "blocks": [
               {"repeats": 1, "steps": [{"kind": "easy", "length": {"seconds": {"_0": 600}}}]},
               {"repeats": 6, "steps": [{"kind": "hard", "length": {"seconds": {"_0": 30}}},
                                        {"kind": "easy", "length": {"seconds": {"_0": 90}}}]},
               {"repeats": 1, "steps": [{"kind": "easy", "length": {"seconds": {"_0": 600}}}]}]}}
            """
        let run = try #require(JSONDecoder().decode(Workout.self, from: Data(saved.utf8)).run)
        #expect(run.mostKm == nil && run.blocks.map(\.repeats) == [1, 6, 1])
        #expect(run.blocks.flatMap(\.steps).allSatisfy { $0.role == nil && $0.target == nil })
    }

    @Test func aNewRunSurvivesBeingSaved() throws {
        let run = RunDetails(
            km: 6,
            blocks: [
                .init(repeats: 1, steps: [.init(kind: .easy, length: .tap, role: .warmUp, target: .feel)]),
                .init(
                    repeats: 3,
                    steps: [
                        .init(kind: .hard, length: .km(1), target: .pace(fastest: 360, slowest: 375)),
                        .init(
                            kind: .easy, length: .seconds(120), role: .recovery,
                            target: .heartRate(atMost: 150)),
                    ]),
            ], effort: 8, mostKm: 7.2)
        #expect(try JSONDecoder().decode(RunDetails.self, from: JSONEncoder().encode(run)) == run)
    }
}
