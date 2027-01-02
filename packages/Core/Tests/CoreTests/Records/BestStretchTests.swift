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

private func total(_ samples: [DistanceSample]) -> Double { samples.reduce(0) { $0 + $1.meters } }

private func find(_ samples: [DistanceSample], runMeters: Double? = nil) -> BestStretches {
    BestStretches(samples: samples, runMeters: runMeters ?? total(samples))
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
