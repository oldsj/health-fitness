import Foundation

/// Portrait, viewed from the screen. Positive lean means the top went right.
/// Positive tilt means the rear camera is pointing up.
public struct LiftAngles: Sendable, Equatable {
    public let lean: Double
    public let tilt: Double

    public init(x: Double, y: Double, z: Double) {
        lean = atan2(x, -y) * 180 / .pi
        tilt = atan2(z, hypot(x, y)) * 180 / .pi
    }

    init(lean: Double, tilt: Double) {
        self.lean = lean
        self.tilt = tilt
    }

    public var leanOK: Bool { abs(lean) <= 1 }
    public var tiltOK: Bool { abs(tilt) <= 5 }
    public var level: Bool { leanOK && tiltOK }

    /// Shortest way around, also when the top of the phone is pointing down.
    fileprivate func leanChange(from other: Self) -> Double {
        (lean - other.lean).remainder(dividingBy: 360)
    }
}

/// For the display only. At 30 samples a second, wait for a tenth of a second
/// of agreement before changing the sign at the edge of green.
public struct LiftLevel: Sendable {
    public private(set) var angles: LiftAngles
    public var level: Bool { angles.level }
    private var filtered: LiftAngles
    private var pending = 0

    public init(_ first: LiftAngles) {
        angles = first
        filtered = first
    }

    public mutating func update(_ next: LiftAngles) {
        filtered = LiftAngles(
            lean: (filtered.lean + next.leanChange(from: filtered) * 0.2).remainder(dividingBy: 360),
            tilt: filtered.tilt + (next.tilt - filtered.tilt) * 0.2)
        // Hold the numbers and the sign together while crossing a threshold.
        if filtered.level != level {
            pending += 1
            guard pending >= 3 else { return }
        }
        pending = 0
        angles = filtered
    }
}

/// Keep only the start and the largest angular separation of the gravity
/// vectors. A short bump or a return to the starting angle still counts.
public struct LiftMovement: Sendable {
    public let start: LiftAngles
    public private(set) var largestChange = 0.0
    public var rough: Bool { largestChange > 1 }

    public init(_ start: LiftAngles) {
        self.start = start
    }

    public mutating func measure(_ next: LiftAngles) {
        let radians = Double.pi / 180
        let halfLean = sin(next.leanChange(from: start) * radians / 2)
        let halfTilt = sin((next.tilt - start.tilt) * radians / 2)
        let change =
            halfTilt * halfTilt + halfLean * halfLean
            * cos(start.tilt * radians) * cos(next.tilt * radians)
        largestChange = max(largestChange, 2 * asin(sqrt(min(1, change))) / radians)
    }
}
