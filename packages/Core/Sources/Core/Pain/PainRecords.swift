import Foundation

public enum BodySide: String, Hashable, Codable, Sendable { case left, right }

/// A sore spot, with every answer given when it was opened.
public struct PainIssue: Hashable, Codable, Sendable {
    public enum Trend: String, Hashable, Codable, Sendable { case better, steady, worse }

    /// The extra answers for "had it a while". They never unlock speed.
    public struct AlreadyHad: Hashable, Codable, Sendable {
        public var since: LocalDate
        public var trend: Trend
        /// Usual pain during recent runs, 0 to 10.
        public var usualDuring: Int
        /// Usual pain the next morning, 0 to 10.
        public var usualMorning: Int

        public init(since: LocalDate, trend: Trend, usualDuring: Int, usualMorning: Int) {
            self.since = since
            self.trend = trend
            self.usualDuring = usualDuring
            self.usualMorning = usualMorning
        }
    }

    public var id: String
    public var area: BodyArea
    public var side: BodySide?
    public var openedOn: LocalDate
    /// Every sign and bone question answered with yes. All of them have to be asked: leaving
    /// one out reads as "no".
    @Sorted public var signs: Set<PainSign>
    public var tissueAnswer: TissueAnswer
    /// The day of a sudden muscle strain.
    public var strainedOn: LocalDate?
    /// `nil` when it is new.
    public var alreadyHad: AlreadyHad?
    public var before: RunningBefore
    /// The soreness on the shin is shorter than a hand's width, so the app asks for the hop
    /// check before every run.
    public var isShortStrip: Bool
    /// The more careful path offered for a bone edge: no running until 2 weeks without pain.
    public var waitsUntilPainFree: Bool

    public init(
        id: String, area: BodyArea, side: BodySide? = nil, openedOn: LocalDate, signs: Set<PainSign>,
        tissueAnswer: TissueAnswer, strainedOn: LocalDate? = nil, alreadyHad: AlreadyHad? = nil,
        before: RunningBefore, isShortStrip: Bool = false, waitsUntilPainFree: Bool = false
    ) {
        self.id = id
        self.area = area
        self.side = side
        self.openedOn = openedOn
        self.signs = signs
        self.tissueAnswer = tissueAnswer
        self.strainedOn = strainedOn
        self.alreadyHad = alreadyHad
        self.before = before
        self.isShortStrip = isShortStrip
        self.waitsUntilPainFree = waitsUntilPainFree
    }
}

/// A number with the time it was typed, so that two devices' answers merge one by one.
public struct PainLevel: Hashable, Codable, Sendable {
    /// 0 to 10.
    public var value: Int
    public var at: Date

    public init(_ value: Int, at: Date) {
        self.value = value
        self.at = at
    }

    /// The later answer wins. At the same moment, the higher one.
    static func later(_ a: PainLevel?, _ b: PainLevel?) -> PainLevel? {
        guard let a, let b else { return a ?? b }
        return (a.at, a.value) >= (b.at, b.value) ? a : b
    }
}

/// The run or lift that a check-in is about.
public struct PainSession: Hashable, Codable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable { case run, lift }

    public var id: String?
    public var day: LocalDate
    public var kind: Kind

    public init(id: String? = nil, day: LocalDate, kind: Kind) {
        self.id = id
        self.day = day
        self.kind = kind
    }
}

/// One check-in, or one edit of it. Pass every version there is, from both devices and in any
/// order. They are merged here: the later answer wins for each number, and a sign stays until
/// the user takes it back.
public struct PainCheckIn: Hashable, Codable, Sendable {
    /// There is one check-in per issue, day and moment, and one per workout after a session.
    public enum Moment: Hashable, Codable, Sendable {
        case morning
        case afterSession(id: String)
    }

    public var issueID: String
    public var day: LocalDate
    public var moment: Moment
    /// What `during` is about. `nil` if nobody knows.
    public var session: PainSession?
    /// Worst pain during the last session. In the morning, ask only if there was a session since
    /// the last check-in, and leave it `nil` otherwise.
    public var during: PainLevel?
    /// Pain this morning.
    public var thisMorning: PainLevel?
    /// The question about signs was answered, with "none" or with some. Without it nothing
    /// counts as within limits.
    public var signsAnswered: Bool
    /// Each sign with the time it was reported.
    public var signs: [PainSign: Date]
    /// Signs taken back as a mis-tap. Only reports made up to this time are taken back, so a
    /// report from another device that the user never saw still counts.
    public var takenBack: [PainSign: Date]

