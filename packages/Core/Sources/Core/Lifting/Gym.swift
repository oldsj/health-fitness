/// What there is to lift. Every number is in thousandths of the gym's unit.
public struct Gym: Hashable, Codable, Sendable {
    public var unit: WeightUnit
    public var bar: Int
    public var plates: [Plate]
    /// Weight of one dumbbell.
    public var dumbbells: [Int]
    /// By exercise: a different bar, a machine's weights, and how much help an
    /// assisted exercise can give (positive numbers).
    public var otherBars: [String: Int]
    public var pins: [String: [Int]]
    public var assistance: [String: [Int]]

    public init(
        unit: WeightUnit, bar: Int, plates: [Plate], dumbbells: [Int] = [], otherBars: [String: Int] = [:],
        pins: [String: [Int]] = [:], assistance: [String: [Int]] = [:]
    ) {
        self.unit = unit
        self.bar = bar
        self.plates = plates
        self.dumbbells = dumbbells
        self.otherBars = otherBars
        self.pins = pins
        self.assistance = assistance
    }

    public struct Plate: Hashable, Codable, Sendable {
        public var weight: Int
        public var pairs: Int

        public init(_ weight: Int, pairs: Int) {
            self.weight = weight
            self.pairs = pairs
        }
    }

    /// The plates for one side of the bar, heaviest first. `nil` if they can't make this weight.
    public func platesPerSide(for weight: Weight, exerciseID: String) -> [Int]? {
        let onBar = weight.milli - (otherBars[exerciseID] ?? bar)
        guard weight.unit == unit, onBar >= 0, onBar % 2 == 0 else { return nil }
        let sizes = plates.filter { $0.weight > 0 && $0.pairs > 0 }.sorted { $0.weight > $1.weight }
        var deadEnds: Set<[Int]> = []
        func fill(_ left: Int, from index: Int) -> [Int]? {
            if left == 0 { return [] }
            guard index < sizes.count, !deadEnds.contains([left, index]) else { return nil }
            let size = sizes[index]
            for count in stride(from: min(size.pairs, left / size.weight), through: 0, by: -1) {
                if let rest = fill(left - count * size.weight, from: index + 1) {
                    return Array(repeating: size.weight, count: count) + rest
                }
            }
            deadEnds.insert([left, index])
            return nil
        }
        return fill(onBar / 2, from: 0)
    }
}

extension Gym {
    /// Every weight that can be on one side of the bar.
    func sidesWithPlates() -> [Int] { Self.sums(plates) }

    /// Every total these plates can make, from nothing to half a ton.
    static func sums(_ plates: [Plate]) -> [Int] {
        let plates = plates.filter { $0.weight > 0 && $0.pairs > 0 }
        var grain = 0
        for plate in plates {
            var (a, b) = (grain, plate.weight)
            while b != 0 { (a, b) = (b, a % b) }
            grain = a
        }
        guard grain > 0 else { return [0] }
        let most = plates.reduce(0) { min(500_000, $0 + $1.weight * min($1.pairs, 500_000 / $1.weight + 1)) }
        var reachable = [Bool](repeating: false, count: most / grain + 1)
        reachable[0] = true
        for plate in plates {
            let size = plate.weight / grain
            var used = [Int](repeating: 0, count: reachable.count)
            for total in stride(from: size, to: reachable.count, by: 1)
            where !reachable[total] && reachable[total - size] && used[total - size] < plate.pairs {
                reachable[total] = true
                used[total] = used[total - size] + 1
            }
        }
        return reachable.indices.filter { reachable[$0] }.map { $0 * grain }
    }
}

/// Every weight the user can load for one exercise in one gym, and how to move between them.
public struct LoadableWeights: Hashable, Sendable {
    public let unit: WeightUnit
    /// Thousandths of `unit`, lightest first. Assistance is negative.
    public let values: [Int]
    /// `nil` means the next one there is.
    let step: Weight?
    let isAdded: Bool

