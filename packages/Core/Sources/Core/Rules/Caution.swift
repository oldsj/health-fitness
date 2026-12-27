/// A sign that today should be easier. One alone is common and usually noise.
public enum CautionSign: Hashable, Codable, Sendable {
    /// From last night.
    case recovery(RecoveryCaution)
    case tired
    /// This week with today's plan against the usual week: running, or else the load of all training. They are
    /// one sign, because a run is in both.
    case highRatio(Double)
    /// A sore spot in `watch` or worse.
    case soreSpot

    public var points: Int {
        switch self {
        case .recovery(let sign): sign.points
        case .tired, .highRatio, .soreSpot: 1
        }
    }
}

public struct Caution: Hashable, Codable, Sendable {
    public let signs: [CautionSign]
    /// What `highRatio` is about.
    let hasRunMore: Bool
    let hasTrainedMore: Bool
    public var points: Int { signs.reduce(0) { $0 + $1.points } }

    init(
        recovery: RecoveryReport?, feel: Feel?, acwr: Double?, loadRatio: Double?, pain: [PainStatus],
        _ config: Config
    ) {
        var signs = recovery?.cautions.map(CautionSign.recovery) ?? []
        if feel == .tired { signs.append(.tired) }
        let high = config.training.acwrHigh
        (hasRunMore, hasTrainedMore) = (acwr ?? 0 > high, loadRatio ?? 0 > high)
        if let ratio = [acwr, loadRatio].compactMap(\.self).first(where: { $0 > high }) {
            signs.append(.highRatio(ratio))
        }
        // Once, however many there are. `worse` and `stop` count too: a day must not get
        // lighter because a spot got more serious.
        if pain.contains(where: { $0.state >= .watch }) { signs.append(.soreSpot) }
        self.signs = signs
    }
}