    public init(
        issueID: String, day: LocalDate, moment: Moment, session: PainSession? = nil,
        during: PainLevel? = nil, thisMorning: PainLevel? = nil, signsAnswered: Bool,
        signs: [PainSign: Date] = [:], takenBack: [PainSign: Date] = [:]
    ) {
        self.issueID = issueID
        self.day = day
        self.moment = moment
        self.session = session
        self.during = during
        self.thisMorning = thisMorning
        self.signsAnswered = signsAnswered
        self.signs = signs
        self.takenBack = takenBack
    }

    /// The same check-in with what both versions know. Order and repeats don't matter.
    func merged(with other: PainCheckIn) -> PainCheckIn {
        var result = self
        result.day = min(day, other.day)
        result.during = .later(during, other.during)
        result.thisMorning = .later(thisMorning, other.thisMorning)
        result.signsAnswered = signsAnswered || other.signsAnswered
        result.signs.merge(other.signs, uniquingKeysWith: max)
        result.takenBack.merge(other.takenBack, uniquingKeysWith: max)
        if let theirs = other.session {
            // Any fixed order will do, as long as both devices use it.
            func key(_ s: PainSession) -> (Int, LocalDate, String, String) {
                (s.id == nil ? 0 : 1, s.day, s.id ?? "", s.kind.rawValue)
            }
            if let mine = session {
                result.session = key(mine) >= key(theirs) ? mine : theirs
            } else {
                result.session = theirs
            }
        }
        return result
    }
}

/// What someone qualified said about an issue. Never a name.
public struct Visit: Hashable, Codable, Sendable {
    public enum SeenBy: String, Hashable, Codable, Sendable { case doctor, physio, other }

    public enum Result: Hashable, Codable, Sendable {
        /// With or without `limits`.
        case ok
        /// `nil` means until another visit is recorded.
        case noRunning(until: LocalDate?)
    }

    public struct Limits: Hashable, Codable, Sendable {
        public var maxPain: Int?
        public var longestRunKm: Double?
        public var runsPerWeek: Int?
        public var noSpeed: Bool
        public var noHills: Bool
        /// Exercise IDs.
        @Sorted public var avoidExercises: Set<String>
        /// The first day they no longer hold.
        public var until: LocalDate?

        public init(
            maxPain: Int? = nil, longestRunKm: Double? = nil, runsPerWeek: Int? = nil,
            noSpeed: Bool = false, noHills: Bool = false, avoidExercises: Set<String> = [],
            until: LocalDate? = nil
        ) {
            self.maxPain = maxPain
            self.longestRunKm = longestRunKm
            self.runsPerWeek = runsPerWeek
            self.noSpeed = noSpeed
            self.noHills = noHills
            self.avoidExercises = avoidExercises
            self.until = until
        }
    }

    public var id: String
    public var issueID: String
    public var date: LocalDate
    /// When it was entered. Check-ins from the same day but entered later come after it.
    public var at: Date
    public var seenBy: SeenBy
    public var painThatDay: Int
    public var result: Result
    /// Replaces the app's guess.
    public var tissue: Tissue?
    public var limits: Limits?
    /// The signs they looked at. A sign that isn't listed is not covered, and a `stop` it
    /// caused stays.
    @Sorted public var signs: Set<PainSign>
    /// The visit that this one corrects.
    public var replaces: String?

    public init(
        id: String, issueID: String, date: LocalDate, at: Date, seenBy: SeenBy, painThatDay: Int,
        result: Result, tissue: Tissue? = nil, limits: Limits? = nil, signs: Set<PainSign>,
        replaces: String? = nil
    ) {
        self.id = id
        self.issueID = issueID
        self.date = date
        self.at = at
        self.seenBy = seenBy
        self.painThatDay = painThatDay
        self.result = result
        self.tissue = tissue
        self.limits = limits
        self.signs = signs
        self.replaces = replaces
    }
}
