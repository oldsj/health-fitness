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
    }

    /// Goes on with the run after a crash.
    public var follower: RunFollower { RunFollower(script, from: state) }

    /// When each pause began and ended. One that never ended goes on until the last line.
    public var pauses: [DateInterval] {
        var pauses: [DateInterval] = []
        var began: Date?
        for line in lines {
            switch line.step.what {
            case .paused: began = line.at
            case .resumed:
                if let start = began { pauses.append(DateInterval(start: start, end: max(start, line.at))) }
                began = nil
            default: break
            }
        }
        if let began { pauses.append(DateInterval(start: began, end: max(began, lastLineAt))) }
        return pauses
    }

    /// When the run had gone on for that long, without the pauses.
    public func date(atSeconds seconds: Double) -> Date {
        var date = startedAt.addingTimeInterval(seconds)
        for pause in pauses where pause.start < date { date += pause.duration }
        return date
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
    public let url: URL
    public private(set) var history: RunHistory
    /// The file has every line of `history`.
    private var isComplete = false

    /// A new log. The folder has to be there. The file comes with the first `add`, which can be empty.
    public init(in folder: URL, script: RunScript, startedAt: Date, timeZone: TimeZone) {
        url = folder.appending(path: "\(script.id.uuidString).jsonl")
        history = RunHistory(.init(at: startedAt, timeZone: timeZone.identifier, script: script))
    }

    /// Opens one that is there. Fails if its first line can't be read.
    public init(reading url: URL) throws {
        self.url = url
        isComplete = true
        let data = try Data(contentsOf: url)
        var rows = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        // Whatever comes after the last line break was cut off while it was written.
        rows.removeLast()
        guard let first = rows.first else { throw CocoaError(.fileReadCorruptFile) }
        let decoder = JSONDecoder()
        history = RunHistory(try decoder.decode(RunHistory.Start.self, from: Data(first)))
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

    /// The watch went off during the run, and the user keeps what there is of it.
    public mutating func endAsLost() throws { try add(history.missingEnd, at: history.lastLineAt) }

    public func delete() throws { try FileManager.default.removeItem(at: url) }

    /// The logs that are still there.
    public static func files(in folder: URL) -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return (files ?? []).filter { $0.pathExtension == "jsonl" }
    }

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
