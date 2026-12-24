public enum DistanceUnit: String, Hashable, Codable, Sendable {
    case km, miles

    /// Down to half a kilometer or a quarter mile, in kilometers. Down, so that rounding
    /// never breaks a cap.
    ///
    /// - Parameter isGrowing: On the way to a race, to 0.1 km or 0.1 mile. Half a kilometer is more
    ///   than a 10% step for a run under 5 km, so such a run would never get any longer.
    public func roundedDown(km: Double, isGrowing: Bool = false) -> Double {
        let unit = self == .km ? 1 : 1.609344
        let parts = isGrowing ? 10.0 : self == .km ? 2 : 4
        // The nudge keeps 5 km from becoming 4.5 because it was stored as 4.9999999999.
        return max(0, (km / unit * parts + 1e-9).rounded(.down) / parts * unit)
    }
}
