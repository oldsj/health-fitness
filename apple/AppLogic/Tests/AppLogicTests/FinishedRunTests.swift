import Foundation
import Store
import Testing

@testable import AppLogic

@Test func finishedRunsKeepTheirOwnPartsAndSoreSpots() async throws {
    let phone = try Phone()
    let knee = try phone.openKnee()
    let end = now + 600
    let session = RunSession(
        startedAt: Moment(now), endedAt: Moment(end), day: Day(today), tz: zone.identifier,
        indoor: false, activeSeconds: 600, km: 2, endedAs: .early,
        parts: [
            .init(role: .hard, number: 1, of: 2, seconds: 0, result: .skipped),
            .init(role: .hard, number: 2, of: 2, seconds: 240, target: .feel, result: .done),
            .init(role: .hard, number: 3, of: 3, seconds: 240, target: .feel, result: .added),
            .init(role: .coolDown, seconds: 120, result: .short),
        ], splits: [.init(km: 1, seconds: 285), .init(km: 1, seconds: 315)])
    try phone.store.write(now: end) { try $0.save(session) }
    try phone.checkIn(knee, during: 3, at: end + 1)
    let apple = HealthWorkout(
        id: UUID(), kind: .run, start: end + 600, end: end + 1_860, timeZone: zone,
        source: "com.apple.health", km: 3, activeMinutes: 20, averageHeartRate: 142)
    let own = HealthWorkout(
        id: UUID(), kind: .run, start: now, end: end, timeZone: zone, source: "com.example.app")
    try await phone.read(FakeHealth([own, apple]), at: apple.end)
    let runs = try phone.known(at: apple.end).weekRuns
    try #require(runs.count == 2)
    #expect(runs[0].parts.map(\.result) == [.skipped, .done, .added, .short])
    #expect(runs[0].ending == .early && runs[0].soreSpots == [knee])
    #expect(runs[0].splits(each: 1.609344).first?.seconds.rounded() == 477)
    #expect(runs[1].parts.isEmpty && runs[1].soreSpots.isEmpty && runs[1].ending == nil)
    #expect(runs[1].pace == 400 && runs[1].averageHR == 142)
}
