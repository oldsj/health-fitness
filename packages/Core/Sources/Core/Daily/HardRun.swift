/// A hard session that was run, and how it went. Which kind comes next and the paces follow from these.
public struct HardRun: Hashable, Codable, Sendable {
    public enum Result: String, Hashable, Codable, Sendable {
        /// Every repeat in its range of pace, and no harder than planned.
        case onTarget = "on_target"
        /// Cut short, or 2 points harder than planned.
        case tooHard = "too_hard"
        case between
    }

    /// The run's.
    public var id: String
    public var day: LocalDate
    public var kind: HardSession
    /// `nil` when nobody recorded its parts, and for one by feel that wasn't too hard.
    public var result: Result?

    public init(id: String, day: LocalDate, kind: HardSession, result: Result? = nil) {
        self.id = id
        self.day = day
        self.kind = kind
        self.result = result
    }

    /// One hard part as it was run.
    public struct Part: Hashable, Sendable {
        public var seconds: Double
        /// `nil` if nothing measured it.
        public var km: Double?
        public var target: RunDetails.Step.Target?
        /// Neither short nor skipped.
        public var isWhole: Bool

        public init(seconds: Double, km: Double?, target: RunDetails.Step.Target?, isWhole: Bool) {
            self.seconds = seconds
            self.km = km
            self.target = target
            self.isWhole = isWhole
        }

        fileprivate var hasPace: Bool { if case .pace? = target { true } else { false } }

        /// In the range or faster. How it felt says whether faster was too much.
        fileprivate var isOnTarget: Bool {
            guard isWhole, let km, km > 0, case .pace(_, let slowest)? = target else { return false }
            return seconds / km <= Double(slowest)
        }
    }

    /// Judges a session by its plan. `nil` if it was no hard session.
    ///
    /// - Parameters:
    ///   - run: As the pick had it.
    ///   - parts: The hard parts in order, without any that the user added.
    ///   - effort: What the user said. `nil` if they didn't, which is never taken for easy enough.
    public init?(id: String, day: LocalDate, run: RunDetails, parts: [Part], effort: Double?) {
        guard let kind = run.session else { return nil }
        self.init(id: id, day: day, kind: kind)
        guard !parts.isEmpty else { return }
        let planned = run.blocks.reduce(0) { $0 + $1.repeats * $1.steps.count { $0.kind == .hard } }
        if parts.count(where: \.isWhole) < planned || effort ?? 0 >= Double(run.effort + 2) {
            result = .tooHard
        } else if !parts.contains(where: \.hasPace) {
            result = nil
        } else if let effort, effort <= Double(run.effort), parts.allSatisfy(\.isOnTarget) {
            result = .onTarget
        } else {
            result = .between
        }
    }
}

// MARK: - Which one comes next

extension DayLog {
    /// Quality runs in the last 42 days.
    func qualityRuns(on day: LocalDate) -> Int {
        days.reduce(0) {
            (0..<42).contains(day.days(since: $1.day)) ? $0 + ($1.kinds[.quality] ?? 0) : $0
        }
    }

    /// The kinds that are allowed on `day`, the one done longest ago first. Never empty.
    func hardSessions(on day: LocalDate) -> [HardSession] {
        let runs = qualityRuns(on: day)
        var last: [HardSession: LocalDate] = [:]
        for run in hardRuns ?? [] where run.day <= day { last[run.kind] = run.day }
        let allowed = HardSession.allCases.filter { $0.fewestRuns <= runs }
        // One that was never done goes first. Then the order of the kinds decides.
        return allowed.filter { last[$0] == nil }
            + allowed.filter { last[$0] != nil }.sorted { last[$0]! < last[$1]! }
    }

    /// One of the kinds, as long as it is by now. Steady and threshold grow with each one done that
    /// wasn't too hard.
    public func session(_ kind: HardSession, on day: LocalDate) -> QualitySession {
        let done = (hardRuns ?? []).count {
            $0.kind == kind && $0.result != .tooHard
                && (1...BestResult.countsForDays).contains(day.days(since: $0.day))
        }
        return switch kind {
        case .quick: .light
        case .steady: .steady(minutes: done == 0 ? 15 : 20)
        case .short: .short
        case .pyramid: .pyramid
        case .threshold: .threshold(minutes: min(12, 8 + 2 * done))
        case .long: .long
        // Its race says how long it is.
        case .racePace: .racePace20Minutes
        }
    }
}
