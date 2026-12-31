import Foundation
import Testing

@testable import ProbeLogic

@Test func launchRemovesOnlyLeftoverMovies() throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let clips = LiftClips(root: root)
    let movie = try clips.newMovie()
    let other = root.appending(path: "other")
    try Data([1]).write(to: movie)
    try Data([2]).write(to: other)
    let folder = movie.deletingLastPathComponent()
    #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    try LiftClips(root: root).clear()
    try clips.clear()
    #expect(!FileManager.default.fileExists(atPath: movie.path))
    #expect(try Data(contentsOf: other) == Data([2]))
}

@Test func aMovieIsGoneHoweverItsMeasuringEnds() async throws {
    struct Refused: Error {}
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    func movie() throws -> URL {
        let movie = try LiftClips(root: root).newMovie()
        try Data([1]).write(to: movie)
        return movie
    }
    func isThere(_ movie: URL) -> Bool { FileManager.default.fileExists(atPath: movie.path) }

    let measured = try movie()
    #expect(await LiftClips.using(measured) { isThere(measured) })
    #expect(!isThere(measured))

    let refused = try movie()
    await #expect(throws: Refused.self) { try await LiftClips.using(refused) { throw Refused() } }
    #expect(!isThere(refused))

    let canceled = try movie()
    let work = Task { try await LiftClips.using(canceled) { try await Task.sleep(for: .seconds(60)) } }
    work.cancel()
    await #expect(throws: CancellationError.self) { try await work.value }
    #expect(!isThere(canceled))
}
