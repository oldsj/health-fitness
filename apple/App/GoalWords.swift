import AppLogic
import Core
import Foundation

// What the app says about a race.

extension RaceVerdict {
    var words: String {
        switch self {
        case .onTrack: "On track"
        case .thin: "Thin"
        case .tooTight: "Too tight"
        case .onHold: "On hold"
        }
    }

    var symbol: String {
        switch self {
        case .onTrack: "checkmark.circle"
        case .thin: "circle.lefthalf.filled"
        case .tooTight: "hourglass"
        case .onHold: "pause.circle"
        }
    }
}

/// "Best effort" takes the place of "too tight" once the risk is accepted.
struct VerdictWords: Hashable {
    let text: String
    let symbol: String

    init(_ verdict: RaceVerdict, isBestEffort: Bool) {
        text = isBestEffort ? "Best effort" : verdict.words
        symbol = isBestEffort ? "figure.run" : verdict.symbol
    }
}

extension RaceGoal {
    /// "10K", "half marathon", "15 km race"
    func title(_ unit: WeekSettings.DistanceUnit) -> String {
        name == "race" ? "\(unit.text(km: km)) race" : name
    }

    /// "Just finish", "In 50:00"
    var aim: String { targetSeconds.map { "In \($0.asTime)" } ?? "Just finish" }
}

extension Int {
    /// Seconds as "50:00" or "1:58:30".
    var asTime: String {
        let (hours, minutes, seconds) = (self / 3_600, self / 60 % 60, self % 60)
        let end = (seconds < 10 ? "0" : "") + "\(seconds)"
        guard hours > 0 else { return "\(minutes):\(end)" }
        return "\(hours):\(minutes < 10 ? "0" : "")\(minutes):\(end)"
    }
}

extension RacePlan {
    /// The verdict in plain words, with the numbers behind it.
    func sentence(_ unit: WeekSettings.DistanceUnit) -> String {
        switch verdict {
        case .onTrack:
            """
            There's time to build up well. Before the race your longest run would be about \
            \(unit.text(km: reached.longKm)), in a week of \(unit.text(km: reached.weekKm)).
            """
        case .thin:
            """
            There's time for the least this race asks for, not for all that helps. Your longest run would be \
            about \(unit.text(km: reached.longKm)), in a week of \(unit.text(km: reached.weekKm)). \
            \(unit.text(km: good.longKm)) and \(unit.text(km: good.weekKm)) would be good.
            """
        case .tooTight: warning(in: unit == .km ? .km : .miles) ?? ""
        case .onHold:
            """
            \(heldBack ?? "A sore spot") has to be looked at before you run. Until then there is no advice \
            about dates, and no plan for the race.
            """
        }
    }

    /// "Your knee"
    var heldBack: String? {
        guard !heldBackBy.isEmpty else { return nil }
        return "Your " + heldBackBy.map(\.name).formatted(.list(type: .and))
    }

    /// "This build-up needs 20 weeks. There's room for 16."
    var weeksNeeded: String? {
        guard verdict == .tooTight, healingBone == nil, runsAWeek > 0 else { return nil }
        guard let weeksForLeast else {
            return "With this many runs a week, more weeks wouldn't be enough."
        }
        guard weeksForLeast > weeksLeft else { return nil }
        return
            "A safe build-up needs \(counted(weeksForLeast, "week")). There's room for \(weeksLeft)."
    }

    func predicted(for goal: RaceGoal) -> String? {
        guard let prediction else { return nil }
        let time =
            "From your race on \(prediction.result.day.shortText()), expect about \(prediction.seconds.asTime)."
        return prediction.isStretch ? time + " Your target is a stretch." : time
    }
}

extension RacePlan {
    /// For a race that is far longer than the training before it. Finishing it isn't comfortable.
    static let farTooShort =
        "A plan to get to the finish. It's far less training than this distance asks for."
}

extension RaceAdvice {
    var words: String {
        switch self {
        case .stop(let area): "Your \(area.name) needs someone to look at it first."
        case .boneInjury(let area): "The bone in your \(area.name) may be injured. It needs an OK first."
        case .worse(let area): "Your \(area.name) is getting worse."
        case .ill: "You're sick, or haven't had an easy run since."
        case .easyOnly: "Your doctor said only easy for now."
        case .tooFar(let ratio) where ratio.isFinite:
            "The race is \(ratio.formatted(.number.precision(.fractionLength(0...1)))) times your longest run before it."
        case .tooFar: "You wouldn't have had a run before it."
        }
    }
}

extension RaceOffer {
    func title(_ unit: WeekSettings.DistanceUnit) -> String {
        switch kind {
        case .justFinish: "The same race, just to finish"
        case .shorterRace: "A \(goal.title(unit)) that day"
        case .laterDate: "A \(goal.title(unit)) on \(goal.day.text())"
        case .goAhead: "Go ahead anyway"
        }
    }

    /// What the button does.
    func button(_ unit: WeekSettings.DistanceUnit) -> String {
        switch kind {
        case .justFinish: "Just finish it"
        case .shorterRace: "Use the \(goal.title(unit))"
        case .laterDate: "Use \(goal.day.shortText())"
        case .goAhead: "Go ahead anyway"
        }
    }
}

extension RaceWeek {
    var name: String {
        switch phase {
        case .steady: "As usual"
        case .build: "Building up"
        case .cutback: "Lighter week"
        case .taper: "Easing off"
        case .race: "Race week"
        case .recover: "Easy days"
        }
    }

    /// "24 km, long run 10 km"
    func words(_ unit: WeekSettings.DistanceUnit) -> String {
        guard weekKm > 0 else { return phase == .race ? "Only the race" : "No runs" }
        let week = unit.text(km: weekKm)
        if phase == .race { return "\(week) before the race" }
        guard longKm > 0 else { return week }
        return "\(week), \(mix.long > 0 ? "long run" : "longest run") \(unit.planned(km: longKm))"
    }
}

extension Mix {
    static let named: [(kind: WorkoutKind, name: String, most: Int)] = [
        (.long, "Long runs", 1), (.quality, "Quality runs", 2), (.easy, "Easy runs", 6), (.ride, "Rides", 6),
        (.lift, "Lifts", 3), (.walk, "Walks", 7),
    ]

    /// "Until the race, 1 long run and 1 easy run more, and 2 walks less." `nil` if it's the same week.
    func changed(from own: Mix) -> String? {
        func list(_ sign: Int) -> String? {
            let parts = Self.named.compactMap { kind, _, _ in
                let more = (self[kind] - own[kind]) * sign
                return more > 0 ? counted(more, kind.name) : nil
            }
            return parts.isEmpty ? nil : parts.formatted(.list(type: .and))
        }
        let parts = [list(1).map { "\($0) more" }, list(-1).map { "\($0) less" }].compactMap(\.self)
        return parts.isEmpty
            ? nil : "Until the race: \(parts.joined(separator: ", ")). Then your own week comes back."
    }
}
