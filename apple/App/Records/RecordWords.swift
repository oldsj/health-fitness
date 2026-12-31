import AppLogic
import Core
import Foundation

// What the app says about bests. The numbers come from `RecordLog`.

extension RunDistance {
    var name: String {
        switch self {
        case .m100: "100 m"
        case .m200: "200 m"
        case .m400: "400 m"
        case .m800: "800 m"
        case .k1: "1 km"
        case .mile: "Mile"
        case .k5: "5K"
        case .k10: "10K"
        case .half: "Half marathon"
        case .marathon: "Marathon"
        }
    }
}

extension JumpKind {
    var name: String {
        switch self {
        case .armsSwinging: "Jump, arms swinging"
        case .handsOnHips: "Jump, hands on hips"
        case .broad: "Broad jump"
        }
    }
}

extension ResultMethod {
    var label: String {
        switch self {
        case .race: "Race"
        case .handTimed: "Timed by hand"
        case .watch: "From your watch"
        case .treadmill: "Treadmill"
        case .tape: "Tape"
        case .wallReach: "Reach on a wall"
        case .mat: "Mat"
        case .phoneApp: "Phone app"
        case .ownVideo: "Video"
        case .lifted: "Lifted"
        case .other: "Other"
        }
    }
}

/// "24:05", "1:52:10", or "31.24" with what a sprint is measured in.
func runTime(_ milliseconds: Int, for distance: RunDistance) -> String {
    let seconds = milliseconds / 1000
    let fraction = distance.meters < 1000 ? milliseconds % 1000 : 0
    let tail = fraction == 0 ? "" : "." + "\(1000 + fraction)".dropFirst().replacing(/0+$/, with: "")
    if seconds < 60, distance.meters < 1000 { return "\(seconds)\(tail)" }
    guard seconds >= 3600 else { return clock(seconds) + tail }
    return "\(seconds / 3600):" + (seconds % 3600 < 600 ? "0" : "") + clock(seconds % 3600)
}

extension Weight {
    /// In the unit that the user lifts in now. One that was entered in the other unit is converted, to a tenth.
    fileprivate func shown(in other: WeightUnit) -> Weight {
        unit == other ? self : Weight(milli: Int((value(in: other) * 10).rounded()) * 100, unit: other)
    }
}

extension RecordCard {
    var isRun: Bool { if case .run = key { true } else { false } }
    var isLift: Bool { if case .lift = key { true } else { false } }
    var isJump: Bool { if case .jump = key { true } else { false } }

    var title: String {
        switch key {
        case .run(let distance, let isTreadmill):
            isTreadmill ? "\(distance.name) · \(ResultMethod.treadmill.label)" : distance.name
        case .lift: exercise?.name ?? "Exercise"
        case .jump(let kind, let method): "\(kind.name) · \(method.label)"
        }
    }

    var jumpName: String { if case .jump(let kind, _) = key { kind.name } else { title } }
    var jumpMeasure: String { if case .jump(.broad, _) = key { "Distance" } else { "Height" } }

    /// "82.5 kg", or "+10 kg" for an exercise with the body.
    func text(_ weight: Weight) -> String {
        weight.shown(in: unit).text(exercise?.equipment ?? .barbell)
    }

    /// "5 × 82.5 kg", "24:05" or "214 cm"
    func value(_ row: RecordRow) -> String {
        switch (row.value, key) {
        case (.time(let time), .run(let distance, _)): runTime(time, for: distance)
        case (.time(let time), _): clock(time / 1000)
        case (.lift(let weight, let reps, let isSeconds), _): set(reps, isSeconds, weight)
        case (.jump(let milli, let unit), _): "\(number(milli)) \(unit.rawValue)"
        }
    }

    private func set(_ reps: Int, _ isSeconds: Bool, _ weight: Weight) -> String {
        let count = "\(reps)\(isSeconds ? " s" : "")"
        guard exercise?.equipment == .added else { return "\(count) × \(text(weight))" }
        return weight.milli == 0 ? (isSeconds ? count : counted(reps, "rep")) : "\(count), \(text(weight))"
    }

    func source(_ row: RecordRow) -> String {
        if isLift { return row.origin.label }
        return row.method.label + (row.isRace && row.method != .race ? " · Race" : "")
    }

