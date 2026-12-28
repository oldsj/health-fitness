import Core
import CryptoKit
import Foundation
import Store

/// What the phone remembers of the copies it saves every night, in a folder that the user picked.
public struct NightlyCopies: Codable, Equatable, Sendable {
    public enum Problem: String, Codable, Sendable {
        /// Deleted, or on something that can't be reached now.
        case folderGone
        /// It is in iCloud now, or that can't be ruled out any more.
        case folderRefused
        /// The ones from before are still there.
        case notSaved
    }

    struct Copy: Codable, Equatable, Sendable {
        var name: String
        var at: Date
        /// Of what is in it. Under the same name there can be a file of the user's own by now.
        var hash: String
    }

    /// One that was begun, under a name that nothing else has.
    struct Unfinished: Codable, Equatable, Sendable {
        var name: String
        /// What it becomes. `nil` until it was read back and is good.
        var copy: Copy?
    }

    /// A new one each time the user picks another folder.
    public let id: UUID
    /// Opens the folder again, also after the phone was restarted.
    var bookmark: Data
    /// Where the folder was last. The bookmark finds it again if it was moved.
    var path: String
    /// The name of the folder.
    public internal(set) var folder: String
    /// Those that were saved, checked and not removed since, oldest first. Nothing else is ever removed.
    var copies: [Copy] = []
    /// After a crash its file goes, or counts if it was good, before the next one is saved. There are more of
    /// them only while one can't be removed.
    var unfinished: [Unfinished] = []
    public internal(set) var problem: Problem?

    public var last: Date? { copies.last?.at }

    static let daysKept = 14
    /// The newest ones stay, whatever their age: after a long gap, or a night with a wrong clock, all the others
    /// look old at once.
    static let alwaysKept = 7
    /// A new night begins at this hour, so a copy just after midnight still counts for the one before.
    static let hour = 3

