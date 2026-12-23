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
    /// Every sign and bone question answered with yes when the issue was opened. All of them have
    /// to be asked: leaving one out reads as "no". A sign that comes later is part of a check-in.
    public var signs: [PainSign: [Report]]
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
        id: String, area: BodyArea, side: BodySide? = nil, openedOn: LocalDate, signs: [PainSign: [Report]],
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

/// The run, ride or lift that a check-in is about.
public struct PainSession: Hashable, Codable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable { case run, ride, lift }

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
/// the user takes it back. Pain of 7 or more is such a sign too (`PainSign.severePain`), so
/// correcting the number also has to take back its report.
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
    /// Each sign with its reports. A sign is on while any of them isn't taken back.
    public var signs: [PainSign: [Report]]

    public init(
        issueID: String, day: LocalDate, moment: Moment, session: PainSession? = nil,
        during: PainLevel? = nil, thisMorning: PainLevel? = nil, signsAnswered: Bool,
        signs: [PainSign: [Report]] = [:]
    ) {
        self.issueID = issueID
        self.day = day
        self.moment = moment
        self.session = session
        self.during = during
        self.thisMorning = thisMorning
        self.signsAnswered = signsAnswered
        self.signs = signs
    }

    /// The same check-in with what both versions know. Order and repeats don't matter.
    func merged(with other: PainCheckIn) -> PainCheckIn {
        var result = self
        result.day = min(day, other.day)
        result.during = .later(during, other.during)
        result.thisMorning = .later(thisMorning, other.thisMorning)
        result.signsAnswered = signsAnswered || other.signsAnswered
        result.signs.merge(other.signs) { ($0 + $1).merged() }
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
        /// Takes back the visit it `replaces`, which then never happened.
        case withdrawn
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

        /// Nothing in here limits anything.
        var isEmpty: Bool {
            maxPain == nil && longestRunKm == nil && runsPerWeek == nil && !noSpeed && !noHills
                && avoidExercises.isEmpty
        }
    }

    public var id: String
    public var issueID: String
    public var date: LocalDate
    /// When it was entered. Check-ins from the same day but entered later come after it. A
    /// correction keeps the time of the visit it corrects, or it would cover signs from in between.
    public var at: Date
    public var seenBy: SeenBy
    public var painThatDay: Int
    public var result: Result
    /// Whether riding is OK while `result` says no running. `nil` means no.
    public var ridingOK: Bool?
    /// Replaces the app's guess.
    public var tissue: Tissue?
    /// Without any, those of an earlier visit stay for as long as they were meant to.
    public var limits: Limits?
    /// The signs they looked at. A sign that isn't listed is not covered, and a `stop` it
    /// caused stays.
    @Sorted public var signs: Set<PainSign>
    /// The visit that this one corrects. It can belong to another issue, if the visit was logged
    /// with the wrong one.
    public var replaces: String?

    public init(
        id: String, issueID: String, date: LocalDate, at: Date, seenBy: SeenBy, painThatDay: Int,
        result: Result, ridingOK: Bool? = nil, tissue: Tissue? = nil, limits: Limits? = nil,
        signs: Set<PainSign>,
        replaces: String? = nil
    ) {
        self.id = id
        self.issueID = issueID
        self.date = date
        self.at = at
        self.seenBy = seenBy
        self.painThatDay = painThatDay
        self.result = result
        self.ridingOK = ridingOK
        self.tissue = tissue
        self.limits = limits
        self.signs = signs
        self.replaces = replaces
    }
}

extension Visit {
    /// The visits that count, out of all there are for every issue. This is the only place that
    /// decides it.
    ///
    /// A visit and its corrections count as one: the correction that nobody corrected again. It
    /// counts for the issue it names, so the issue that the visit was moved away from loses it.
    ///
    /// Two devices can correct the same visit without knowing of each other. Then the strictest
    /// counts: "no running" before a withdrawal, and that before an OK.
    public static func counted(_ visits: [Visit]) -> [Visit] {
        let unique = Set(visits.map(\.withoutImpossibleEnds))
        let replaced = Dictionary(
            unique.compactMap { visit in visit.replaces.map { (visit.id, $0) } }, uniquingKeysWith: min)
        func first(_ id: String) -> String {
            var (id, seen) = (id, Set([id]))
            while let before = replaced[id], seen.insert(before).inserted { id = before }
            return id
        }
        let corrected = Set(replaced.values)
        return Dictionary(grouping: unique) { first($0.id) }.values.compactMap { versions in
            // Rows that correct each other in a circle are broken. They still count.
            let last = versions.filter { !corrected.contains($0.id) }
            return strictest(last.isEmpty ? versions : last)
        }
    }

    /// An end date on or before the visit is a typing mistake. It counts as no end date, because
    /// ending what a doctor said at once would be the loosest way to read it.
    private var withoutImpossibleEnds: Visit {
        var visit = self
        if case .noRunning(let until?) = result, until <= date { visit.result = .noRunning(until: nil) }
        if let until = limits?.until, until <= date { visit.limits?.until = nil }
        return visit
    }

    private static func strictest(_ versions: [Visit]) -> Visit? {
        let byTime = versions.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
        let told = byTime.compactMap { visit -> (visit: Visit, until: LocalDate?)? in
            if case .noRunning(let until) = visit.result { (visit, until) } else { nil }
        }
        // Without an end date first, then the one that ends last.
        if let open = told.first(where: { $0.until == nil }) { return open.visit }
        if let last = told.compactMap(\.until).max() { return told.first { $0.until == last }?.visit }
        if byTime.contains(where: { $0.result == .withdrawn }) { return nil }
        guard var latest = byTime.first else { return nil }
        // Limits that one of them names aren't lost to the other.
        if latest.limits?.isEmpty ?? true {
            latest.limits = byTime.compactMap(\.limits).first { !$0.isEmpty }
        }
        return latest
    }
}
