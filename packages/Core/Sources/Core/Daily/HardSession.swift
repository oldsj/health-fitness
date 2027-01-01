/// The kinds of hard sessions, in the order they come up when none has been done yet. The raw values
/// are the ones that picks save.
public enum HardSession: String, Hashable, Codable, Sendable, CaseIterable {
    /// Quick and relaxed.
    case quick
    case steady
    case short = "short_repeats"
    case pyramid
    case threshold
    case long = "long_repeats"
    /// Only on the way to a race with a target time. It never takes a turn.
    case racePace = "race_pace"

    /// Allowed from this many quality runs in the last 42 days. See "Which hard session" in
    /// `docs/running.md`.
    var fewestRuns: Int {
        switch self {
        case .quick: 0
        case .steady, .short, .pyramid: 2
        case .threshold, .long: 4
        case .racePace: .max
        }
    }
}

/// The hard part of a quality run: sets of repeats, done in order. Easy minutes go before and after it.
public struct QualitySession: Hashable, Codable, Sendable {
    /// `nil` for one that is none of the kinds.
    public var kind: HardSession?
    public var sets: [Repeats]
    /// From 1 to 10.
    public var effort: Int
    /// What to hold the hard parts to, such as the pace of a race. `nil` takes what the kind has: a pace
    /// from the user's own runs, or a feel.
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
    public static let long = QualitySession(
        [Repeats(5, .seconds(240), easySeconds: 120)], effort: 8, kind: .long)
    /// 1, 2, 3, 2 and 1 minutes, with the same time easy after each.
    public static let pyramid = QualitySession(
        [60, 120, 180, 120, 60].map { Repeats(1, .seconds($0), easySeconds: $0) }, effort: 8, kind: .pyramid)
    /// 15 to 20 minutes in one go.
    public static func steady(minutes: Int) -> QualitySession {
        QualitySession([Repeats(1, .seconds(minutes * 60), easySeconds: 0)], effort: 6, kind: .steady)
    }
    /// 3 times 8 to 12 minutes.
    public static func threshold(minutes: Int) -> QualitySession {
        QualitySession([Repeats(3, .seconds(minutes * 60), easySeconds: 120)], effort: 7, kind: .threshold)
    }

    // MARK: How long it is

    /// This one, and then what is left of it on a day with less room. With less than the last one it
    /// isn't a quality run anymore.
    public var sizes: [QualitySession] {
        var all = [self]
        // These two get shorter parts, not fewer. So do two of 20 minutes.
        let least: Int? =
            kind == .steady || self == .racePace20Minutes ? 15 : kind == .threshold ? 8 : nil
        if let least {
            guard case .seconds(let seconds)? = sets.first?.hard else { return all }
            for minutes in stride(from: seconds / 60 - 1, through: least, by: -1) {
                var shorter = self
                for index in sets.indices { shorter.sets[index].hard = .seconds(minutes * 60) }
                all.append(shorter)
            }
            return all
        }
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

    /// This one and what to try next when it has no room, on the way to a race. Quick and relaxed comes
    /// after them.
    func orLess(isTarget: Bool) -> [QualitySession] {
        isTarget && self != .short && self != .light ? [self, .short] : [self]
    }

    /// The whole run, with the easy minutes before and after.
    ///
    /// - Parameter pace: Easy minutes a km.
    public func runMinutes(pace: Double) -> Int {
        2 * RunLengths.easyBeforeQuality + Int((minutes(pace: pace) - 1e-9).rounded(.up))
    }

    /// The hard part, with the easy minutes between.
    ///
    /// - Parameter pace: Easy minutes a km.
    func minutes(pace: Double) -> Double {
        sets.reduce(0) { $0 + Double($1.count) * ($1.hardMinutes(pace: pace) + Double($1.easySeconds) / 60) }
    }

    /// How long easy running takes to go as far.
    ///
    /// - Parameter hardPace: The fastest the hard parts are likely to be, in seconds a km. It counts if
    ///   that goes further, so that the run stays inside the day's limit.
    func easyMinutes(pace: Double, hardPace: Double?) -> Double {
        sets.reduce(0) { sum, set in
            // Hard parts go further in a minute.
            var hard = set.hardMinutes(pace: pace) / Self.hardPaceShare
            if let hardPace, case .seconds(let seconds) = set.hard {
                hard = max(hard, Double(seconds) / hardPace * pace)
            }
            return sum + Double(set.count) * (hard + Double(set.easySeconds) / 60)
        }
    }

    /// How far the whole run goes, with the easy minutes before and after.
    public func runKm(pace: Double, hardPace: Double? = nil) -> Double {
        (Double(2 * RunLengths.easyBeforeQuality) + easyMinutes(pace: pace, hardPace: hardPace)) / pace
    }

    /// A hard km takes about this share of an easy one.
    public static let hardPaceShare = 0.8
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
