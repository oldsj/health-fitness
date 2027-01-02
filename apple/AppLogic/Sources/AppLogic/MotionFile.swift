import Foundation
import Store

// How the wrist moved during a lift, for the speed of the bar. It is an extra: a set is on disk before anything here
// hears of it, and nothing here can fail in a way that the lift notices.
//
// The watch writes one folder for each lift. Once the lift is over, the sets are cut out of it, and the rest is deleted.
// The files of the sets go to the phone.

/// The format, version 1, for the files of the sets and for what the watch writes during the lift. Little endian:
///
/// - 16 bytes: `LMO1`, samples a second that were asked for (u16), zero (u16), the time of the first sample (i64,
///   microseconds since 1970).
/// - 16 bytes for each sample: microseconds since the first one (u32), acceleration without gravity (3 × i16, 1/2048 g),
///   gravity (3 × i16, 1/16384 g). The times strictly rise.
///
/// `core/crates/bar` reads it. The name of a set's file is the ID of the set.
enum MotionFile {
    static let rate = 100
    static let headerBytes = 16
    static let sampleBytes = 16
    private static let mark = Data("LMO1".utf8)

    static func header(at start: Int64) -> Data {
        var data = mark
        data.append(UInt16(rate))
        data.append(UInt16(0))
        data.append(start)
        return data
    }

    /// When the first sample was taken. `nil` if it isn't such a file.
    static func start(of data: Data) -> Int64? {
        guard data.count >= headerBytes, data.prefix(4) == mark else { return nil }
        return data.withUnsafeBytes {
            Int64(littleEndian: $0.loadUnaligned(fromByteOffset: 8, as: Int64.self))
        }
    }

    static func start(of url: URL) -> Int64? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        return (try? file.read(upToCount: headerBytes)).flatMap { start(of: $0) }
    }

    static func sample(after: UInt32, _ acceleration: SIMD3<Double>, _ gravity: SIMD3<Double>) -> Data {
        var data = Data(capacity: sampleBytes)
        data.append(after)
        for (values, unit) in [(acceleration, 2_048.0), (gravity, 16_384.0)] {
            for axis in 0..<3 {
                let value = (values[axis] * unit).rounded()
                data.append(value.isNaN ? 0 : Int16(min(max(value, -32_768), 32_767)))
            }
        }
        return data
    }

    /// Each sample with its time. What a crash cut off at the end is left out.
    static func forEachSample(in data: Data, _ body: (_ time: Int64, _ values: Data) -> Void) {
        guard let start = start(of: data) else { return }
        let first = data.startIndex + headerBytes
        for index in 0..<(data.count - headerBytes) / sampleBytes {
            let place = first + index * sampleBytes
            let after = data.withUnsafeBytes {
                UInt32(
                    littleEndian: $0.loadUnaligned(
                        fromByteOffset: headerBytes + index * sampleBytes, as: UInt32.self))
            }
            body(start + Int64(after), data[place + 4..<place + sampleBytes])
        }
    }
}

