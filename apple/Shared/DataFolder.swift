import Foundation

/// Everything the app keeps is in this folder, on the phone and on the watch.
enum DataFolder {
    static var url: URL { .applicationSupportDirectory.appending(path: "Data", directoryHint: .isDirectory) }

    /// Makes it if needed. It stays out of device backups, which can go to iCloud, and is readable after the
    /// first unlock, so that the other device and Health can be answered while this one is locked. New files
    /// in the folder get the same protection.
    static func make() throws -> URL {
        var folder = url
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return folder
    }
}
