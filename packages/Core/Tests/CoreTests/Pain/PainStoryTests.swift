import Core
import Foundation
import Testing
import Vectors

/// The pain tables of `docs/recommendation.md`, P1 to P30, from `vectors/pain.json`.
@Test(arguments: try painStories())
func painStory(_ story: PainStory) {
    let opened = LocalDate("2026-03-02")!
    let log = DayLog(from: nil, through: opened)
    for expected in story.expect {
        let day = opened.adding(days: expected.day)
        let place = "\(story.id) day \(expected.day)"
        let record = story.record(openedOn: opened, midnight: at("2026-03-02 00:00"), through: expected.day)
        let status = record.status(on: day, log: log)
        #expect(status.state == expected.state, "\(place): \(status.cause)")
        if let wanted = expected.needsCheckIn { #expect(status.needsCheckIn == wanted, "\(place)") }
        if let wanted = expected.speed {
            #expect(status.limits.blockedRuns.contains(.quality) == !wanted, "\(place)")
        }
        if let wanted = expected.growth { #expect((status.limits.weekStep != 0) == wanted, "\(place)") }
        if let wanted = expected.maxRunKm { #expect(status.limits.maxRunKm == wanted, "\(place)") }
        if let wanted = expected.maxWeekKm { #expect(status.limits.maxWeekKm == wanted, "\(place)") }
        if let wanted = expected.ride { #expect(status.limits.ride == wanted, "\(place)") }
        if let wanted = expected.suggestions {
            let counts = status.suggestions.map { if case .stillThere(let count) = $0 { count } else { 0 } }
            #expect(counts.max() ?? 0 == wanted, "\(place)")
        }
        if status.state == .stop {
            #expect(status.limits.forbidsRuns && status.limits.allowsNoRun, "\(place)")
        }
        if status.state == .worse { #expect(status.limits.allowsNoRun, "\(place)") }
    }
}

@Test func everyPainExampleHasAStory() throws {
    let ids = try painStories().map { $0.id.trimmingCharacters(in: .lowercaseLetters) }
    #expect(Set(ids) == Set((1...30).map { "P\($0)" }))
}

func painStories() throws -> [PainStory] {
    let folder = URL(filePath: #filePath).deletingLastPathComponent()
    return try PainStory.read(Data(contentsOf: folder.appending(path: "../../../../../vectors/pain.json")))
}

extension PainStory: CustomTestStringConvertible {
    public var testDescription: String { id }
}