extension Data {
    fileprivate mutating func append(_ value: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

extension Date {
    var microseconds: Int64 { Int64((timeIntervalSince1970 * 1_000_000).rounded()) }
}

/// The part of a lift in which one set was done.
public struct MotionWindow: Equatable, Sendable {
    let set: RecordID
    let from: Date
    let to: Date
}

/// Where the motion is, in the folder of the database: `lifts` for what the watch writes, and `sets`, on both devices.
public struct MotionFolder: Sendable {
    /// The most that is kept. The oldest goes first.
    public static let mostOnPhone = 200_000_000
    public static let mostOnWatch = 50_000_000
    /// So much stays free for everything else, above all for the sets themselves.
    static let leastFree = 200_000_000
    /// Under a second is no set.
    private static let fewestSamples = 100
    /// Far more than a set can have.
    private static let mostInSet = 1_000_000

    struct NoRoom: Error {}

    private let lifts: URL
    private let sets: URL

    public init(in folder: URL) {
        let motion = folder.appending(path: "Motion", directoryHint: .isDirectory)
        lifts = motion.appending(path: "lifts", directoryHint: .isDirectory)
        sets = motion.appending(path: "sets", directoryHint: .isDirectory)
    }

    private func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    // MARK: Sets

    public func file(of set: RecordID) -> URL { sets.appending(path: "\(set.text).lmo") }

    public func setsHere() -> [RecordID] {
        contents(of: sets).compactMap { RecordID($0.deletingPathExtension().lastPathComponent) }
    }

    public func remove(_ set: RecordID) { try? FileManager.default.removeItem(at: file(of: set)) }

    /// On the phone: keeps a file that came from the watch. The same one can come twice. Anything else is left where it is.
    public func take(_ url: URL, as set: RecordID) throws {
        guard MotionFile.start(of: url) != nil, size(of: url) <= Self.mostInSet else { return }
        try FileManager.default.createDirectory(at: sets, withIntermediateDirectories: true)
        remove(set)
        try FileManager.default.moveItem(at: url, to: file(of: set))
    }

    // MARK: A lift

    func part(of lift: RecordID, at start: Int64) throws -> URL {
        let folder = lifts.appending(path: lift.text, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "\(start).lmo")
    }

    func liftsHere() -> [RecordID] { contents(of: lifts).compactMap { RecordID($0.lastPathComponent) } }

    private func parts(of lift: RecordID) -> [URL] {
        contents(of: lifts.appending(path: lift.text)).sorted { start(of: $0) < start(of: $1) }
    }

    func removeLift(_ lift: RecordID) {
        try? FileManager.default.removeItem(at: lifts.appending(path: lift.text))
    }

    /// Writes a file for each set that has motion, and only then deletes what it was cut from. If it stops halfway, it all
    /// happens again the next time, with the same files.
    public func cut(_ due: MotionDue) throws {
        var cuts: [RecordID: (start: Int64, data: Data)] = [:]
        let windows = due.windows.map { ($0.set, $0.from.microseconds...$0.to.microseconds) }
        var last = Int64.min
        for part in due.windows.isEmpty
            ? [] : due.lifts.flatMap(parts).sorted(by: { start(of: $0) < start(of: $1) })
        {
            MotionFile.forEachSample(in: try Data(contentsOf: part)) { time, values in
                // Parts overlap if the clock was set back.
                guard time > last else { return }
                last = time
                for (set, span) in windows where span.contains(time) {
                    let start = cuts[set]?.start ?? time
                    guard let after = UInt32(exactly: time - start) else { continue }
                    var sample = Data(capacity: MotionFile.sampleBytes)
                    sample.append(after)
                    sample.append(values)
                    cuts[set, default: (time, MotionFile.header(at: time))].data.append(sample)
                }
            }
        }
        if !cuts.isEmpty {
            try FileManager.default.createDirectory(at: sets, withIntermediateDirectories: true)
        }
        for (set, cut) in cuts
        where cut.data.count >= MotionFile.headerBytes + Self.fewestSamples * MotionFile.sampleBytes {
            try cut.data.write(to: file(of: set), options: .atomic)
        }
        due.lifts.forEach(removeLift)
    }

    // MARK: Space

    private func size(of url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    /// One that can't be read counts as the oldest.
    private func start(of url: URL) -> Int64 { MotionFile.start(of: url) ?? 0 }

    private var all: [URL] { contents(of: sets) + contents(of: lifts).flatMap(contents) }

    public var bytes: Int { all.reduce(0) { $0 + size(of: $1) } }

    /// Deletes the oldest until the rest fits.
    public func trim(to most: Int) {
        var left = bytes
        guard left > most else { return }
        for file in all.sorted(by: { start(of: $0) < start(of: $1) }) where left > most {
            left -= size(of: file)
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// The user deleted all there was by then. What was recorded later stays.
    public func removeAll(until date: Date) throws {
        for file in all where start(of: file) <= date.microseconds {
            try FileManager.default.removeItem(at: file)
        }
        for lift in liftsHere() where parts(of: lift).isEmpty { removeLift(lift) }
    }

    /// Before more is written. A full watch has to keep its room for the sets.
    func makeRoom(leavingFree least: Int = leastFree) throws {
        trim(to: Self.mostOnWatch)
        // A new one, because a URL remembers what it was asked.
        let free = try URL(filePath: lifts.path).resourceValues(forKeys: [.volumeAvailableCapacityKey])
            .volumeAvailableCapacity
        guard let free, free >= least else { throw NoRoom() }
    }
}

/// On the watch: writes the motion of one lift. Use it from one queue, never the main one. After an error it is of no use
/// anymore, and the lift goes on without.
public final class MotionWriter {
    private let folder: MotionFolder
    private let lift: RecordID
    private var handle: FileHandle?
    private var start: Int64 = 0
    private var last: Int64 = 0
    private var buffer = Data()

    /// The times in a file end after 71 minutes, and a crash or a full watch costs at most one part.
    private static let longestPart: Int64 = 600_000_000
    /// 5 seconds. So much is lost if the app is stopped.
    private static let bufferBytes = 500 * MotionFile.sampleBytes

    public init(_ folder: MotionFolder, _ lift: RecordID) { (self.folder, self.lift) = (folder, lift) }

    /// - Parameters:
    ///   - acceleration: Without gravity, in g.
    ///   - gravity: In g.
    public func add(at date: Date, _ acceleration: SIMD3<Double>, _ gravity: SIMD3<Double>) throws {
        let time = date.microseconds
        // The clock was set back, or the part is long enough.
        if handle != nil, time < last - 1_000_000 || time - start >= Self.longestPart { try close() }
        if handle == nil { try open(at: time) } else if time <= last { return }
        last = time
        buffer.append(MotionFile.sample(after: UInt32(time - start), acceleration, gravity))
        if buffer.count >= Self.bufferBytes { try flush() }
    }

    private func open(at time: Int64) throws {
        let url = try folder.part(of: lift, at: time)
        try folder.makeRoom()
        try MotionFile.header(at: time).write(to: url, options: .withoutOverwriting)
        let new = try FileHandle(forWritingTo: url)
        try new.seekToEnd()
        (handle, start) = (new, time)
    }

    private func flush() throws {
        try handle?.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    public func close() throws {
        defer { (handle, buffer) = (nil, Data()) }
        try flush()
        try handle?.close()
    }
}
