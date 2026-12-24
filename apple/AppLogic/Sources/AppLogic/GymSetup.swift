import Core
import Store

extension Gym {
    /// What most gyms have. The user checks it against their own.
    public static func usual(_ unit: WeightUnit) -> Gym {
        switch unit {
        case .kg:
            Gym(
                unit: .kg, bar: 20_000,
                plates: [
                    .init(20_000, pairs: 4), .init(15_000, pairs: 1), .init(10_000, pairs: 2),
                    .init(5_000, pairs: 2), .init(2_500, pairs: 2), .init(1_250, pairs: 1),
                ], dumbbells: weights(from: 2_000, to: 40_000, by: 2_000))
        case .lb:
            Gym(
                unit: .lb, bar: 45_000,
                plates: [
                    .init(45_000, pairs: 4), .init(35_000, pairs: 1), .init(25_000, pairs: 2),
                    .init(10_000, pairs: 2), .init(5_000, pairs: 2), .init(2_500, pairs: 1),
                ], dumbbells: weights(from: 5_000, to: 80_000, by: 5_000))
        }
    }

    public static func usualPins(_ unit: WeightUnit) -> [Int] {
        unit == .kg
            ? weights(from: 5_000, to: 100_000, by: 5_000) : weights(from: 10_000, to: 200_000, by: 10_000)
    }

    public static func usualHelp(_ unit: WeightUnit) -> [Int] {
        unit == .kg
            ? weights(from: 5_000, to: 50_000, by: 5_000) : weights(from: 10_000, to: 100_000, by: 10_000)
    }

    /// Plate sizes that are sold, heaviest first.
    public static func plateSizes(_ unit: WeightUnit) -> [Int] {
        unit == .kg
            ? [25_000, 20_000, 15_000, 10_000, 5_000, 2_500, 1_250, 1_000, 500]
            : [55_000, 45_000, 35_000, 25_000, 10_000, 5_000, 2_500, 1_250, 1_000]
    }

    /// At most 200 of them, so that a typing mistake doesn't make a list without an end.
    public static func weights(from first: Int, to last: Int, by step: Int) -> [Int] {
        guard first > 0, step > 0, last >= first else { return first > 0 ? [first] : [] }
        return Array(stride(from: first, through: last, by: step).prefix(200))
    }

    /// The same gym in the other unit. Plates of 20 kg aren't plates of 44.1 lb, so it starts from the
    /// usual ones.
    public func changed(to unit: WeightUnit) -> Gym {
        guard unit != self.unit else { return self }
        var gym = Gym.usual(unit)
        gym.pins = pins.mapValues { _ in Gym.usualPins(unit) }
        gym.assistance = assistance.mapValues { $0.isEmpty ? [] : Gym.usualHelp(unit) }
        let step = unit == .kg ? 2.5 : 5
        gym.otherBars = otherBars.mapValues { bar in
            let value = Weight(milli: bar, unit: self.unit).value(in: unit)
            return Int((value / step).rounded() * step * 1_000)
        }
        return gym
    }

    /// Gives a new exercise something to load.
    mutating func prepare(for id: String, _ exercise: LiftExercise) {
        if exercise.equipment == .machine, pins[id] == nil { pins[id] = Gym.usualPins(unit) }
    }

    public func bar(for exerciseID: String) -> Int { otherBars[exerciseID] ?? bar }
}
