public enum WeightUnit: String, Hashable, Codable, Sendable {
    case kg, lb
}

/// A weight exactly as it was entered: whole thousandths of its own unit.
///
/// It is never converted. `==` means entered the same way, so use
/// `isLighter(than:)` to compare across units. For bodyweight exercises it is
/// signed: added weight is positive, assistance is negative.
public struct Weight: Hashable, Codable, Sendable {
    public let milli: Int
    public let unit: WeightUnit

    public init(milli: Int, unit: WeightUnit) {
        self.milli = milli
        self.unit = unit
    }

    public static func kg(_ value: Double) -> Weight {
        Weight(milli: Int((value * 1000).rounded()), unit: .kg)
    }

    public static func lb(_ value: Double) -> Weight {
        Weight(milli: Int((value * 1000).rounded()), unit: .lb)
    }

    public var value: Double { Double(milli) / 1000 }

    public func isLighter(than other: Weight) -> Bool { mass < other.mass }

    /// For display, charts and records only. Nothing converted is ever stored.
    public func value(in other: WeightUnit) -> Double {
        if unit == other { return value }
        return unit == .lb ? value * 0.45359237 : value / 0.45359237
    }

    /// Exact in both units: 1 lb is 0.45359237 kg. The extra factor of 100 keeps
    /// whole percentages exact too. `Int64` because `Int` is 32 bits on some watches.
    var mass: Int64 { Int64(milli) * (unit == .kg ? 100_000_000 : 45_359_237) * 100 }

    func lighter(of other: Weight?) -> Weight {
        guard let other, other.isLighter(than: self) else { return self }
        return other
    }
}