    /// Whether a folder or file is known to be on this phone, so a copy there is lost with it. One that belongs
    /// to another app can look the same, and then the reminder to save a copy only comes once too often.
    static func isOnThisPhone(_ path: String) -> Bool {
        path.contains("/File Provider Storage") || path.contains("/Containers/Data/Application/")
    }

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
        /// Health data may not go to iCloud ("No iCloud" in docs/architecture.md), and for this folder that
        /// can't be ruled out.
        case maybeInCloud
    }

    let store: Store
    let file: LocalStateFile
    var write: @Sendable (Data, URL) throws -> Void = { data, url in
        try coordinated(url) { try data.write(to: $0, options: .withoutOverwriting) }
    }
    /// What the system says. It can also be true for other apps that keep their files on a server.
    var isInCloud: @Sendable (URL) throws -> Bool = {
        let values = try $0.resourceValues(forKeys: [.isUbiquitousItemKey, .isDirectoryKey])
        // Outside iCloud the system leaves the first one out. The second one shows that it did look.
        guard values.isDirectory == true else { throw CocoaError(.fileReadUnknown) }
        return values.isUbiquitousItem == true
    }

    public init(of store: Store, file: LocalStateFile) {
        (self.store, self.file) = (store, file)
    }

    /// The copies in the folder from before stay there. Those in the same one still go after 14 days.
    ///
    /// The one from before isn't opened here, because it can be on a server that doesn't answer. Hand it to
    /// `clean` after this.
    public func pick(_ folder: URL) throws {
        let isOpen = folder.startAccessingSecurityScopedResource()
        defer { if isOpen { folder.stopAccessingSecurityScopedResource() } }
        try check(folder)
        let path = Self.path(folder)
        // The top of Files on the phone, by the name it has there.
        let name = folder.lastPathComponent
        let shown = name == "File Provider Storage" ? "On My iPhone" : name
        let bookmark = try folder.bookmarkData()
        try file.update { state in
            if state.nightly?.path == path {
                state.nightly?.bookmark = bookmark
                state.nightly?.problem = nil
            } else {
                state.nightly = NightlyCopies(id: UUID(), bookmark: bookmark, path: path, folder: shown)
            }
        }
    }

    /// The copies that are there stay. Hand what was there to `clean` after this.
    public func stop() throws { try file.update { $0.nightly = nil } }

    /// Removes what a copy that was cut off left in a folder that isn't used any more. This can take long, or
    /// not work at all if the folder can't be reached.
    public func clean(_ before: NightlyCopies?) {
        guard let before, before.id != file.state.nightly?.id, !before.unfinished.isEmpty,
            let folder = open(before)?.url
        else { return }
        let isOpen = folder.startAccessingSecurityScopedResource()
        defer { if isOpen { folder.stopAccessingSecurityScopedResource() } }
        for one in before.unfinished { try? remove(one.name, in: folder) }
    }

    /// Writes a new file and reads it back. Only when it is good are our own older than 14 days removed, and
    /// never the last 7. What went wrong is in `LocalState.nightly`.
    ///
    /// The user can pick another folder or stop while this waits for a server. Then nothing here counts.
    public func save(now: Date, in timeZone: TimeZone) throws {
        guard let nightly = file.state.nightly else { return }
        let id = nightly.id
        guard let (folder, bookmark) = open(nightly) else {
            return try update(id) { $0.problem = .folderGone }
        }
        let isOpen = folder.startAccessingSecurityScopedResource()
        defer { if isOpen { folder.stopAccessingSecurityScopedResource() } }
        guard isThere(folder) else { return try update(id) { $0.problem = .folderGone } }
        do { try check(folder) } catch { return try update(id) { $0.problem = .folderRefused } }
        try update(id) { ($0.bookmark, $0.path) = (bookmark ?? $0.bookmark, Self.path(folder)) }

        for one in nightly.unfinished { try settle(one, id, in: folder) }
        do {
            // First, so that one that comes in meanwhile counts as new.
            let lifts = try store.read { try $0.liftCount() }
            let data = try store.export()
            let name = Store.exportFileName(on: Day(LocalMoment(now, in: timeZone)!.day))
            var unfinished = NightlyCopies.Unfinished(name: "\(name).\(UUID().uuidString)")
            let copy: NightlyCopies.Copy
            try update(id) { $0.unfinished.append(unfinished) }
            do {
                var url = folder.appending(path: unfinished.name)
                // Up to here a server can have taken long. What is written after the user left the folder
                // would be a full copy where they no longer want one.
                guard file.state.nightly?.id == id else { return }
                try write(data, url)
                guard try Data(contentsOf: url) == data else { throw CocoaError(.fileReadCorruptFile) }
                try Store.check(export: data)
                // The app keeps health data out of device backups. The copy is good without this too.
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? url.setResourceValues(values)
                copy = .init(name: try freeName(for: name, in: folder), at: now, hash: Self.hash(data))
                unfinished.copy = copy
                try update(id) { nightly in
                    nightly.unfinished = nightly.unfinished.map {
                        $0.name == unfinished.name ? unfinished : $0
                    }
                }
                guard file.state.nightly?.id == id else { return try remove(unfinished.name, in: folder) }
                try rename(unfinished.name, to: copy.name, in: folder)
            } catch {
                try? remove(unfinished.name, in: folder)
                throw error
            }
            try file.update { state in
                guard var nightly = state.nightly, nightly.id == id else { return }
                nightly.copies.append(copy)
                nightly.unfinished.removeAll { $0 == unfinished }
                nightly.problem = nil
                state.nightly = nightly
                state.copyWasSaved(in: nightly.path, at: now, lifts: lifts)
            }
        } catch {
            try update(id) { $0.problem = .notSaved }
            throw error
        }
        try removeOld(id, now: now, in: folder)
    }

    /// Only while the user still wants this folder.
    private func update(_ id: UUID, _ change: (inout NightlyCopies) -> Void) throws {
        try file.update { state in
            guard var nightly = state.nightly, nightly.id == id else { return }
            change(&nightly)
            state.nightly = nightly
        }
    }

    /// One that was cut off after it got its name is a copy like the others.
    private func settle(_ unfinished: NightlyCopies.Unfinished, _ id: UUID, in folder: URL) throws {
        var good: NightlyCopies.Copy?
        do {
            try remove(unfinished.name, in: folder)
            if let copy = unfinished.copy, try holds(copy, in: folder) { good = copy }
        } catch {
            // It is tried again with the next copy.
            return
        }
        try update(id) { nightly in
            nightly.unfinished.removeAll { $0 == unfinished }
            if let good { nightly.copies.append(good) }
        }
    }

    private func removeOld(_ id: UUID, now: Date, in folder: URL) throws {
        let oldest = now.addingTimeInterval(-Double(NightlyCopies.daysKept) * 86_400)
        guard let nightly = file.state.nightly, nightly.id == id else { return }
        let old = nightly.copies.dropLast(NightlyCopies.alwaysKept).filter { $0.at < oldest }
        let done = old.filter { copy in
            do {
                // Something else has its name now, or nothing. Then it isn't ours any more.
                if try holds(copy, in: folder) { try remove(copy.name, in: folder) }
                return true
            } catch {
                // It is tried again with the next copy.
                return false
            }
        }
        try update(id) { $0.copies.removeAll(where: done.contains) }
    }

    // MARK: Files

    private func check(_ folder: URL) throws {
        // iCloud Drive has all of its files in there.
        let isKnown = [folder.path, Self.path(folder)].contains { ($0 + "/").contains("/Mobile Documents/") }
        guard !isKnown, (try? isInCloud(folder)) == false else { throw Refusal.maybeInCloud }
    }

    private static func path(_ folder: URL) -> String { folder.resolvingSymlinksInPath().path }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether the file is there and is still this copy.
    private func holds(_ copy: NightlyCopies.Copy, in folder: URL) throws -> Bool {
        let url = folder.appending(path: copy.name)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        return try Self.hash(Data(contentsOf: url)) == copy.hash
    }

    /// `nil` if the folder is gone. With a new bookmark when the system asks for one.
    private func open(_ nightly: NightlyCopies) -> (url: URL, bookmark: Data?)? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: nightly.bookmark, bookmarkDataIsStale: &isStale)
        else {
            return nil
        }
        guard isStale else { return (url, nil) }
        let isOpen = url.startAccessingSecurityScopedResource()
        defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
        return (url, try? url.bookmarkData())
    }

    private func isThere(_ folder: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder)
            && isFolder.boolValue
            // A deleted one is there for a while, and its bookmark follows it.
            && !folder.pathComponents.contains(".Trash")
    }

    /// `name`, or one with a number if there is such a file.
    private func freeName(for name: String, in folder: URL) throws -> String {
        let names = (1...99).lazy.map { $0 == 1 ? name : name.replacing(".json", with: "-\($0).json") }
        let free = names.first { !FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
        guard let free else { throw CocoaError(.fileWriteFileExists) }
        return free
    }

    /// Never over another file: moving fails then.
    private func rename(_ old: String, to name: String, in folder: URL) throws {
        try coordinated(folder.appending(path: name)) {
            try FileManager.default.moveItem(at: folder.appending(path: old), to: $0)
        }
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
