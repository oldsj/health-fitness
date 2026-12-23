import Foundation

/// The export file: every record as JSON, in the same format as the server's `GET /v1/export`.
/// See `schemas/README.md`.
enum ExportFile {
    static let format = "training-app-export"
    static let version = 1

    /// The same records always give the same bytes. The file has no date in it for that reason.
    static func write(_ records: [Record]) -> Data {
        var text = "{\"format\":\"\(format)\",\"version\":\(version),\"records\":["
        for (index, record) in records.enumerated() {
            text += (index == 0 ? "\n" : ",\n") + record.json.text
        }
        text += "\n]}\n"
        return Data(text.utf8)
    }

    static func read(_ data: Data) throws -> [Record] {
        guard case .object(let file) = try? JSON(parsing: data), file["format"] == .string(format) else {
            throw StoreError.notAnExport
        }
        guard let version = file["version"].flatMap(Int.init(json:)), version >= 1 else {
            throw StoreError.damaged("version")
        }
        guard version <= Self.version else { throw StoreError.fromNewerApp }
        guard Set(file.keys) == ["format", "version", "records"], case .array(let items) = file["records"]
        else { throw StoreError.damaged("unknown field") }
        return try items.enumerated().map { index, item in
            do {
                return try Record(json: item)
            } catch StoreError.damaged(let place) {
                throw StoreError.damaged("record \(index + 1), \(place)")
            }
        }
    }
}

extension Store {
    /// Everything, as one file. It holds health information, so the app says so before sharing it.
    public func export() throws -> Data {
        try read { ExportFile.write(try $0.records()) }
    }

    /// Name the file so that git and the personal-data check know it by its name too.
    public static func exportFileName(on day: Day) -> String { "training-app-export-\(day.text).json" }

    /// Brings in a file made by `export` or the server. Checks all of it first, then takes it in at
    /// once: if anything is wrong, or the app is killed, nothing changes.
    ///
    /// Records are merged by the same rules as between devices, so a newer one here is never
    /// replaced by an older one, and bringing in the same file twice does nothing.
    @discardableResult
    public func importFile(_ data: Data) throws -> Writer.MergeResult {
        try importFile(data) { _ in }
    }

    func importFile(_ data: Data, afterEach: (Int) throws -> Void) throws -> Writer.MergeResult {
        let records = try ExportFile.read(data)
        var result = Writer.MergeResult()
        try write(now: Date()) { result = try $0.merge(records, afterEach: afterEach) }
        return result
    }

    /// Takes in records that came from the other device or the server.
    @discardableResult
    public func merge(_ records: [Record]) throws -> Writer.MergeResult {
        var result = Writer.MergeResult()
        try write(now: Date()) { result = try $0.merge(records) }
        return result
    }
}
