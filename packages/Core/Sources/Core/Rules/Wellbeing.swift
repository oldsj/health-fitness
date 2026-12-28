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
    /// The watch has one button for the three above.
    case chestFaintOrBreath = "chest_faint_or_breath"
    /// Back pain with numb, weak or tingling legs, numbness around the genitals, or new bladder
    /// or bowel trouble.
    case backNerves = "back_nerves"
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
                    if let cleared, reportedOn < day {
                        easyFrom.append((max(min(cleared, day), reportedOn.adding(days: 1)), true))
                    } else {
                        // Cleared the same day is still no more training that day.
                        signs.insert(sign)
                        status.isCleared = status.isCleared && cleared != nil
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
            // At the same moment, the more careful answer.
            let answer = versions.compactMap(\.feel).max {
                $0.at == $1.at ? $0.feel.rank < $1.feel.rank : $0.at < $1.at
            }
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
            status.needsEasyDay = !training.hasEasyDay(from: last.day, before: day)
            // Being ill since then doesn't stand in for it.
            status.wasEmergency = easyFrom.contains {
                $0.isEmergency && !training.hasEasyDay(from: $0.day, before: day)
            }
        }
        return status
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
    public var isIll = false
    /// One easy day comes first, after being ill or after an emergency sign.
    public var needsEasyDay = false
    /// The easy day is because of an emergency sign, whether or not the user has been ill since.
    public var wasEmergency = false
    /// Today's answer. `nil` when nobody asked yet. Yesterday's is never used.
    public var feel: Feel?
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
