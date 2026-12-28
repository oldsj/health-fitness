import Foundation

public enum Feel: String, Hashable, Codable, Sendable { case fine, tired, ill }

public struct FeelAnswer: Hashable, Codable, Sendable {
    public var feel: Feel
    public var at: Date

    public init(_ feel: Feel, at: Date) {
        self.feel = feel
        self.at = at
    }
}

public enum EmergencySign: String, Hashable, Codable, Sendable, CaseIterable, CodingKeyRepresentable {
    case chestPain = "chest_pain"
    case fainted
    case shortOfBreath = "short_of_breath"
    /// The watch has one button for all but the back.
    case chestFaintOrBreath = "chest_faint_or_breath"
    /// Back pain with numb, weak or tingling legs, numbness around the genitals, or new bladder
    /// or bowel trouble.
    case backNerves = "back_nerves"
    // An older version of the app doesn't know the ones from here on. It opens no day with one of them.
    /// Pain in an arm, the jaw, the neck or the upper back that comes with effort.
    case painWithEffort = "pain_with_effort"
    case almostFainted = "almost_fainted"
    /// A racing heart with dizziness.
    case racingHeart = "racing_heart"
}

/// What the user said about one day. Pass every version there is, in any order.
public struct WellbeingDay: Hashable, Codable, Sendable {
    public var day: LocalDate
    /// The latest answer counts.
    public var feel: FeelAnswer?
    /// Being ill lasts until it has `passed`. Feeling fine or tired later doesn't end it, so the
    /// app asks.
    public var ill: [Report]
    /// No training until a `doctor` says it's OK. A `mistake` counts only within a few minutes:
    /// after that, a mis-tap and feeling fine again look the same.
    public var emergencies: [EmergencySign: [Report]]

    public init(
        day: LocalDate, feel: FeelAnswer? = nil, ill: [Report] = [],
        emergencies: [EmergencySign: [Report]] = [:]
    ) {
        self.day = day
        self.feel = feel
        self.ill = ill
        self.emergencies = emergencies
    }
}

/// How the user feels, being ill, and emergency signs.
public struct WellbeingLog: Hashable, Codable, Sendable {
    /// Today, and every day with "ill" as its answer or a report that isn't a `mistake`, until it
    /// has had its easy day. Older ones do no harm.
    public var days: [WellbeingDay]

    public init(days: [WellbeingDay] = []) { self.days = days }

    /// Being sick for this many days takes `easyDaysAfterLong` easy days and a first run of `firstRunMinutes` at
    /// most. After fewer, one easy day.
    static let longIllDays = 3
    static let easyDaysAfterLong = 3
    static let firstRunMinutes = 20.0
    /// Past this many days, someone should look before hard training.
    static let askDoctorAfterDays = 7
    /// How many easy days come after that many days.
    static func easyDays(after daysIll: Int) -> Int { daysIll >= longIllDays ? easyDaysAfterLong : 1 }

