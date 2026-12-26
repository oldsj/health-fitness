import Core
import Foundation

/// A run that is over, for the record in our database.
public struct RunRecord: Hashable, Codable, Sendable {
    public var id: UUID
    public var pickID: UUID?
    public var title: String
    public var kind: WorkoutKind
    public var startedAt: Date
    public var endedAt: Date
    /// Where the watch was set to at the start, such as "Europe/London".
    public var timeZone: String
    public var isIndoor: Bool
    public var activeSeconds: Double
    /// `nil` when nothing was measured, which isn't the same as 0.
    public var km: Double?
    public var mostKm: Double?
    public var end: RunEnd
    public var parts: [PartResult]
    /// The last one is what was left over.
    public var splits: [Split]
}

/// A run from its first line to now: what a log file holds.
public struct RunHistory: Sendable {
    struct Start: Hashable, Codable, Sendable {
        var at: Date
        var timeZone: String
        var script: RunScript
    }

    struct Line: Hashable, Codable, Sendable {
        var at: Date
        var step: RunStep
    }

    let start: Start
    private(set) var lines: [Line] = []
    public private(set) var state: RunState
    private var endedPauses: [DateInterval] = []
    private var pausedAt: Date?

    init(_ start: Start) {
        self.start = start
        state = RunState(start.script)
    }

    public var script: RunScript { start.script }
    public var startedAt: Date { start.at }
    /// When the last line was written.
    public var lastLineAt: Date { lines.last?.at ?? start.at }

    mutating func add(_ line: Line) {
        lines.append(line)
        state.apply(line.step)
        switch line.step.what {
        case .paused: pausedAt = pausedAt ?? line.at
        case .resumed:
            if let start = pausedAt {
                endedPauses.append(DateInterval(start: start, end: max(start, line.at)))
            }
            pausedAt = nil
        default: break
        }
    }

    /// Goes on with the run after a crash.
    public var follower: RunFollower { RunFollower(script, from: state) }

    /// How much running since the last line isn't in the log.
    public func secondsMissing(at date: Date) -> Double {
        max(0, activeSeconds(at: date) - state.last.seconds)
    }

    /// When each pause began and ended. One that never ended goes on until the last line.
    public var pauses: [DateInterval] {
        endedPauses
            + [pausedAt].compactMap(\.self).map { DateInterval(start: $0, end: max($0, lastLineAt)) }
    }

    /// How long the run had gone on at that time, without the pauses.
    ///
    /// Only the log says this. Health's own number goes on while the watch pauses by itself.
    public func activeSeconds(at date: Date) -> Double {
        let end = pausedAt.map { min($0, date) } ?? date
        let paused = endedPauses.reduce(0) { sum, pause in
            sum + max(0, min(pause.end, end).timeIntervalSince(pause.start))
        }
        return max(0, end.timeIntervalSince(startedAt) - paused)
    }

    /// When the run had gone on for that long, without the pauses.
    public func date(atSeconds seconds: Double) -> Date {
        var date = startedAt.addingTimeInterval(seconds)
        for pause in pauses where pause.start < date { date += pause.duration }
        return date
    }

    /// "Keep it?" for a run that was lost, or that is shorter than a minute. Nobody has answered yet.
    public var asksToKeep: Bool {
        !state.isKept && !state.isDropped
            && (state.end == nil || state.end != .feltWrong && state.last.seconds < 60)
    }

    /// What a run without an end still needs. It was lost, and counts up to its last line.
    var missingEnd: [RunStep] {
        guard state.end == nil else { return [] }
        let part = state.part.map { part in
            PartResult(
                part: part, from: state.partStart, to: state.last, averageHeartRate: state.heart.average,
                result: .short)
        }
        return [part.map { .partEnded($0) }, .ended(state.feltWrong ? .feltWrong : .lost)].compactMap(\.self)
            .map { RunStep(mark: state.last, what: $0) }
    }

    /// The run as it is saved.
    public var record: RunRecord {
        var state = state
        for step in missingEnd { state.apply(step) }
        return RunRecord(
            id: script.id, pickID: script.pickID, title: script.title, kind: script.kind,
            startedAt: startedAt,
            endedAt: lastLineAt, timeZone: start.timeZone, isIndoor: script.isIndoor,
            activeSeconds: state.last.seconds, km: state.last.km > 0 ? state.last.km : nil,
            mostKm: script.mostKm, end: state.end ?? .lost,
            parts: state.results, splits: state.splits.all(to: state.last))
    }
}

/// The file on the watch that a run can be rebuilt from: one JSON object a line, only ever added to.
///
/// It is there from Start until the run is in our database and in Health. It never holds a position.
public struct RunLog: Sendable {
    /// The file can be opened, and this version can't make sense of it.
    public struct NotUnderstood: Error {}

