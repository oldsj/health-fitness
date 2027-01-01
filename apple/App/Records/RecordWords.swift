import AppLogic
import Core
import Foundation
import Store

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
    var isEasyRuns: Bool { if case .easyRuns = key { true } else { false } }
    var isJump: Bool { if case .jump = key { true } else { false } }

    var title: String {
        switch key {
        case .run(let distance, let isTreadmill):
            isTreadmill ? "\(distance.name) · \(ResultMethod.treadmill.label)" : distance.name
        case .lift: exercise?.name ?? "Exercise"
        case .jump(let kind, let method): "\(kind.name) · \(method.label)"
        case .easyRuns(let isTreadmill):
            "Easy runs" + (isTreadmill ? " · \(ResultMethod.treadmill.label)" : "")
        case .walksAndRides: hasWalks && hasRides ? "Walks and rides" : hasRides ? "Rides" : "Walks"
        case .longestRun: "Longest run"
        }
    }

    private var hasWalks: Bool {
        rows.contains { if case .active(.walk, _) = $0.value { true } else { false } }
    }
    private var hasRides: Bool {
        rows.contains { if case .active(.ride, _) = $0.value { true } else { false } }
    }
    private var distance: Profile.DistanceUnit { distances == .km ? .km : .mi }

    /// "6:05 /km", from seconds a kilometer.
    private func pace(_ perKm: Double) -> String {
        "\(clock(Int((perKm * distance.km(from: 1)).rounded()))) /\(distance.symbol)"
    }

    private func aWeek(_ minutes: Double) -> String { "\(Int(minutes.rounded())) min a week" }

    /// What comes first on the card: how it is now, or the best.
    var headline: (name: String, value: String)? {
        switch now {
        case .pace(let pace): return ("Now", self.pace(pace))
        case .weekly(let minutes): return minutes.recent.map { ("Now", aWeek($0)) }
        case nil: break
        }
        guard let best else { return nil }
        if case .longestRun = key { return (best.day.shortText(asOf: today), value(best)) }
        return ("Best", value(best))
    }

    /// How long ago it compares with. Two amounts, and no word on which one is better.
    var earlierMinutes: String? {
        if case .weekly(let minutes) = now { minutes.earlier.map(aWeek) } else { nil }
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
        case (.pace(let pace, _), _): self.pace(pace)
        case (.active(let kind, let minutes), _):
            "\(kind == .walk ? "Walk" : "Ride") · \(Int(minutes.rounded())) min"
        case (.distance(let km), _): distance.text(km: km)
        }
    }

    private func set(_ reps: Int, _ isSeconds: Bool, _ weight: Weight) -> String {
        let count = "\(reps)\(isSeconds ? " s" : "")"
        guard exercise?.equipment == .added else { return "\(count) × \(text(weight))" }
        return weight.milli == 0 ? (isSeconds ? count : counted(reps, "rep")) : "\(count), \(text(weight))"
    }

    func source(_ row: RecordRow) -> String {
        if isLift { return row.origin.label }
        if case .pace(_, let heartRate) = row.value { return "\(Int(heartRate.rounded())) beats a minute" }
        if case .active = row.value { return "" }
        return row.method.label + (row.isRace && row.method != .race ? " · Race" : "")
    }

    var nextText: String? {
        switch (next, key) {
        case (.seconds(let seconds), .run(let distance, _)): runTime(seconds * 1000, for: distance)
        case (.weight(let weight), _): text(weight)
        case (.active(let walk, let ride), _):
            [walk.map { "Walk \($0) min" }, ride.map { "Ride \($0) min" }].compactMap(\.self)
                .joined(separator: " · ")
        case (.runWalk(let run, let walk), _): "Run \(run), walk \(walk)"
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
        case .lower: return isRun || isEasyRuns ? "Slower than in \(month)" : "Lower than in \(month)"
        case .better:
            if isEasyRuns { return "\(change.wholePercent)% faster at the same heart rate" }
            let word = isRun ? "faster" : isLift ? "higher" : "farther"
            return "\(change.wholePercent)% \(word) since \(month)"
        }
    }

    func paused(by spot: String) -> String { "Paused while your \(spot) settles" }

    /// Of a card that isn't about one best result.
    private var sentenceNow: String? {
        switch key {
        case .easyRuns:
            switch change?.verdict {
            case .aboutTheSame: return "Your easy runs are about the same."
            case .better, .lower: return lately.map { "Your easy runs are \($0.lowercasedFirst)." }
            case nil: return headline.map { "Your easy runs are at \($0.value) now." } ?? "Just starting."
            }
        case .walksAndRides:
            guard let now = headline?.value else { return "The app doesn't know a whole month yet." }
            return earlierMinutes.map { "\(now) now, and \($0) about 8 weeks earlier." } ?? "\(now) now."
        case .longestRun:
            return best.map { "Your longest run was \(value($0)) on \($0.day.shortText(asOf: today))." }
        case .run, .lift, .jump: return nil
        }
    }

    /// What the page says about how this is worked out.
    var about: String? {
        switch key {
        case .easyRuns:
            """
            The middle pace of the last 4 weeks, from easy runs of 20 minutes or more, against 8 weeks earlier at about \
            the same heart rate. Heat and hills change easy pace too.
            """
        case .walksAndRides: "The last 4 weeks, and the same 8 weeks earlier."
        case .run, .lift, .jump, .longestRun: nil
        }
    }

    /// - Parameter spot: The name of the sore spot that `pausedBy` is about.
    func sentence(pausedBy spot: String?) -> String {
        if let spot { return "\(paused(by: spot))." }
        if let sentence = sentenceNow { return sentence }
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
        case .pace(let pace, _): pace * distance.km(from: 1)
        case .active(_, let minutes): minutes
        case .distance(let km): km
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
        if isEasyRuns { return clock(Int(height.rounded())) }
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

extension AppModel {
    /// What the plan already does for a pinned card, and how to change that. Nothing while it is better to hold back.
    func pinNote(_ card: RecordCard) -> String? {
        let subject: RecordSubject
        switch card.key {
        case .run(let distance, _): subject = .run(distance)
        case .lift(let id):
            // With "Only what's needed" the weights stay as they are.
            guard week?.marks[.lifts] != .onlyNeeded else { return nil }
            subject = .lift(id)
        case .jump(let kind, _): subject = .jump(kind)
        case .easyRuns, .walksAndRides, .longestRun: return nil
        }
        guard !card.isHeldBack,
            let note = PinNote(
                subject, workouts: lifting.workouts.map(\.workout), hasQualityRun: week?.mix.quality ?? 0 > 0)
        else { return nil }
        switch note {
        case .goesUpByItself(let only):
            let home = lifting.workouts.first { $0.workout.id == only }?.name
            return "It goes up by itself each time you make your sets."
                + (home.map { " It's in \($0) only. Put it in another workout too to do it more often." }
                    ?? "")
        case .qualityRunHelps: return "Your weekly quality run is what helps most."
        case .addQualityRun: return "One quality run a week would help. You can change your week in Settings."
        case .addAsRace: return known.race == nil ? "To train for it, add a race on the Plan tab." : nil
        case .legLiftsHelp: return "Leg lifts help. Nothing is planned for it."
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
