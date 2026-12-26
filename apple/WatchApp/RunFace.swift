import Core
import Design
import Foundation
import RunFollowing

/// The words and numbers on the run screen. The big number is the one that this part is steered by.
struct RunFace {
    enum Tone { case day, easy, gray }
    struct Small: Hashable {
        var number: String
        var unit: String
    }

    var label: String
    var tone: Tone
    var big: String
    var caption: String
    var small: [Small]
    var left: String
    /// From 1 down to 0.
    var share: Double
    /// The part ends when the runner taps, so `left` is a button.
    var isNext = false

    init(_ now: RunNow) {
        let heart = Small(number: now.heartRate.map { "\($0)" } ?? "–", unit: "heart")
        let pace = Small(number: now.pace.map { runClock($0) } ?? "–", unit: "pace")
        let distance = Small(number: twoPlaces(now.km / now.unit.km), unit: now.unit.longName)
        let time = Small(number: runClock(now.seconds), unit: "time")
        share = now.shareLeft

        guard now.stage == .following, let part = now.part else {
            (tone, big, caption) = (.gray, distance.number, distance.unit)
            if now.stage == .walkingBack {
                (label, small, share) = ("Walking back", [time, heart], 0)
                left = "Take it easy"
            } else {
                // Without a plan there is nothing to be past.
                (label, small) = (now.parts.isEmpty ? "Run" : "That's the run", [time, pace])
                if now.parts.isEmpty { tone = .easy }
                if let most = now.maxHeartRate {
                    (label, small) = ("Easy", [heart, pace])
                    if (now.heartRate ?? 0) > most { caption = "Ease off" }
                }
                left =
                    now.kmToLimit.map {
                        $0 > 0 ? "\(length($0, now.unit)) to limit" : "Past the limit"
                    } ?? "End when you like"
            }
            return
        }

        let rest: String =
            switch now.left {
            case .seconds(let seconds): runClock(seconds.rounded(.up))
            case .km(let km): length(km, now.unit)
            case .tap, nil: ""
            }
        label = part.label(now.kind)
        tone = part.role.isCalm ? .easy : .day
        left = "\(rest) left"

        switch (part.role, part.target) {
        case (.hard, .pace(let fastest, let slowest)), (.quick, .pace(let fastest, let slowest)):
            (big, small) = (now.partPace.map { runClock($0) } ?? "–:––", [heart, distance])
            let range = [fastest, slowest].map { now.unit.shownPace(secondsPerKm: Double($0)) }
            caption =
                switch now.partPace {
                case let pace? where pace < range[0]: "Ease off"
                case let pace? where pace > range[1]: "A bit quicker"
                default: "\(runClock(range[0])) to \(runClock(range[1]))"
                }
        case (.hard, _), (.quick, _):
            (big, small) = (rest, [heart, distance])
            caption =
                part.role == .quick ? "Quick, relaxed" : now.effort.map { "\($0) of 10" } ?? "Hard"
            left = part.role == .quick ? "Quick" : "Hard"
        case (.recovery, _), (.walk, _):
            (big, small) = (rest, [heart, pace])
            caption = now.next.map { "Next: \($0.nextName(now.kind))" } ?? ""
            left = part.role == .walk ? "Walk" : "Easy"
        case (_, .heartRate(let most)):
            (big, small) = (heart.number, [pace, distance])
            caption = (now.heartRate ?? 0) > most ? "Ease off" : "under \(most)"
        default:
            (big, small) = (pace.number, [heart, distance])
            caption = now.kind == .race ? "pace" : "easy enough to talk"
        }
        if now.endsByTap {
            (left, isNext, share) = ("Next", true, 1)
            if big.isEmpty { (big, caption) = (distance.number, "Tap when you're there") }
        }
    }

    var spoken: String {
        ([label, "\(big) \(caption)"] + small.map { "\($0.unit) \($0.number)" } + (isNext ? [] : [left]))
            .joined(separator: ", ")
    }
}

/// "9:40", or "1:02:05" for an hour and more.
func runClock(_ seconds: some BinaryFloatingPoint) -> String { runClock(Int(seconds)) }
func runClock(_ seconds: Int) -> String {
    let (minutes, rest) = (max(0, seconds) / 60, max(0, seconds) % 60)
    let end = rest < 10 ? "0\(rest)" : "\(rest)"
    guard minutes >= 60 else { return "\(minutes):\(end)" }
    return "\(minutes / 60):\(minutes % 60 < 10 ? "0" : "")\(minutes % 60):\(end)"
}

private func twoPlaces(_ number: Double) -> String {
    number.formatted(.number.precision(.fractionLength(2)))
}

/// "1.6 mi", and "0.42 mi" for less than one.
private func length(_ km: Double, _ unit: Core::DistanceUnit) -> String {
    let value = km / unit.km
    return "\(value.formatted(.number.precision(.fractionLength(value < 1 ? 2 : 1)))) \(unit.symbol)"
}

extension Core::DistanceUnit {
    var symbol: String { self == .km ? "km" : "mi" }
    fileprivate var longName: String { self == .km ? "km" : "miles" }
    /// "2.1 mi"
    func text(km: Double) -> String { length(km, self) }
}

extension RunScript.Part.Role {
    /// The parts that have the easy green, whatever the day.
    var isCalm: Bool { [.warmUp, .recovery, .walk, .coolDown].contains(self) }
}

extension RunScript.Part {
    /// "3 of 5", "Warm-up"
    fileprivate func label(_ kind: WorkoutKind) -> String {
        role.isFast || role == .run && of > 1 ? of > 1 ? "\(number) of \(of)" : name(kind) : name(kind)
    }

    /// After "Next: "
    fileprivate func nextName(_ kind: WorkoutKind) -> String {
        role.isFast && of > 1 ? "\(number) of \(of)" : name(kind).lowercased()
    }

    /// "Hard"
    func name(_ kind: WorkoutKind) -> String {
        switch role {
        case .warmUp: "Warm-up"
        case .run: kind == .race ? "Race" : of > 1 ? "Run" : "Easy"
        case .hard: "Hard"
        case .quick: "Quick"
        case .recovery: "Recovery"
        case .walk: "Walk"
        case .coolDown: "Cool-down"
        }
    }

    /// For the list of steps: "Hard, 3 of 5" and "10 min warm-up".
    func step(_ kind: WorkoutKind, _ unit: Core::DistanceUnit) -> String {
        let name = name(kind)
        if role.isFast, of > 1 { return "\(name), \(number) of \(of)" }
        return switch length {
        case .seconds(let seconds) where seconds % 60 == 0: "\(seconds / 60) min \(name.lowercased())"
        case .seconds(let seconds): "\(seconds) sec \(name.lowercased())"
        case .km(let km): "\(unit.text(km: km)) \(name.lowercased())"
        case .tap: name
        }
    }
}
