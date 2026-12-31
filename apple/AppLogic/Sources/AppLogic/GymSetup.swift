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
        gym.plateOrder = plateOrder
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

// MARK: Ready-made plates

/// Plates that are sold together, to begin from. The user changes any color and says how many pairs there are. Where
/// each comes from is in docs/architecture.md.
public struct PlateSet: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let unit: WeightUnit
    public let plates: [Gym.Plate]

    private init(_ id: String, _ name: String, _ unit: WeightUnit, _ plates: [Gym.Plate]) {
        self.id = id
        self.name = name
        self.unit = unit
        self.plates = plates
    }

    private static func bumper(_ weight: Int, _ color: Gym.Plate.Color, pairs: Int = 1) -> Gym.Plate {
        Gym.Plate(weight, pairs: pairs, color, .bumper, diameter: 450)
    }

    private static func small(_ weight: Int, _ color: Gym.Plate.Color, _ diameter: Int) -> Gym.Plate {
        Gym.Plate(weight, pairs: 1, color, .small, diameter: diameter)
    }

    /// Without a diameter, because it differs from maker to maker.
    private static func iron(_ weights: [Int]) -> [Gym.Plate] {
        weights.map { Gym.Plate($0, pairs: 1, .gray, .iron) }
    }

    public static let all = [
        PlateSet(
            "kg-color", "Competition colors", .kg,
            [bumper(25_000, .red), bumper(20_000, .blue), bumper(15_000, .yellow), bumper(10_000, .green)]),
        PlateSet(
            "kg-small", "Small plates in competition colors", .kg,
            [
                small(5_000, .white, 230), small(2_500, .red, 210), small(2_000, .blue, 190),
                small(1_500, .yellow, 175), small(1_000, .green, 160), small(500, .white, 135),
            ]),
        PlateSet(
            "kg-black", "Black bumpers", .kg,
            [25_000, 20_000, 15_000, 10_000, 5_000].map { bumper($0, .black) }),
        PlateSet("kg-iron", "Iron", .kg, iron([20_000, 15_000, 10_000, 5_000, 2_500, 1_250])),
        PlateSet(
            "lb-color", "Color bumpers", .lb,
            [
                bumper(55_000, .red), bumper(45_000, .blue), bumper(35_000, .yellow), bumper(25_000, .green),
                // Not every line has these two.
                bumper(15_000, .black, pairs: 0), bumper(10_000, .black, pairs: 0),
            ]),
        PlateSet(
            "lb-change", "Color change plates", .lb,
            [
                small(10_000, .white, 230), small(5_000, .blue, 190), small(2_500, .green, 162),
                small(1_250, .white, 133),
            ]),
        PlateSet(
            "lb-fractional", "Color fractional plates", .lb,
            [
                small(1_000, .red, 130), small(750, .blue, 125), small(500, .yellow, 120),
                small(250, .green, 120),
            ]),
        PlateSet(
            "lb-black", "Black bumpers", .lb,
            [45_000, 35_000, 25_000, 15_000, 10_000].map { bumper($0, .black) }),
        PlateSet("lb-iron", "Iron", .lb, iron([45_000, 35_000, 25_000, 10_000, 5_000, 2_500])),
    ]
}

extension Gym {
    /// Adds the plates of a set. One of the same weight that nobody described yet is taken for it and keeps its pairs,
    /// so that nothing is counted twice.
    public mutating func add(_ set: PlateSet) {
        guard set.unit == unit else { return }
        for new in set.plates {
            if let index = plates.firstIndex(where: { $0.weight == new.weight && !$0.hasLook }) {
                (plates[index].color, plates[index].kind) = (new.color, new.kind)
                plates[index].diameter = new.diameter
            } else if !plates.contains(where: {
                ($0.weight, $0.color, $0.kind) == (new.weight, new.color, new.kind)
            }) {
                plates.append(new)
            }
        }
        plates.sort { $0.weight > $1.weight }
    }
}
