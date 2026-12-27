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
