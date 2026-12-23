/// A sign that today should be easier. One alone is common and usually noise.
public enum CautionSign: Hashable, Codable, Sendable {
    /// From sleep or recovery.
    case recovery(RecoveryCaution)
    case tired
    /// This week with today's run against the usual week.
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
    public var points: Int { signs.reduce(0) { $0 + $1.points } }

    init(recovery: RecoveryReport?, feel: Feel?, acwr: Double?, pain: [PainStatus], _ config: Config) {
        var signs = recovery?.cautions.map(CautionSign.recovery) ?? []
        if feel == .tired { signs.append(.tired) }
        if let acwr, acwr > config.training.acwrHigh { signs.append(.highRatio(acwr)) }
        // Once, however many there are. `worse` and `stop` count too: a day must not get
        // lighter because a spot got more serious.
        if pain.contains(where: { $0.state >= .watch }) { signs.append(.soreSpot) }
        self.signs = signs
    }
}
