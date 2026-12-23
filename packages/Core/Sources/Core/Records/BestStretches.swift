import Foundation

/// Distance covered between two moments, as Health saved it.
public struct DistanceSample: Hashable, Sendable {
    public let source: SampleSource
    public let start: Date
    public let end: Date
    public let meters: Double

    public init(source: SampleSource, start: Date, end: Date, meters: Double) {
        self.source = source
        self.start = start
        self.end = end
        self.meters = meters
    }
}

/// The fastest stretch of a run for each distance it covers, by the clock: pauses count.
///
/// Where the samples leave room for doubt, the time is the slower one, or there is none.
public struct BestStretches: Hashable, Codable, Sendable {
    /// `false` if the samples are missing, too coarse, or don't add up to the run.
    public let isTrusted: Bool
    /// Thousandths of a second.
    public let times: [RunDistance: Int]

    /// `runMeters` is the workout's own distance. Samples can be in any order and from
    /// several devices. One device is used, never a mix.
    public init(samples: [DistanceSample], runMeters: Double, config: RecordConfig = RecordConfig()) {
        let bySource = Dictionary(grouping: samples, by: \.source)
        let sources = bySource.sorted {
            ($0.key.isWatch ? 0 : 1, $0.key.id) < ($1.key.isWatch ? 0 : 1, $1.key.id)
        }
        for (_, samples) in sources {
            guard let track = SampleTrack(samples, runMeters: runMeters, config: config) else { continue }
            var times: [RunDistance: Int] = [:]
            for distance in RunDistance.allCases
            where distance.meters >= config.stretchMinMeters && distance.meters <= runMeters + 0.001 {
                times[distance] = track.best(distance.meters).map { Int(($0 * 1000).rounded()) }
            }
            self.init(isTrusted: true, times: times)
            return
        }
        self.init(isTrusted: false, times: [:])
    }

    /// As read back from storage.
    public init(isTrusted: Bool, times: [RunDistance: Int]) {
        self.isTrusted = isTrusted
        self.times = times
    }
}

/// One device's samples in order, with running totals.
private struct SampleTrack {
    struct Piece {
        var start: Double
        var end: Double
        var meters: Double
        /// When a stretch that includes the whole piece starts. Earlier than `start` after a gap.
        var fullStart: Double
        /// Meters from the start of the run to the start and end of this piece.
        var from = 0.0
        var to = 0.0
        /// Overlaps another sample, or is faster than anyone runs.
        var isWrong = false
        var splitsAtStart = false
        var splitsAtEnd = false
    }

    private var pieces: [Piece] = []
    /// Totals before each piece, and one more at the end.
    private var wrong = [0]
    private var coarse = [0.0]
    private let config: RecordConfig

    init?(_ samples: [DistanceSample], runMeters: Double, config: RecordConfig) {
        self.config = config
        guard runMeters.isFinite, runMeters > 0 else { return nil }
        var all: [Piece] = []
        for sample in samples {
            let start = sample.start.timeIntervalSinceReferenceDate
            let end = sample.end.timeIntervalSinceReferenceDate
            guard start.isFinite, end.isFinite, end >= start, sample.meters.isFinite, sample.meters >= 0
            else { return nil }
            if end == start, sample.meters == 0 { continue }
            all.append(Piece(start: start, end: end, meters: sample.meters, fullStart: start))
        }
        all.sort { ($0.start, $0.end, $0.meters) < ($1.start, $1.end, $1.meters) }
        for piece in all {
            // The same sample twice is one sample.
            if let last = pieces.last, last.start == piece.start, last.end == piece.end,
                last.meters == piece.meters
            {
                continue
            }
            pieces.append(piece)
        }

        let total = pieces.reduce(0) { $0 + $1.meters }
        guard total > 0, abs(total - runMeters) <= runMeters * config.sampleTotalMargin / 100
        else { return nil }
        // Samples that add up to more than the run would make every stretch too fast.
        let scale = min(1, runMeters / total)

        /// The piece that ends last so far.
        var last: Int?
        var meters = 0.0
        for index in pieces.indices {
            var piece = pieces[index]
            let seconds = piece.end - piece.start
            if piece.meters * config.fastestPace > seconds * 1000 { piece.isWrong = true }
            var isAfterGap = false
            if let last {
                let lastEnd = pieces[last].end
                if piece.start < lastEnd - 0.01 {
                    piece.isWrong = true
                    pieces[last].isWrong = true
                } else if piece.start - lastEnd > config.sampleGapSeconds {
                    isAfterGap = true
                    piece.fullStart = lastEnd
                }
            }
            piece.splitsAtEnd = seconds <= config.splitSampleSeconds
            piece.splitsAtStart = piece.splitsAtEnd && !isAfterGap
            piece.from = meters
            meters += piece.meters * scale
            piece.to = meters
            pieces[index] = piece
            if last.map({ piece.end >= pieces[$0].end }) ?? true { last = index }
        }
        for piece in pieces {
            wrong.append(wrong.last! + (piece.isWrong ? 1 : 0))
            coarse.append(coarse.last! + (piece.meters > config.coarseSampleMeters ? piece.meters : 0))
        }
        guard coarse.last! <= runMeters * config.coarseShare / 100 else { return nil }
    }

    /// Seconds of the fastest stretch, or `nil` if none is measured well enough.
    ///
    /// The fastest one always starts at the start of a sample or ends at the end of one,
    /// so one pass over each is enough.
    func best(_ meters: Double) -> Double? {
        let slack = 0.001
        var best: Double?
        func consider(_ first: Int, _ last: Int, _ seconds: Double) {
            guard wrong[last + 1] == wrong[first],
                coarse[last + 1] - coarse[first] <= meters * config.coarseShare / 100,
                seconds < best ?? .infinity
            else { return }
            best = seconds
        }

        var last = 0
        for first in pieces.indices {
            let goal = pieces[first].from + meters
            while last < pieces.count, pieces[last].to < goal - slack { last += 1 }
            guard last < pieces.count else { break }
            let piece = pieces[last]
            let end = piece.splitsAtEnd ? moment(goal, in: piece) : piece.end
            consider(first, last, end - pieces[first].fullStart)
        }

        var first = 0
        for last in pieces.indices {
            let goal = pieces[last].to - meters
            guard goal >= -slack else { continue }
            while first < last, pieces[first + 1].from <= goal + slack { first += 1 }
            let piece = pieces[first]
            let start = piece.splitsAtStart ? moment(goal, in: piece) : piece.fullStart
            consider(first, last, pieces[last].end - start)
        }
        return best
    }

    /// When the runner got to `meters`, at an even pace within the piece.
    private func moment(_ meters: Double, in piece: Piece) -> Double {
        guard piece.to > piece.from else { return piece.start }
        let share = min(1, max(0, (meters - piece.from) / (piece.to - piece.from)))
        return piece.start + share * (piece.end - piece.start)
    }
}
