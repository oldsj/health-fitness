import Foundation
import Testing

@testable import Core

// Everything here is invented.

/// Samples one after the other. Without meters, nothing is recorded for that time.
private func samples(_ steps: [(seconds: Double, meters: Double?)], from source: SampleSource = watch)
    -> [DistanceSample]
{
    var time = Date(timeIntervalSinceReferenceDate: 800_000_000)
    return steps.compactMap { step in
        defer { time += step.seconds }
        return step.meters.map {
            DistanceSample(source: source, start: time, end: time + step.seconds, meters: $0)
        }
    }
}

/// 5 seconds a sample.
private func steady(_ meters: Double, pace: Double) -> [(seconds: Double, meters: Double?)] {
    Array(repeating: (5, 5000 / pace), count: Int((meters * pace / 5000).rounded()))
}

private func total(_ samples: [DistanceSample]) -> Double { samples.reduce(0) { $0 + $1.meters } }

private func find(_ samples: [DistanceSample], runMeters: Double? = nil) -> BestStretches {
    BestStretches(samples: samples, runMeters: runMeters ?? total(samples))
}

@Test func fastPartOfARunIsFound() {
    let run = samples(steady(3000, pace: 400) + steady(1000, pace: 250) + steady(3000, pace: 400))
    let found = find(run.reversed())
    #expect(found.isTrusted)
    #expect(found.times[.k1] == 250_000)
    #expect(found.times[.mile] == 250_000 + 243_738)
    #expect(found.times[.k10] == nil && found.times[.m800] == nil)
    // Not covered by the run's own distance.
    #expect(find(samples(steady(5000, pace: 300)), runMeters: 4990).times[.k5] == nil)
}

@Test func twoDevicesAndDoubledSamplesAreCountedOnce() {
    let run = samples(steady(6000, pace: 300))
    let other = samples(steady(6000, pace: 280), from: phone)
    #expect(find(run + other + run, runMeters: 6000).times[.k5] == 1_500_000)
    // Half from each is a full run from neither.
    #expect(!find(run.prefix(180) + other.suffix(180), runMeters: 6000).isTrusted)
}

@Test func aPauseCountsAsTime() throws {
    let run = samples(steady(600, pace: 250) + [(120, nil)] + steady(600, pace: 250))
    #expect(try #require(find(run).times[.k1]) >= 370_000)
}

@Test func badSignalsNeverGiveARecord() throws {
    let config = RecordConfig()
    let honest = 300_000
    func k1(_ steps: [(seconds: Double, meters: Double?)], runMeters: Double? = nil) -> Int? {
        find(samples(steps), runMeters: runMeters).times[.k1]
    }
    let half = steady(900, pace: 300)

    // One sample every few minutes.
    #expect(!find(samples(Array(repeating: (180, 600), count: 15))).isTrusted)
    // Half a kilometer is missing.
    #expect(k1(half + [(150, nil)] + half, runMeters: 2300) == nil)
    // Jumps: at once, in one sample, and in the first sample after a pause.
    #expect(k1(half + [(0, 60)] + half) == nil)
    #expect(k1(half + [(5, 60)] + half) == nil)
    #expect(try #require(k1(half + [(60, nil), (10, 75)] + half)) >= honest)
    // The run's own distance is shorter than the samples say.
    #expect(try #require(k1(steady(3000, pace: 300), runMeters: 2930)) >= 307_000)
    // Someone who stops within a long sample didn't run its end any faster.
    #expect(try #require(k1(half + [(60, 90)] + half)) >= honest)
    // Part of a run saved twice by one device, at slightly different moments.
    let run = samples(steady(10_000, pace: 300))
    let twice = run[100..<112].map {
        DistanceSample(source: watch, start: $0.start + 2, end: $0.end + 2, meters: $0.meters)
    }
    #expect(try #require(find(run + twice, runMeters: 10_000).times[.k1]) >= honest)
    // Not a number, or time going backward.
    #expect(
        !find(
            run + [DistanceSample(source: watch, start: run[0].start, end: run[0].end, meters: .nan)],
            runMeters: 10_000
        ).isTrusted)
    #expect(config.fastestPace == 130)
    #expect(k1(steady(3000, pace: 125)) == nil)
}

/// Tries every start and end that could be fastest, looking at all samples each time.
private func slowBest(_ all: [DistanceSample], _ meters: Double) -> Double? {
    let starts = all.map { $0.start.timeIntervalSinceReferenceDate }
    let ends = all.map { $0.end.timeIntervalSinceReferenceDate }
    var from = [0.0]
    for sample in all { from.append(from.last! + sample.meters) }
    func isWrong(_ i: Int) -> Bool { all[i].meters / (ends[i] - starts[i]) > 1000 / 130 }
    func share(_ i: Int, _ at: Double) -> Double { (at - from[i]) / all[i].meters }

    var best: Double?
    for at in from + from.map({ $0 - meters }) where at >= -0.001 && at + meters <= from.last! + 0.001 {
        guard let i = all.indices.last(where: { from[$0] <= at + 0.001 }),
            let j = all.indices.first(where: { from[$0 + 1] >= at + meters - 0.001 }), i <= j,
            !(i...j).contains(where: { isWrong($0) || all[$0].meters > 100 })
        else { continue }
        let isAfterGap = i > 0 && starts[i] - ends[i - 1] > 10
        var start = isAfterGap ? ends[i - 1] : starts[i]
        if !isAfterGap, ends[i] - starts[i] <= 10 { start += share(i, at) * (ends[i] - starts[i]) }
        var end = ends[j]
        if ends[j] - starts[j] <= 10 { end = starts[j] + share(j, at + meters) * (ends[j] - starts[j]) }
        best = min(best ?? .infinity, end - start)
    }
    return best
}

@Test(arguments: 1...4)
func stretchesMatchASlowSearch(seed: UInt64) throws {
    var random = Seeded(state: seed)
    var steps: [(seconds: Double, meters: Double?)] = []
    for _ in 0..<500 {
        let seconds = Double.random(in: 2...14, using: &random)
        steps.append((seconds, seconds * Double.random(in: 2...5, using: &random)))
        if Int.random(in: 0..<60, using: &random) == 0 { steps.append((30, nil)) }
        if Int.random(in: 0..<200, using: &random) == 0 { steps.append((3, 40)) }
    }
    let run = samples(steps)
    let found = find(run.shuffled(using: &random))
    #expect(found.isTrusted)
    for distance in [RunDistance.k1, .mile, .k5] {
        let slow = slowBest(run, distance.meters).map { Int(($0 * 1000).rounded()) }
        // 1 ms for rounding.
        #expect(abs((found.times[distance] ?? -9) - (slow ?? -9)) <= 1, "\(distance)")
    }
}
