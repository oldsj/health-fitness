import Core
import Foundation
import Store

/// What the phone remembers of the copies it saves every night, in a folder that the user picked.
public struct NightlyCopies: Codable, Equatable, Sendable {
    public enum Problem: String, Codable, Sendable {
        /// Deleted, or on something that can't be reached now.
        case folderGone
        /// The ones from before are still there.
        case notSaved
    }

    struct Copy: Codable, Equatable, Sendable {
        var name: String
        var at: Date
    }

    /// Opens the folder again, also after the phone was restarted.
    var bookmark: Data
    /// The name of the folder.
    public internal(set) var folder: String
    /// Those that were saved, checked and not removed since, oldest first. Nothing else is ever removed.
    var copies: [Copy] = []
    /// One that was begun and not checked, under a name that nothing else has. After a crash it goes before
    /// the next one is saved.
    var unfinished: String?
    public internal(set) var problem: Problem?

    public var last: Date? { copies.last?.at }

    static let daysKept = 14
    /// A new night begins at this hour, so a copy just after midnight still counts for the one before.
    static let hour = 3

    /// Whether this night has no copy yet. One that was missed is made up when the app opens next.
    public func isDue(now: Date, in timeZone: TimeZone) -> Bool {
        func night(_ date: Date) -> LocalDate? {
            LocalMoment(date.addingTimeInterval(-Double(Self.hour) * 3_600), in: timeZone)?.day
        }
        return last.map { night($0) != night(now) } ?? true
    }

    /// When the system should wake the app for the next one.
    public static func next(after now: Date, in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.nextDate(
            after: now, matching: DateComponents(hour: hour), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(86_400)
    }
}

/// Saves a copy of everything in the folder that the user picked. Nothing is saved before there is one.
public struct NightlyCopy: Sendable {
    public enum Refusal: Error {
        /// Health data may not go to iCloud ("No iCloud" in docs/architecture.md).
        case iCloud
    }

    let store: Store
    let file: LocalStateFile
    var write: @Sendable (Data, URL) throws -> Void = { data, url in
        try coordinated(url) { try data.write(to: $0, options: .withoutOverwriting) }
    }

    public init(of store: Store, file: LocalStateFile) {
        (self.store, self.file) = (store, file)
    }

    /// Copies in the folder from before stay there, and those in this one still go after 14 days.
    public func pick(_ folder: URL) throws {
        let isOpen = folder.startAccessingSecurityScopedResource()
        defer { if isOpen { folder.stopAccessingSecurityScopedResource() } }
        guard !FileManager.default.isUbiquitousItem(at: folder) else { throw Refusal.iCloud }
        // The top of Files on the phone, by the name it has there.
        let name = folder.lastPathComponent
        var nightly = NightlyCopies(
            bookmark: try folder.bookmarkData(),
            folder: name == "File Provider Storage" ? "On My iPhone" : name)
        if let before = file.state.nightly,
            try open(before)?.standardizedFileURL.path == folder.standardizedFileURL.path
        {
            (nightly.copies, nightly.unfinished) = (before.copies, before.unfinished)
        }
        try file.update { $0.nightly = nightly }
    }

    /// The copies that are there stay.
    public func stop() throws { try file.update { $0.nightly = nil } }

    /// Writes a new file and reads it back. Only when it is good are our own older than 14 days removed, and
    /// that is never the last good one. What went wrong is in `LocalState.nightly`.
    public func save(now: Date, in timeZone: TimeZone) throws {
        guard let nightly = file.state.nightly else { return }
        guard let folder = try open(nightly) else {
            return try file.update { $0.nightly?.problem = .folderGone }
        }
        let isOpen = folder.startAccessingSecurityScopedResource()
        defer { if isOpen { folder.stopAccessingSecurityScopedResource() } }
        guard isThere(folder) else { return try file.update { $0.nightly?.problem = .folderGone } }

        if let unfinished = nightly.unfinished { try? remove(unfinished, in: folder) }
        do {
            let data = try store.export()
            let whole = Store.exportFileName(on: Day(LocalMoment(now, in: timeZone)!.day))
            let unfinished = "\(whole).\(UUID().uuidString)"
            try file.update { $0.nightly?.unfinished = unfinished }
            let name: String
            do {
                let url = folder.appending(path: unfinished)
                try write(data, url)
                guard try Data(contentsOf: url) == data else { throw CocoaError(.fileReadCorruptFile) }
                try Store.check(export: data)
                name = try rename(unfinished, to: whole, in: folder)
            } catch {
                try? remove(unfinished, in: folder)
                throw error
            }
            try file.update { state in
                state.nightly?.copies.append(.init(name: name, at: now))
                state.nightly?.unfinished = nil
                state.nightly?.problem = nil
                state.lastCopy = now
            }
        } catch {
            try file.update { $0.nightly?.problem = .notSaved }
            throw error
        }
        try removeOld(now: now, in: folder)
    }

    private func removeOld(now: Date, in folder: URL) throws {
        let oldest = now.addingTimeInterval(-Double(NightlyCopies.daysKept) * 86_400)
        let old = file.state.nightly?.copies.dropLast().filter { $0.at < oldest } ?? []
        // One that can't be removed now is tried again with the next copy.
        let gone = Set(old.map(\.name).filter { (try? remove($0, in: folder)) != nil })
        try file.update { $0.nightly?.copies.removeAll { gone.contains($0.name) } }
    }

    // MARK: Files

    /// `nil` if the folder is gone. A new bookmark is kept when the system asks for one.
    private func open(_ nightly: NightlyCopies) throws -> URL? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: nightly.bookmark, bookmarkDataIsStale: &isStale)
        else {
            return nil
        }
        if isStale {
            let isOpen = url.startAccessingSecurityScopedResource()
            defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
            if let new = try? url.bookmarkData() { try file.update { $0.nightly?.bookmark = new } }
        }
        return url
    }

    private func isThere(_ folder: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder)
            && isFolder.boolValue
            // A deleted one is there for a while, and its bookmark follows it.
            && !folder.pathComponents.contains(".Trash")
    }

    /// To `name`, or to one with a number if there is such a file. Never over it.
    private func rename(_ old: String, to name: String, in folder: URL) throws -> String {
        for number in 1...99 {
            let new = number == 1 ? name : name.replacing(".json", with: "-\(number).json")
            let url = folder.appending(path: new)
            guard !FileManager.default.fileExists(atPath: url.path) else { continue }
            try coordinated(url) {
                try FileManager.default.moveItem(at: folder.appending(path: old), to: $0)
            }
            return new
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// Fine if it is gone already.
    private func remove(_ name: String, in folder: URL) throws {
        let url = folder.appending(path: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try coordinated(url, .forDeleting) { try FileManager.default.removeItem(at: $0) }
    }
}

/// The folder can belong to another app, which has to know when a file in it changes.
private func coordinated(
    _ url: URL, _ options: NSFileCoordinator.WritingOptions = .forReplacing, _ body: (URL) throws -> Void
) throws {
    var problem: NSError?
    var result: Result<Void, any Error>?
    NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &problem) { url in
        result = Result { try body(url) }
    }
    if let problem { throw problem }
    try result?.get()
}
