/// How far the runs of a week go, before any limit of a single day.
public struct RunLengths: Sendable {
    /// What the week comes to.
    var weekKm = 0.0
    /// What it may come to at most: one step more than the usual week. Races don't count.
    var mostWeekKm = 0.0
    var longKm = 0.0
    var easyKm = 0.0
    /// Minutes a km.
    var pace: Double
    /// The one that a race or a sore spot sets. `nil` leaves it to the kind done longest ago.
    var session: QualitySession?
    /// Quality stays under this, so that a small week isn't all hard.
    var qualityKm = 0.0
    /// What `Limits.maxShareOfWeek` is a share of.
    var shareOfKm = 0.0

    /// A brisk walk, for the distance of a run with walking breaks.
    public static let walkPace = 12.0
    /// Easy minutes before and after the hard part.
    static let easyBeforeQuality = 10
    static let fewestRepeats = 3
    static let qualityShare = 0.4
    /// A shorter run isn't worth going out for.
    public static let shortestKm = 1.0

    /// - Parameter mix: Gets fewer runs if the week is too short for that many.
    init(
        _ mix: inout Mix, on day: LocalDate, log: DayLog, limits: Limits, startWeek: Int?,
        targets: WeekTargets?, jointWeekKm: Double?, config: Config
    ) {
        let plan = config.plan
        pace = log.paceMinutes(on: day, config: plan)
        // A bone gets light ones only, whatever the race asks for.
        if limits.qualityPerWeek != nil {
            session = .light
        } else if let targets, let intent = targets.intent {
            session = targets.quality ?? (intent == .target ? .short : .light)
        } else {
            session = targets?.quality
        }
        let startKm = plan.startRunMinutes / pace
        let shortKm = plan.runMinutes / pace
        let count = mix.runs
        let longest = log.longestKm(on: day) ?? 0
        let usual = log.baseKm(on: day.weekStart.adding(days: -1)).flatMap {
            config.training.isUsualWeek($0) ? $0 : nil
        }

        var week = targets?.weekKm ?? usual ?? 0
        let back = log.weekAfterBreak(on: day, config: config.training).flatMap {
            day.days(since: $0.first) < DayLog.newAfterDays ? $0 : nil
        }
        if targets?.weekKm == nil {
            if let back { week = max(week, min(back.oldKm ?? 0, back.mostKm * (1 + config.pain.returnStep))) }
            if usual == nil || log.newRunner(on: day, config: config) != nil {
                week = max(week, Double(count) * startKm, count > 1 ? longest / plan.longShareMax : longest)
            }
        }
        if let jointWeekKm, limits.maxShareOfWeek != nil, (1...2).contains(count) {
            // 40% of the week for each of two runs makes the next week smaller, and so on.
            week = max(week, jointWeekKm)
        }
        if let step = limits.weekStep {
            let real = max(back?.mostKm ?? usual ?? 0, jointWeekKm ?? 0)
            week = min(week, max(real * (1 + step), Double(min(3, count)) * config.training.runCapFloorKm))
        }
        week = min(week, limits.maxWeekKm ?? .infinity)

        func grown(_ km: Double) -> Double {
            km + (limits.weekStep.map { $0 * km } ?? max(km * plan.weekStep, plan.weekStepKm))
        }
        if startWeek == nil, count > 1 {
            let most = min(grown(week), limits.maxWeekKm ?? .infinity)
            let fits = max(1, Int(most / shortKm + 1e-9))
            if fits < count {
                week = most
                for kind in [WorkoutKind.easy, .quality, .long] {
                    mix[kind] -= min(mix[kind], mix.runs - fits)
                }
            } else {
                week = max(week, Double(count) * shortKm)
            }
        }

        let runs = Double(max(1, mix.runs))
        weekKm = week
        // A week for a race or after a break has its step already.
        let hasStep = targets?.weekKm != nil || back != nil
        mostWeekKm = min(
            max(week, (usual ?? (hasStep ? nil : week)).map(grown) ?? 0), limits.maxWeekKm ?? .infinity)
        shareOfKm = week
        qualityKm = week * Self.qualityShare
        // A single run is the whole week. A race also asks for shorter ones than the last.
        longKm =
            mix.runs == 1
            ? max(week, targets?.weekKm == nil ? longest : startKm)
            : max(min(max(targets?.longKm ?? longest, week / runs), week * plan.longShareMax), startKm)
        let mostEasy = mix.long > 0 ? longKm : plan.noLongMaxMinutes / pace
        if mix.easy > 0 {
            let (pace, most) = (pace, qualityKm)
            // The next kind that has room this week, as when the run is made. One that never has any would
            // keep its share of every week, and the easy runs would get shorter from week to week. It is the
            // next one from before this week, or the room would change once it is done, and the week grow.
            let start = day.weekStart.adding(days: -1)
            let next = log.hardSessions(on: start).map { log.session($0, on: start) }.first { session in
                let hardPace = log.hardPace(for: session.kind, on: start)
                return session.sizes.contains { $0.runKm(pace: pace, hardPace: hardPace) <= most }
            }
            let hard = session ?? next ?? .light
            func km(_ session: QualitySession) -> Double {
                min((Double(Self.easyBeforeQuality * 2) + session.minutes(pace: pace)) / pace, most)
            }
            // On the way to a race a second one is quick and relaxed.
            let second = targets?.quality == nil ? hard : .light
            let quality = mix.quality > 0 ? km(hard) + Double(mix.quality - 1) * km(second) : 0
            easyKm = (week - (mix.long > 0 ? longKm : 0) - quality) / Double(mix.easy)
        } else {
            // Only for one that the user adds by hand.
            easyKm = week / max(3, runs)
        }
        easyKm = min(max(easyKm, mix.easy > 0 ? shortKm : startKm), mostEasy)
        // What is left of a usual week isn't all for the easy runs. A race, a way back and a sore joint
        // have a distance to reach.
        if targets?.weekKm == nil, back == nil, startWeek == nil, jointWeekKm == nil,
            let usualEasy = log.usualEasyKm(on: day)
        {
            easyKm = min(easyKm, max(usualEasy * plan.easyOverUsual, startKm))
        }
    }
}
