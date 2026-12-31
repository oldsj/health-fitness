// The weights of the warm-ups with a barbell. Nobody needs those to be exact, so they are the ones that are quick to load.

extension Gym {
    /// A percentage of the first work set, and the reps with it.
    static let warmUpSteps = [(percent: 40, reps: 5), (percent: 60, reps: 3), (percent: 80, reps: 2)]

    /// The empty bar, and then up to three heavier ones. Always lighter than `work`, each heavier than the one before,
    /// and never with a fractional plate.
    ///
    /// Each step is rounded up to what needs few plates: two on a side at most, unless two can't reach it. Of all the
    /// ways to do that, the one with the fewest plates to put on and take off, also on the way to the work set.
    func warmUps(before work: Weight, exerciseID: String) -> [(weight: Weight, reps: Int)] {
        let empty = otherBars[exerciseID] ?? bar
        func share(_ thousandths: Int64) -> Int64 { Int64(work.milli) * thousandths / 1_000 }
        // 90% for two reps is still clearly lighter. Closer than that, a warm-up tires like a work set.
        let most = share(900)
        guard work.unit == unit, Int64(empty) <= most else { return [] }

        var simple = self
        simple.plates = plates.filter { Self.isForWarmUps($0.weight, unit) && $0.pairs > 0 }
        let values = simple.sidesWithPlates().map { empty + 2 * $0 }.filter { Int64($0) <= most }

        struct Load {
            let weight: Int
            let plates: [Int]
        }
        struct Way {
            var sets: [(weight: Weight, reps: Int)]
            var last: Load
            var leftOut = 0
            var handled = 0
            var total = 0

            mutating func handle(_ next: [Int]) {
                let same = zip(last.plates, next).prefix { $0 == $1 }.count
                handled += next.count + last.plates.count - same
            }
            var order: (Int, Int, Int) { (leftOut, handled, total) }
        }
        var ways = [
            Way(sets: [(Weight(milli: empty, unit: unit), 5)], last: Load(weight: empty, plates: []))
        ]
        for step in Self.warmUpSteps {
            let least = Int64(work.milli) * Int64(step.percent)
            // An eighth of the work weight up at most. The steps are a fifth apart, so none gets near the next one.
            let limit = share(Int64(step.percent) * 10 + 125)
            let fewest = max(2, simple.platesToReach((least + 99) / 100 - Int64(empty)))
            let loads = values.filter { Int64($0) * 100 >= least && Int64($0) <= limit }.compactMap { value in
                platesPerSide(for: Weight(milli: value, unit: unit), exerciseID: exerciseID).map {
                    Load(weight: value, plates: $0)
                }
            }.filter { load in
                load.plates.count <= fewest && load.plates.allSatisfy { Self.isForWarmUps($0, unit) }
            }
            var next = ways.map { way in
                var way = way
                way.leftOut += 1
                return way
            }
            for load in loads {
                // One that is hardly heavier than the one before isn't worth a set.
                let before = ways.filter { Int64(load.weight - $0.last.weight) * 10 >= Int64(work.milli) }
                let all = before.map { way in
                    var way = way
                    way.handle(load.plates)
                    way.total += load.weight
                    way.last = load
                    way.sets.append((Weight(milli: load.weight, unit: unit), step.reps))
                    return way
                }
                if let best = all.min(by: { $0.order < $1.order }) { next.append(best) }
            }
            ways = next
        }
        let plates = platesPerSide(for: work, exerciseID: exerciseID) ?? []
        for index in ways.indices { ways[index].handle(plates) }
        return ways.min { $0.order < $1.order }?.sets ?? []
    }

    /// 2.5 lb, 1.25 kg and more. The rest is for the last bit of a work set.
    static func isForWarmUps(_ plate: Int, _ unit: WeightUnit) -> Bool {
        Weight(milli: plate, unit: unit).mass >= Weight.lb(2.5).mass
    }

    /// How many plates on a side it takes to have this much on both, with the heaviest first.
    private func platesToReach(_ onBar: Int64) -> Int {
        var (left, count) = ((onBar + 1) / 2, 0)
        for plate in plates.sorted(by: { $0.weight > $1.weight }) where left > 0 {
            let used = min(Int64(plate.pairs), (left + Int64(plate.weight) - 1) / Int64(plate.weight))
            left -= used * Int64(plate.weight)
            count += Int(used)
        }
        return count
    }
}