    /// Everything in the log counts as known on `day`.
    public func status(
        on day: LocalDate, training: DayLog, config: PainConfig
    ) -> Wellbeing {
        var status = Wellbeing()
        var signs: Set<EmergencySign> = []
        // The first day that training is allowed again. The easy day comes then.
        var easyFrom: [(day: LocalDate, isEmergency: Bool)] = []
        let passed = days.flatMap(\.ill).compactMap(\.cleared).filter { $0.reason != .mistake }

        for (entryDay, versions) in Dictionary(grouping: days, by: \.day) {
            let reportedOn = min(entryDay, day)
            for sign in EmergencySign.allCases {
                for report in versions.flatMap({ $0.emergencies[sign] ?? [] }).merged()
                where !report.wasTakenBack(withinMinutes: config.emergencyUndoMinutes) {
                    let cleared = report.cleared.flatMap { $0.reason == .doctor ? $0.day : nil }
                    // The easy day can be one of those before the doctor allowed everything.
                    let allowed = [cleared, report.easyOnlySince].compactMap(\.self).min()
                    if let allowed, reportedOn < day {
                        easyFrom.append((max(min(allowed, day), reportedOn.adding(days: 1)), true))
                        if cleared == nil { status.isEasyOnly = true }
                    } else {
                        // Cleared the same day is still no more training that day.
                        signs.insert(sign)
                        status.isCleared = status.isCleared && allowed != nil
                    }
                }
            }
            for report in versions.flatMap(\.ill).merged() where !report.isMistake {
                if let cleared = report.cleared {
                    easyFrom.append((min(cleared.day, day), false))
                } else {
                    status.isIll = true
                }
            }
            let answer = versions.compactMap(\.feel).max(by: FeelAnswer.isLess)
            if entryDay == day { status.feel = answer?.feel }
            // The answer counts by itself too, also on the days after, unless that was cleared since.
            if let answer, answer.feel == .ill,
                !(passed + versions.flatMap(\.ill).compactMap(\.cleared)).contains(where: {
                    $0.at >= answer.at
                })
            {
                status.isIll = true
            }
        }

        status.emergencies = EmergencySign.allCases.filter(signs.contains)
        if let last = easyFrom.max(by: { $0.day < $1.day }) {
            // It is over once there was one. A hard run on the way back doesn't count as that.
            if !training.hasEasyDay(from: last.day, before: day) { status.easyDaysLeft = 1 }
            // Being ill since then doesn't stand in for it.
            status.wasEmergency = easyFrom.contains {
                $0.isEmergency && !training.hasEasyDay(from: $0.day, before: day)
            }
        }
        let illnesses = illnesses(on: day)
        if !status.isIll, let last = illnesses.last {
            status.isFirstDayBack = !training.hasEasyDay(from: last.end, before: day)
        }
        status.daysIll = illnesses.last.flatMap { $0.end > day ? $0.days : nil } ?? 0
        // Before what the log keeps, nobody can count the easy days since.
        let kept = day.adding(days: 1 - DayLog.daysKept)
        for illness in illnesses where illness.end <= day && illness.end >= kept {
            guard illness.days >= Self.longIllDays else { continue }
            let left = Self.easyDays(after: illness.days) - training.easyDays(from: illness.end, before: day)
            status.easyDaysLeft = max(status.easyDaysLeft, left)
            if left > 0 { status.daysIll = max(status.daysIll, illness.days) }
            // Without a run for that long, a break has limits of its own.
            if day.days(since: illness.end) < DayLog.usualWeekDays,
                !training.hasRun(from: illness.end, through: day)
            {
                status.isFirstRunShort = true
            }
        }
        return status
    }

