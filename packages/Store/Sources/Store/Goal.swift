/// A race the user trains for. Another date, distance or aim is a new record, because an accepted risk
/// belongs to the goal it was shown for. The old one stays with `ended`.
public struct Goal: RecordBody {
    public enum State: String, FieldValue, CaseIterable { case active, ended }

    /// "Go ahead anyway", with the text that was on screen, word for word.
    public struct AcceptedRisk: Hashable, FieldGroup {
        public let shownText: String
        public let at: Moment

        public init(shownText: String, at: Moment) {
            self.shownText = shownText
            self.at = at
        }

        public static let keys: Set = ["shown_text", "at"]
        public init(_ fields: Fields) throws {
            shownText = try fields.need("shown_text")
            at = try fields.need("at")
        }
        public var json: JSON { .object(["shown_text": shownText.json, "at": at.json]) }
    }

    /// Workouts a week, by kind.
    public struct Mix: Hashable, FieldGroup {
        public var long, quality, easy, ride, lift, walk: Int

        public init(long: Int, quality: Int, easy: Int, ride: Int, lift: Int, walk: Int) {
            (self.long, self.quality, self.easy) = (long, quality, easy)
            (self.ride, self.lift, self.walk) = (ride, lift, walk)
        }

        public static let keys: Set = ["long", "quality", "easy", "ride", "lift", "walk"]
        public init(_ fields: Fields) throws {
            func count(_ key: String) throws -> Int {
                let count: Int = try fields.need(key)
                guard (0...7).contains(count) else { throw StoreError.damaged("mix") }
                return count
            }
            long = try count("long")
            quality = try count("quality")
            easy = try count("easy")
            ride = try count("ride")
            lift = try count("lift")
            walk = try count("walk")
        }
        public var json: JSON {
            .object([
                "long": long.json, "quality": quality.json, "easy": easy.json, "ride": ride.json,
                "lift": lift.json, "walk": walk.json,
            ])
        }
    }

    /// The day the user first set a race. It stays when they change it.
    public var setOn: Day
    public var raceDay: Day
    public var km: Double
    /// `nil` is "just finish".
    public var targetSeconds: Int?
    /// The week as the user changed it for this race. `nil` is their own with what the race adds.
    public var mix: Mix?
    public var risk: AcceptedRisk?
    public var state: State

    public init(
        setOn: Day, raceDay: Day, km: Double, targetSeconds: Int? = nil, mix: Mix? = nil,
        risk: AcceptedRisk? = nil, state: State = .active
    ) {
        self.setOn = setOn
        self.raceDay = raceDay
        self.km = km
        self.targetSeconds = targetSeconds
        self.mix = mix
        self.risk = risk
        self.state = state
    }

    public static let kind = Kind.goal
    public static let rule = MergeRule.latest
    public static let columns: [Column] = [
        .text("set_on"), .text("race_day"), .real("km"), .integer("target_seconds"), .json("mix"),
        .json("risk"), .text("state"),
    ]
    public init(_ fields: Fields) throws {
        setOn = try fields.need("set_on")
        raceDay = try fields.need("race_day")
        km = try fields.need("km")
        targetSeconds = try fields.maybe("target_seconds")
        mix = try fields.maybe("mix")
        risk = try fields.maybe("risk")
        state = try fields.need("state")
    }
    public var json: JSON {
        .fields([
            "set_on": setOn.json, "race_day": raceDay.json, "km": km.json,
            "target_seconds": targetSeconds?.json, "mix": mix?.json, "risk": risk?.json, "state": state.json,
        ])
    }
    public func check() throws {
        guard km > 0 else { throw StoreError.damaged("km") }
        guard targetSeconds ?? 1 > 0 else { throw StoreError.damaged("target_seconds") }
    }

    static let table = """
        CREATE TABLE goal (
            id TEXT PRIMARY KEY, edited_at TEXT NOT NULL, device_id TEXT NOT NULL,
            set_on TEXT NOT NULL, race_day TEXT NOT NULL, km REAL NOT NULL, target_seconds INTEGER,
            mix_json TEXT, risk_json TEXT, state TEXT NOT NULL
        ) STRICT;
        """
}

extension Goal: PlainBody {}

extension Reader {
    /// The race the user trains for: the latest one that hasn't ended.
    public func goal() throws -> Saved<Goal>? {
        try all(Goal.self).filter { $0.body.state == .active }.max { Saved.isLater($1, $0) }
    }

    /// When a race was last set, changed or removed.
    public func goalChangedAt() throws -> Moment? { try all(Goal.self).map(\.editedAt).max() }
}

extension Writer {
    /// Sets the one race there is. Whatever was set before has ended.
    public func setGoal(_ goal: Goal) throws {
        let current = try reader.goal()
        if let current, current.body == goal { return }
        try endGoal()
        try putGoal(goal, id: .new())
    }

    /// The user doesn't train for a race any more.
    public func endGoal() throws {
        for goal in try reader.all(Goal.self) where goal.body.state == .active {
            var body = goal.body
            body.state = .ended
            try putGoal(body, id: goal.id)
        }
    }
}
