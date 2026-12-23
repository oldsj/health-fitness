import Foundation

public enum Feel: String, Hashable, Codable, Sendable { case fine, tired, ill }

/// How the user said they feel on a day. Pass every entry there is, in any order. The latest
/// one of a day counts.
public struct FeelEntry: Hashable, Codable, Sendable {
    public var day: LocalDate
    public var feel: Feel
    public var at: Date
    /// "It has passed", said together with `tired`. Saying `fine` means the same.
    public var illHasPassed: Bool

    public init(day: LocalDate, feel: Feel, at: Date, illHasPassed: Bool = false) {
        self.day = day
        self.feel = feel
        self.at = at
        self.illHasPassed = illHasPassed
    }

    var endsIllness: Bool { feel == .fine || (feel == .tired && illHasPassed) }
}

public enum EmergencySign: String, Hashable, Codable, Sendable, CaseIterable {
    case chestPain = "chest_pain"
    case fainted
    case shortOfBreath = "short_of_breath"
    /// The watch has one button for the three above.
    case chestFaintOrBreath = "chest_faint_or_breath"
    /// Back pain with numb, weak or tingling legs, numbness around the genitals, or new bladder
    /// or bowel trouble.
    case backNerves = "back_nerves"
}

/// No training from here on, until a doctor says it's OK.
public struct EmergencyReport: Hashable, Codable, Sendable {
    public var id: String
    public var day: LocalDate
    public var at: Date
    public var sign: EmergencySign
    /// Taken back as a mis-tap. Only counts within a few minutes: after that, feeling fine
    /// again and a mis-tap look the same.
    public var takenBackAt: Date?

    public init(id: String, day: LocalDate, at: Date, sign: EmergencySign, takenBackAt: Date? = nil) {
        self.id = id
        self.day = day
        self.at = at
        self.sign = sign
        self.takenBackAt = takenBackAt
    }
}

/// The user confirmed that a doctor says training is OK. It covers the reports before it.
public struct DoctorClearance: Hashable, Codable, Sendable {
    public var day: LocalDate
    public var at: Date

    public init(day: LocalDate, at: Date) {
        self.day = day
        self.at = at
    }
}

/// How the user feels, and any emergency sign. Entries can be in any order and repeated.
public struct WellbeingLog: Hashable, Codable, Sendable {
    /// At least from the last time the user was ill.
    public var feels: [FeelEntry]
    /// All of them. An open one has no end date.
    public var emergencies: [EmergencyReport]
    public var clearances: [DoctorClearance]

    public init(
        feels: [FeelEntry] = [], emergencies: [EmergencyReport] = [], clearances: [DoctorClearance] = []
    ) {
        self.feels = feels
        self.emergencies = emergencies
        self.clearances = clearances
    }

    /// Everything in the log counts as known on `day`.
    public func status(
        on day: LocalDate, training: DayLog, config: PainConfig = PainConfig()
    ) -> Wellbeing {
        var status = Wellbeing()
        var easyFrom: LocalDate?

        // One version of each report. If any copy was taken back in time, it was a mis-tap.
        for reports in Dictionary(grouping: emergencies, by: \.id).values {
            let wasMistake = reports.contains { report in
                report.takenBackAt.map {
                    $0 >= report.at && $0.timeIntervalSince(report.at) <= config.emergencyUndoMinutes * 60
                } ?? false
            }
            guard !wasMistake, let last = reports.max(by: { $0.at < $1.at }) else { continue }
            let reportedOn = min(last.day, day)
            // The clearance has to come after the report.
            let cleared = clearances.filter { $0.at > last.at }.map(\.day).min()
            if let cleared, reportedOn < day {
                let firstDay = max(min(cleared, day), reportedOn.adding(days: 1))
                easyFrom = max(easyFrom ?? firstDay, firstDay)
                status.wasEmergency = true
            } else {
                // Cleared the same day is still no more training that day.
                status.emergencies.append(contentsOf: reports.map(\.sign))
                status.isCleared = status.isCleared && cleared != nil
            }
        }
        status.emergencies = EmergencySign.allCases.filter(status.emergencies.contains)

        var illSince: LocalDate?
        let byDay = Dictionary(grouping: feels) { min($0.day, day) }
        for (entryDay, entries) in byDay.sorted(by: { $0.key < $1.key }) {
            // The latest wins. At the same moment, the more careful one.
            let last = entries.max {
                $0.at == $1.at ? $0.feel.rank < $1.feel.rank : $0.at < $1.at
            }!
            if last.feel == .ill {
                illSince = illSince ?? entryDay
            } else if illSince != nil, last.endsIllness {
                illSince = nil
                if easyFrom.map({ $0 < entryDay }) ?? true {
                    easyFrom = entryDay
                    status.wasEmergency = false
                }
            }
            if entryDay == day { status.feel = last.feel }
        }
        status.isIll = illSince != nil
        // The easy day is over once a day with training has gone by.
        if let easyFrom { status.needsEasyDay = !training.hasTrained(from: easyFrom, before: day) }
        return status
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
    /// The easy day is because of an emergency sign, not because of being ill.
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