    /// Each time that they were sick, oldest first.
    ///
    /// It goes from the first word of it to the day that it had passed, which was a day without it. A day in between
    /// that nobody knows counts as sick, and only "Fine" doesn't: tired can still be part of it.
    private func illnesses(on day: LocalDate) -> [(end: LocalDate, days: Int)] {
        let byDay = Dictionary(grouping: days, by: \.day)
        let answers = byDay.compactMapValues { $0.compactMap(\.feel).max(by: FeelAnswer.isLess) }
        let passed = days.flatMap(\.ill).compactMap(\.cleared).filter { $0.reason != .mistake }
        // `end` is the first day that training was allowed again.
        var times: [(first: LocalDate, end: LocalDate)] = []
        var said: Set<LocalDate> = []
        for (date, versions) in byDay where date <= day {
            func add(until cleared: Report.Clearing?) {
                said.insert(date)
                times.append((date, cleared.map { max(date, min($0.day, day)) } ?? day.adding(days: 1)))
            }
            for report in versions.flatMap(\.ill).merged() where !report.isMistake {
                add(until: report.cleared)
            }
            // An answer counts by itself too, unless it was a mistake.
            if let answer = answers[date], answer.feel == .ill,
                !versions.flatMap(\.ill).contains(where: { report in
                    report.isMistake && report.cleared.map { $0.at >= answer.at } == true
                })
            {
                add(until: passed.filter { $0.at >= answer.at }.min { $0.at < $1.at })
            }
        }
        var joined: [(first: LocalDate, end: LocalDate)] = []
        for time in times.sorted(by: { $0.first < $1.first }) {
            if let last = joined.last, time.first <= last.end {
                joined[joined.count - 1].end = max(last.end, time.end)
            } else {
                joined.append(time)
            }
        }
        return joined.map { time in
            // Days that nobody knows after a fine one only count if they were sick again.
            var (count, open, isFine) = (0, 0, false)
            for offset in 0...time.end.days(since: time.first) {
                let date = time.first.adding(days: offset)
                // Sick in the morning and fine by noon is a day too.
                guard date < time.end || said.contains(date) else { break }
                if said.contains(date) {
                    (count, open, isFine) = (count + open + 1, 0, false)
                } else if answers[date]?.feel == .fine {
                    isFine = true
                } else if isFine {
                    open += 1
                } else {
                    count += 1
                }
            }
            return (time.end, count)
        }
    }
}

extension WellbeingLog {
    /// Whether they were ill or had an emergency sign on `day` or later, also if it began before. What counts and
    /// when it ends is the same as in `status`.
    public func wasUnwell(since day: LocalDate, config: PainConfig) -> Bool {
        Dictionary(grouping: days, by: \.day).values.contains { versions in
            versions.flatMap(\.ill).merged().contains { report in
                !report.isMistake && report.cleared.map { $0.day >= day } ?? true
            }
                || EmergencySign.allCases.contains { sign in
                    versions.flatMap { $0.emergencies[sign] ?? [] }.merged().contains { report in
                        guard !report.wasTakenBack(withinMinutes: config.emergencyUndoMinutes) else {
                            return false
                        }
                        return report.cleared.map { $0.reason != .doctor || $0.day >= day } ?? true
                    }
                }
        }
    }
}

extension Report {
    fileprivate func wasTakenBack(withinMinutes minutes: Double) -> Bool {
        guard isMistake, let cleared else { return false }
        return (0...minutes * 60).contains(cleared.at.timeIntervalSince(at))
    }
}

/// What the user's own words mean for today.
public struct Wellbeing: Hashable, Codable, Sendable {
    /// No training while this isn't empty.
    public var emergencies: [EmergencySign] = []
    /// A doctor said it's OK, but the sign was today.
    public var isCleared = true
    /// After an emergency sign a doctor allowed easy training and nothing more. It lasts until they allow everything.
    public var isEasyOnly = false
    public var isIll = false
    /// How many easy days still come first, after being ill or after an emergency sign.
    public var easyDaysLeft = 0
    public var needsEasyDay: Bool { easyDaysLeft > 0 }
    /// How long they have been ill, today included, or were before the easy days that are left. 0 after a short time.
    public var daysIll = 0
    /// Nobody has run since being ill for days, so the first run is a short one.
    public var isFirstRunShort = false
    /// The day after being ill, until there was an easy one.
    public var isFirstDayBack = false
    /// The easy day is because of an emergency sign, whether or not the user has been ill since.
    public var wasEmergency = false
    /// Today's answer. `nil` when nobody asked yet. Yesterday's is never used.
    public var feel: Feel?
}

extension FeelAnswer {
    /// The latest counts. At the same moment, the more careful one.
    fileprivate static func isLess(_ one: FeelAnswer, _ other: FeelAnswer) -> Bool {
        one.at == other.at ? one.feel.rank < other.feel.rank : one.at < other.at
    }
}

extension Feel {
    fileprivate var rank: Int {
        switch self {
        case .fine: 0
        case .tired: 1
        case .ill: 2
        }
    }
}
