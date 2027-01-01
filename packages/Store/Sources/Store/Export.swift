import Foundation

/// The export file: every record as JSON, in the same format as the server's `GET /v1/export`.
/// See `schemas/README.md`.
enum ExportFile {
    static let format = "training-app-export"
    static let version = 1
    private static let start = "{\"format\":\"\(format)\""

    /// The same records always give the same bytes. The file has no date in it for that reason.
    ///
    /// - Parameter kept: The readings that Apple Health doesn't have and the user chose to keep.
    static func write(_ records: [Record], kept: [RecordID] = []) -> Data {
        var text = start + ",\"version\":\(version),\"records\":["
        for (index, record) in records.enumerated() {
            text += (index == 0 ? "\n" : ",\n") + record.json.text
        }
        text += "\n]" + (kept.isEmpty ? "" : ",\"kept\":\(JSON.array(kept.map(\.json)).text)") + "}\n"
        return Data(text.utf8)
    }

    static func read(_ data: Data) throws -> [Record] { try readAll(data).records }

    static func readAll(_ data: Data) throws -> (records: [Record], kept: Set<RecordID>) {
        guard let content = try? JSON(parsing: data) else {
            // For example a copy that was cut off.
            throw data.starts(with: Data(start.utf8))
                ? StoreError.damaged("the file isn't complete") : StoreError.notAnExport
        }
        guard case .object(let file) = content, file["format"] == .string(format) else {
            throw StoreError.notAnExport
        }
        guard let version = file["version"].flatMap(Int.init(json:)), version >= 1 else {
            throw StoreError.damaged("version")
        }
        guard version <= Self.version else { throw StoreError.fromNewerApp }
        guard Set(file.keys).subtracting(["kept"]) == ["format", "version", "records"],
            case .array(let items) = file["records"], case .array(let kept) = file["kept"] ?? .array([])
        else { throw StoreError.damaged("unknown field") }
        let ids = kept.compactMap(RecordID.init(json:))
        guard ids.count == kept.count else { throw StoreError.damaged("kept") }
        let records = try items.enumerated().map { index, item in
            do {
                return try Record(json: item)
            } catch StoreError.damaged(let place) {
                throw StoreError.damaged("record \(index + 1), \(place)")
            }
        }
        return (records, Set(ids))
    }
}

extension Store {
    /// Everything but the readings from Apple Health, as one file. It holds health information, so the app says so
    /// before sharing it.
    ///
    /// The readings are many times more than all the rest, and Health has them. Only the user's own server gets them,
    /// after a yes of its own. Those that Health doesn't have any more, and that the user chose to keep, are in it.
    ///
    /// What Claude suggests isn't either: it is gone after 7 days, and a copy must not bring it back. What the user said
    /// to it is, and so is the plan that came of it.
    public func export() throws -> Data {
        try read { reader in
            // Left out while reading, because years of them would fill the memory for nothing.
            let rest = try reader.records(of: Kind.allCases.filter { $0 != .healthDay && $0 != .proposal })
            let kept = try reader.keptHealthDays()
            let place = rest.firstIndex { $0.kind.rawValue > Kind.healthDay.rawValue } ?? rest.endIndex
            return ExportFile.write(Array(rest[..<place]) + kept + rest[place...], kept: kept.map(\.id))
        }
    }

    /// With all readings, and the same file as the server's export.
    func exportAll() throws -> Data { try read { ExportFile.write(try $0.records()) } }

    /// Throws if the file couldn't be brought in again. It changes nothing.
    public static func check(export data: Data) throws { _ = try ExportFile.read(data) }

    /// Name the file so that git and the personal-data check know it by its name too.
    public static func exportFileName(on day: Day) -> String { "\(namePrefix)\(day.text).json" }
    private static let namePrefix = "training-app-export-"

    /// The day in the name that a file got from `exportFileName`. The file itself doesn't say when it was made.
    public static func exportDay(ofFile name: String) -> Day? {
        name.hasPrefix(namePrefix) ? Day(String(name.dropFirst(namePrefix.count).prefix(10))) : nil
    }

    /// How many lifts with a set are in an export, as `Reader.liftCount` counts them.
    public static func liftCount(inExport data: Data) throws -> Int {
        let records = try ExportFile.read(data)
        let events = try records.filter { $0.kind == .liftEvent }.compactMap(Saved<LiftEvent>.init)
        let facts = LiftFacts(try records.filter { $0.kind == .answer }.compactMap(Saved<Answer>.init))
        return Dictionary(grouping: events, by: { facts.starts(of: $0.body.sessionID) }).values.count { log in
            guard let lift = LiftSession(log), lift.state != .discarded else { return false }
            return lift.exercises.flatMap(\.sets).contains { $0.state == .done }
        }
    }

    /// Brings in a file made by `export` or the server. Checks all of it first, then takes it in at
    /// once: if anything is wrong, or the app is killed, nothing changes.
    ///
    /// Records are merged by the same rules as between devices, so a newer one here is never
    /// replaced by an older one, and bringing in the same file twice does nothing.
    ///
    /// - Parameters:
    ///   - before: Reads what is here before that.
    ///   - after: Gets what was in the file, and checks the result or adds to it before it is saved. If it throws,
    ///     nothing changes.
    @discardableResult
    public func importFile(
        _ data: Data, before: (Reader) throws -> Void, after: (Writer, [Record]) throws -> Void
    ) throws -> Writer.MergeResult {
        try importFile(data, afterEach: { _ in }, before: before, after: after)
    }

    @discardableResult
    public func importFile(_ data: Data) throws -> Writer.MergeResult {
        try importFile(data, afterEach: { _ in })
    }

    func importFile(
        _ data: Data, afterEach: (Int) throws -> Void, before: (Reader) throws -> Void = { _ in },
        after: (Writer, [Record]) throws -> Void = { _, _ in }
    ) throws -> Writer.MergeResult {
        let (records, kept) = try ExportFile.readAll(data)
        var result = Writer.MergeResult()
        try write(now: Date()) {
            try before($0.reader)
            result = try $0.merge(records, from: nil, afterEach: afterEach)
            try $0.markKept(kept)
            try after($0, records)
        }
        return result
    }

    /// Takes in records that came from the other device or the server. Then send `sender` a
    /// `Receipt` for each, so that it can take them off its list.
    @discardableResult
    public func merge(
        _ records: [Record], from sender: RecordID? = nil, now: Date = Date()
    ) throws -> Writer.MergeResult {
        var result = Writer.MergeResult()
        try write(now: now) { result = try $0.merge(records, from: sender) }
        return result
    }
}
