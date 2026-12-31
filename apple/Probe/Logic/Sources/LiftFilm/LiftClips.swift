import Foundation

/// Only temporary silent movies live here. No database, export or sync.
public struct LiftClips: Sendable {
    private let folder: URL

    public init(root: URL = .applicationSupportDirectory) {
        folder = root.appending(path: "LiftClips", directoryHint: .isDirectory)
    }

    public func clear() throws {
        do {
            try FileManager.default.removeItem(at: folder)
        } catch CocoaError.fileNoSuchFile {
            // No leftovers.
        }
    }

    public func newMovie() throws -> URL {
        var directory = folder
        var attributes: [FileAttributeKey: Any] = [:]
        #if os(iOS)
            attributes[.protectionKey] = FileProtectionType.complete
        #endif
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: attributes)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory.appending(path: UUID().uuidString + ".mov")
    }

    /// Works on a movie and then deletes it, whether that gave a result, an error or was canceled.
    nonisolated(nonsending) public static func using<Result>(
        _ movie: URL, _ work: nonisolated(nonsending) () async throws -> Result
    ) async rethrows -> Result {
        defer { try? FileManager.default.removeItem(at: movie) }
        return try await work()
    }
}