    public let url: URL
    public private(set) var history: RunHistory
    /// The file has every line of `history`.
    private var isComplete = false

    /// A new log. The folder has to be there. The file comes with the first `add`, which can be empty.
    public init(in folder: URL, script: RunScript, startedAt: Date, timeZone: TimeZone) {
        url = folder.appending(path: "\(script.id.uuidString).jsonl")
        history = RunHistory(.init(at: startedAt, timeZone: timeZone.identifier, script: script))
    }

    /// Opens one that is there. `NotUnderstood` if its first line can't be read. Any other error means that the
    /// file can't be opened now, and that says nothing about what is in it.
    public init(reading url: URL) throws {
        let data = try Data(contentsOf: url)
        self.url = url
        isComplete = true
        var rows = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        // Whatever comes after the last line break was cut off while it was written.
        rows.removeLast()
        let decoder = JSONDecoder()
        guard let first = rows.first,
            let start = try? decoder.decode(RunHistory.Start.self, from: Data(first))
        else { throw NotUnderstood() }
        history = RunHistory(start)
        for row in rows.dropFirst() {
            // The lines after one that can't be read are no use without it. All that counts is then written again.
            guard let line = try? decoder.decode(RunHistory.Line.self, from: Data(row)) else {
                isComplete = false
                break
            }
            history.add(line)
        }
    }

    /// Adds what happened, and comes back when it is on disk. If that fails, the run is still in `history`,
    /// and the next call writes all of it.
    public mutating func add(_ steps: [RunStep], at date: Date) throws {
        let lines = steps.map { RunHistory.Line(at: date, step: $0) }
        for line in lines { history.add(line) }
        guard isComplete, let file = try? FileHandle(forUpdating: url) else {
            // If this fails too, the next call still has to write all of it.
            isComplete = false
            let all = try history.lines.map(Self.encode).reduce(Self.encode(history.start), +)
            try all.write(to: url, options: .atomic)
            isComplete = true
            return
        }
        guard !lines.isEmpty else { return }
        defer { try? file.close() }
        isComplete = false
        try file.truncate(atOffset: Self.endOfLastLine(file))
        try file.write(contentsOf: lines.map(Self.encode).reduce(Data(), +))
        try file.synchronize()
        isComplete = true
    }

    /// The user keeps the run, and isn't asked again after a crash. If the watch went off in the middle of it,
    /// it counts up to its last line.
    public mutating func keep() throws {
        try add(
            history.missingEnd + [RunStep(mark: history.state.last, what: .kept)], at: history.lastLineAt)
    }

    /// The user doesn't want the run. The file goes once Health doesn't have it either.
    public mutating func drop() throws {
        try add([RunStep(mark: history.state.last, what: .dropped)], at: history.lastLineAt)
    }

    /// Also what was set aside of the same run. Alone it would look like a run that was lost.
    public func delete() throws {
        if !Self.isAside(url) { try? FileManager.default.removeItem(at: Self.aside(url)) }
        try FileManager.default.removeItem(at: url)
    }

    /// The logs that are still there, also those that were set aside, unless their run has another one.
    public static func files(in folder: URL) -> [URL] {
        let files =
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let logs = files.filter { $0.pathExtension == "jsonl" }
        let names = Set(logs.map { $0.deletingPathExtension().lastPathComponent })
        return logs
            + files.filter { isAside($0) && !names.contains($0.deletingPathExtension().lastPathComponent) }
    }

    /// Renames a file that nobody can read now, so that another log can have its name. A later version may
    /// understand it, so it stays until its run is saved without it.
    public static func setAside(_ url: URL) throws {
        try FileManager.default.moveItem(at: url, to: aside(url))
    }

    public static func isAside(_ url: URL) -> Bool { url.pathExtension == asideExtension }

    private static func aside(_ url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension(asideExtension)
    }

    private static let asideExtension = "unread"

    private static func encode(_ value: some Encodable) throws -> Data {
        try JSONEncoder().encode(value) + Data([UInt8(ascii: "\n")])
    }

    /// Behind the last line break. A line that a crash cut off is written over.
    private static func endOfLastLine(_ file: FileHandle) throws -> UInt64 {
        let size = try file.seekToEnd()
        var start = size
        while start > 0 {
            let from = start > 4096 ? start - 4096 : 0
            try file.seek(toOffset: from)
            let chunk = try file.read(upToCount: Int(start - from)) ?? Data()
            if let index = chunk.lastIndex(of: UInt8(ascii: "\n")) {
                return from + UInt64(index - chunk.startIndex) + 1
            }
            start = from
        }
        return 0
    }
}
