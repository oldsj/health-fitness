/// The kinds of hard sessions. The raw values are the ones that picks save.
public enum HardSession: String, Hashable, Codable, Sendable, CaseIterable {
    /// Quick and relaxed.
    case quick
    case short = "short_repeats"
}

/// The hard part of a quality run: sets of repeats, done in order. Easy minutes go before and after it.
public struct QualitySession: Hashable, Codable, Sendable {
    /// `nil` for one that is none of the kinds.
    public var kind: HardSession?
    public var sets: [Repeats]
    /// From 1 to 10.
    public var effort: Int
    /// What to hold the hard parts to, such as the pace of a race. `nil` leaves it to the rules.
    public var target: RunDetails.Step.Target?

    public struct Repeats: Hashable, Codable, Sendable {
        public var count: Int
        /// One hard part, by time or by distance.
        public var hard: RunDetails.Length
        /// Easy seconds after each. 0 for none.
        public var easySeconds: Int

        public init(_ count: Int, _ hard: RunDetails.Length, easySeconds: Int) {
            self.count = count
            self.hard = hard
            self.easySeconds = easySeconds
        }
    }

    public init(
        _ sets: [Repeats], effort: Int, kind: HardSession? = nil, target: RunDetails.Step.Target? = nil
    ) {
        self.kind = kind
        self.sets = sets
        self.effort = effort
        self.target = target
    }

    /// One set by time.
    public init(repeats: Int, hardSeconds: Int, easySeconds: Int, effort: Int) {
        self.init([Repeats(repeats, .seconds(hardSeconds), easySeconds: easySeconds)], effort: effort)
    }

    private enum OldKeys: String, CodingKey { case repeats, hardSeconds, easySeconds }

    /// Also reads the one set by time that this was before.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        kind = try saved.decodeIfPresent(HardSession.self, forKey: .kind)
        effort = try saved.decode(Int.self, forKey: .effort)
        target = try saved.decodeIfPresent(RunDetails.Step.Target.self, forKey: .target)
        if let sets = try saved.decodeIfPresent([Repeats].self, forKey: .sets) {
            self.sets = sets
        } else {
            let old = try decoder.container(keyedBy: OldKeys.self)
            let sets = [
                Repeats(
                    try old.decode(Int.self, forKey: .repeats),
                    .seconds(try old.decode(Int.self, forKey: .hardSeconds)),
                    easySeconds: try old.decode(Int.self, forKey: .easySeconds))
            ]
            self.sets = sets
            kind = [Self.light, .short].first { $0.sets == sets }?.kind
        }
    }

    // MARK: The kinds

    /// 6 × 30 seconds, quick and relaxed.
    public static let light = QualitySession(
        [Repeats(6, .seconds(30), easySeconds: 90)], effort: 6, kind: .quick)
    public static let short = QualitySession(
        [Repeats(6, .seconds(120), easySeconds: 120)], effort: 8, kind: .short)

    // MARK: How long it is

    /// This one, and then what is left of it on a day with less room. With less than the last one it
    /// isn't a quality run anymore.
    var sizes: [QualitySession] {
        var all = [self]
        while let last = all.last, last.sets.reduce(0, { $0 + $1.count }) > RunLengths.fewestRepeats {
            var shorter = last
            // The longest goes first, and of two the later one.
            let longest = last.sets.indices.reversed().max {
                last.sets[$0].hardMinutes(pace: 1) < last.sets[$1].hardMinutes(pace: 1)
            }!
            shorter.sets[longest].count -= 1
            shorter.sets.removeAll { $0.count <= 0 }
            all.append(shorter)
        }
        return all
    }

    /// The hard part, with the easy minutes between.
    ///
    /// - Parameter pace: Easy minutes a km.
    func minutes(pace: Double) -> Double {
        sets.reduce(0) { $0 + Double($1.count) * ($1.hardMinutes(pace: pace) + Double($1.easySeconds) / 60) }
    }

    /// How long easy running takes to go as far.
    func easyMinutes(pace: Double) -> Double {
        // Hard parts go further in a minute.
        sets.reduce(0) {
            $0 + Double($1.count)
                * ($1.hardMinutes(pace: pace) / Self.hardPaceShare + Double($1.easySeconds) / 60)
        }
    }

    /// A hard km takes about this share of an easy one.
    static let hardPaceShare = 0.8
}

extension QualitySession.Repeats {
    fileprivate func hardMinutes(pace: Double) -> Double {
        switch hard {
        case .seconds(let seconds): Double(seconds) / 60
        case .km(let km): km * pace * QualitySession.hardPaceShare
        case .tap: 0
        }
    }
}