    public init(for exercise: LiftExercise, in gym: Gym, config: LiftConfig = LiftConfig()) {
        unit = gym.unit
        isAdded = exercise.equipment == .added
        switch exercise.equipment {
        case .barbell:
            let bar = gym.otherBars[exercise.id] ?? gym.bar
            values = gym.sidesWithPlates().map { bar + 2 * $0 }
            step = exercise.step ?? config.barbellStep.weight(in: gym.unit)
        case .dumbbells:
            values = Set(gym.dumbbells.filter { $0 > 0 }).sorted()
            step = exercise.step
        case .machine:
            values = Set((gym.pins[exercise.id] ?? []).filter { $0 > 0 }).sorted()
            step = exercise.step
        case .added:
            // Plates hang from a belt one at a time, so a pair counts as two.
            let single = gym.plates.map { Gym.Plate($0.weight, pairs: $0.pairs * 2) }
            let help = Set((gym.assistance[exercise.id] ?? []).filter { $0 > 0 }.map { -$0 })
            values = help.sorted() + Gym.sums(single)
            step = exercise.step ?? config.addedStep.weight(in: gym.unit)
        }
    }

    public func contains(_ weight: Weight) -> Bool {
        guard weight.unit == unit else { return false }
        let index = firstIndex(atOrAbove: weight.mass)
        return index < values.count && values[index] == weight.milli
    }

    /// The weight to use here for one that may come from another gym or unit. Never
    /// more than 10% heavier if there is anything lighter. `nil` if nothing fits, such
    /// as help the gym doesn't have.
    public func fit(_ weight: Weight) -> Weight? {
        guard let near = nearest(weight.mass) else { return nil }
        if weight.milli > 0, near.mass > weight.mass / 100 * 110 { return below(weight) ?? near }
        return near
    }

    /// `percent` lighter, rounded to the nearest, ties down. Always lighter than
    /// `weight`, unless it's already the lightest there is.
    ///
    /// A percentage of added weight or assistance says nothing about the whole load,
    /// so there every 5% is one step back.
    public func cut(_ weight: Weight, percent: Int) -> Weight? {
        guard let lightest = values.first else { return nil }
        var target = weight.mass / 100 * Int64(100 - percent)
        if isAdded, let step { target = weight.mass - Int64((percent + 4) / 5) * step.mass }
        guard let near = nearest(max(target, self[0].mass)) else { return nil }
        if near.isLighter(than: weight) { return near }
        return below(weight) ?? Weight(milli: lightest, unit: unit)
    }

    /// The lightest weight at or above this many steps more. `nil` if there is nothing heavier.
    public func up(from weight: Weight, steps: Int = 1) -> Weight? {
        guard let step else {
            var result: Weight?
            for _ in 0..<steps { result = above(result ?? weight) ?? result }
            return result
        }
        let target = weight.mass + Int64(steps) * step.mass
        // Going from one unit to the other, "at or above" would skip a weight for a few grams.
        if weight.unit != unit || step.unit != unit, let near = nearest(target), weight.isLighter(than: near)
        {
            return near
        }
        let index = firstIndex(atOrAbove: target)
        let next = index < values.count ? self[index] : values.isEmpty ? nil : self[values.count - 1]
        return next.flatMap { weight.isLighter(than: $0) ? $0 : nil }
    }

    func nearest(_ mass: Int64) -> Weight? {
        guard !values.isEmpty else { return nil }
        if mass < 0, values[0] >= 0 { return nil }
        let index = firstIndex(atOrAbove: mass)
        if index == values.count { return self[index - 1] }
        if index == 0 { return self[0] }
        return self[index].mass - mass < mass - self[index - 1].mass ? self[index] : self[index - 1]
    }

    func below(_ weight: Weight) -> Weight? {
        let index = firstIndex(atOrAbove: weight.mass)
        return index > 0 ? self[index - 1] : nil
    }

    private func above(_ weight: Weight) -> Weight? {
        let index = firstIndex(atOrAbove: weight.mass + 1)
        return index < values.count ? self[index] : nil
    }

    private subscript(index: Int) -> Weight { Weight(milli: values[index], unit: unit) }

    private func firstIndex(atOrAbove mass: Int64) -> Int {
        var (low, high) = (0, values.count)
        while low < high {
            let middle = (low + high) / 2
            if self[middle].mass < mass { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
