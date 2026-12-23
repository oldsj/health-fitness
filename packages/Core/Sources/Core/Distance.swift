public enum DistanceUnit: String, Hashable, Codable, Sendable {
    case km, miles

    /// Down to half a kilometer or a quarter mile, in kilometers. Down, so that rounding
    /// never breaks a cap.
    public func roundedDown(km: Double) -> Double {
        let step = self == .km ? 0.5 : 1.609344 / 4
        // The nudge keeps 5 km from becoming 4.5 because it was stored as 4.9999999999.
        return max(0, (km / step + 1e-9).rounded(.down) * step)
    }
}