    var nextText: String? {
        switch (next, key) {
        case (.seconds(let seconds), .run(let distance, _)): runTime(seconds * 1000, for: distance)
        case (.weight(let weight), _): text(weight)
        default: nil
        }
    }

    var lately: String? {
        if isStart { return "Your starting point" }
        guard let change else { return nil }
        let day = change.earlierDay
        let month = day.year == today.year ? day.date.formatted(.dateTime.month(.wide)) : day.monthText()
        switch change.verdict {
        case .aboutTheSame: return "About the same"
        case .lower: return isRun ? "Slower than in \(month)" : "Lower than in \(month)"
        case .better:
            let word = isRun ? "faster" : isLift ? "higher" : "farther"
            return "\(change.wholePercent)% \(word) since \(month)"
        }
    }

    /// - Parameter spot: The name of the sore spot that `pausedBy` is about.
    func sentence(pausedBy spot: String?) -> String {
        if let spot { return "Paused while your \(spot) settles." }
        guard let lately else {
            return best.map { "Your best was \(value($0)) on \($0.day.shortText(asOf: today))." }
                ?? "No best yet."
        }
        guard let change else { return lately + "." }
        let what = isLift ? "Your estimated max" : isJump ? "Your jump" : "Your time"
        if change.verdict == .aboutTheSame { return "\(what) is about the same." }
        return "\(what) is \(lately.lowercasedFirst)."
    }

    func detail(_ row: RecordRow) -> String {
        if row.answer == false { return "Not a record" }
        switch status[row.id] {
        case .notARecord: return "Not a record"
        case .replaced: return "Using your time"
        case .impossible: return "Check the time"
        case .asks: return "Waiting for you"
        default: return bestID == row.id ? "Best" : ""
        }
    }

    /// The height of a point in the chart.
    func height(_ row: RecordRow) -> Double {
        switch row.value {
        case .time(let time): Double(time) / 1000
        case .lift: estimates[row.id]?.value ?? 0
        case .jump(let milli, let unit):
            Double(milli) / 1000 * (unit == jumpUnit ? 1 : unit == .cm ? 1 / 2.54 : 2.54)
        }
    }

    /// Of the last jump. One in the other unit is converted for the chart.
    private var jumpUnit: JumpResult.Unit? {
        if case .jump(_, let unit) = rows.last?.value { unit } else { nil }
    }

    func label(_ height: Double) -> String {
        if case .run(let distance, _) = key { return runTime(Int((height * 1000).rounded()), for: distance) }
        return height.formatted(.number.precision(.fractionLength(0...1)))
    }

    /// The estimate names the set it comes from, which isn't always the heaviest.
    func reading(_ row: RecordRow) -> String {
        guard let estimate = estimates[row.id] else { return value(row) }
        let mark = estimate.from
        return "\(label(estimate.value)) \(unit.rawValue) from \(set(mark.reps, mark.isSeconds, mark.weight))"
    }

    /// "New best: 5 reps at 82.5 kg"
    func text(_ line: RecordLine) -> String {
        let value: String
        switch line.result {
        case .lift(let mark):
            let count = mark.isSeconds ? "\(mark.reps) s" : counted(mark.reps, "rep")
            value =
                exercise?.equipment != .added
                ? "\(count) at \(text(mark.weight))"
                : mark.weight.milli == 0 ? count : "\(count), \(text(mark.weight))"
        case .run(let result):
            value = "\(result.distance.name) in \(runTime(result.milliseconds, for: result.distance))"
        case .jump(let jump): value = "\(number(jump.milli)) \(jump.unit.rawValue)"
        }
        switch line.kind {
        case .newBest: return "New best: \(value)"
        case .bestInAYear: return "Best in a year: \(value)"
        case .startingPoint: return "Your starting point"
        case .firstAtDistance: return "First \(title) here"
        }
    }
}

extension RecordRow.Origin {
    /// Of a lift. It is logged on the watch or here, and can be corrected here.
    var label: String {
        switch self {
        case .recorded: "Logged"
        case .imported: "Imported"
        case .typed: "Added by hand"
        }
    }
}
