// The steps of the runs that have some: quality runs, and the fast finish of a long run.

extension PlanConfig {
    /// What easy running holds on to, whatever run it is in.
    public var calmTarget: RunDetails.Step.Target {
        easyMaxHeartRate.map { .heartRate(atMost: $0) } ?? .feel
    }
}

extension RunDetails.Block {
    fileprivate static func calm(
        _ role: RunDetails.Step.Role, minutes: Int, _ target: RunDetails.Step.Target
    ) -> Self {
        .init(
            repeats: 1,
            steps: [.init(kind: .easy, length: .seconds(minutes * 60), role: role, target: target)])
    }
}

extension QualitySession {
    /// The hard part as steps.
    fileprivate func blocks(
        _ target: RunDetails.Step.Target, calm: RunDetails.Step.Target
    ) -> [RunDetails.Block] {
        sets.map { set in
            var steps = [
                RunDetails.Step(
                    kind: .hard, length: set.hard, role: kind == .quick ? .quick : nil, target: target)
            ]
            if set.easySeconds > 0 {
                steps.append(
                    .init(kind: .easy, length: .seconds(set.easySeconds), role: .recovery, target: calm))
            }
            return .init(repeats: set.count, steps: steps)
        }
    }

    /// The whole quality run, with the easy minutes before and after. Whether a day has room for it is up to whoever
    /// asks, with `runKm` and `runMinutes`.
    ///
    /// - Parameters:
    ///   - pace: Easy minutes a km.
    ///   - hardPace: The fastest that the hard parts are likely to be, in seconds a km, see `DayLog.hardPace`.
    ///   - target: What the hard parts show.
    ///   - calm: What the easy ones show, see `PlanConfig.calmTarget`.
    public func workout(
        pace: Double, hardPace: Double?, target: RunDetails.Step.Target, calm: RunDetails.Step.Target
    ) -> Workout {
        let easy = RunLengths.easyBeforeQuality
        var workout = Workout(.quality, title: "Quality run", minutes: runMinutes(pace: pace))
        workout.run = RunDetails(
            km: (runKm(pace: pace, hardPace: hardPace) * 10).rounded(.down) / 10,
            blocks: [.calm(.warmUp, minutes: easy, calm)] + blocks(target, calm: calm)
                + [.calm(.coolDown, minutes: easy, calm)],
            effort: effort, session: kind)
        return workout
    }
}

extension WeekPlanner {
    var calmTarget: RunDetails.Step.Target { config.plan.calmTarget }

    /// The first with room: of what a race or a sore spot sets, or else the kind done longest ago.
    ///
    /// - Parameter other: One that it takes the place of, so it is no longer and no harder.
    func quality(
        on date: LocalDate, _ limits: Limits, most: Double, minutes: Int?, _ log: DayLog,
        inPlaceOf other: Workout? = nil
    ) -> Workout? {
        func run(_ session: QualitySession, isLast: Bool) -> Workout? {
            let isRacePace = session.kind == .racePace
            let own =
                isRacePace
                ? racePace(on: date, log)
                : session.kind.map {
                    log.target(for: $0, on: date, feelBefore: bounds.feelBefore, config: config)
                }
            let target = session.target ?? own ?? .feel
            // By feel it is likely to be as fast as the pace that isn't shown.
            var hardPace = isRacePace ? targets?.racePace : log.hardPace(for: session.kind, on: date)
            if case .pace(let fastest, _) = target { hardPace = Double(fastest) }
            let workout = quality(
                session, target, hardPace: hardPace, limits, most: most, minutes: minutes, isLast: isLast)
            return workout.flatMap { workout in
                other.map { workout.isMore(than: .init(date, $0)) } == true ? nil : workout
            }
        }
        // Before the race's own: a bone, and a choice by hand on a day that rules quality out.
        if limits.qualityPerWeek != nil { return run(.light, isLast: true) }
        var sessions = log.hardSessions(on: date).map { log.session($0, on: date) }
        if let session = lengths.session {
            // Two hard ones in a week would be too much.
            let isSecond = log.days.contains {
                date.weekStart <= $0.day && $0.day < date && $0.kinds[.quality] ?? 0 > 0
            }
            sessions = (targets?.quality != nil && isSecond ? .light : session)
                .orLess(isTarget: targets?.intent == .target)
        }
        for session in sessions {
            if let workout = run(session, isLast: false) { return workout }
        }
        return run(.light, isLast: true)
    }

    /// Less of it when the day has less room. With too little left it isn't a quality run.
    ///
    /// - Parameters:
    ///   - hardPace: What the length is worked out with, in seconds a km. `target` is only what is shown.
    ///   - isLast: Nothing else is tried after it, so in a small week its shortest form may
    ///     be more than the share that quality has.
    private func quality(
        _ session: QualitySession, _ target: RunDetails.Step.Target, hardPace: Double?, _ limits: Limits,
        most: Double, minutes: Int?, isLast: Bool
    ) -> Workout? {
        func km(_ size: QualitySession) -> Double { size.runKm(pace: lengths.pace, hardPace: hardPace) }
        func length(_ size: QualitySession) -> Int { size.runMinutes(pace: lengths.pace) }
        let sizes = session.sizes
        guard
            let size = sizes.first(where: {
                km($0) <= most && length($0) <= minutes ?? .max
                    && (km($0) <= lengths.qualityKm || (isLast && $0 == sizes.last))
            })
        else { return nil }
        var workout = size.workout(pace: lengths.pace, hardPace: hardPace, target: target, calm: calmTarget)
        workout.run?.noHills = limits.noHills
        workout.run?.mostKm = most.isFinite ? most : nil
        return workout
    }

    // MARK: The fast finish

    /// Whether a long run on `date` ends with a few quick parts. Never on a day that rules out a quality
    /// run, never on a healing bone, not on the way to just finishing a race, and once a week.
    func hasFastFinish(on date: LocalDate, _ limits: Limits, _ log: DayLog) -> Bool {
        config.plan.fastFinish && targets?.intent != .finish && limits.allows(.quality) && !limits.isRunWalk
            && limits.qualityPerWeek == nil && bounds.later.qualityPerWeek == nil
            && log.isQualityDue(inWeekOf: date, config: config.plan)
            && !log.days.contains {
                date.weekStart <= $0.day && $0.day <= date && $0.kinds[.long] ?? 0 > 0
            }
    }

    /// What to hold the parts at race pace to. `nil` by feel.
    private func racePace(on date: LocalDate, _ log: DayLog) -> RunDetails.Step.Target? {
        guard let pace = targets?.racePace,
            !log.goesByFeel(on: date, before: bounds.feelBefore, config.training)
        else { return nil }
        return .range(from: pace, config.plan.unit)
    }

    /// The same distance, with its last quarter at race pace and then a cool-down. Without a pace to
    /// trust it has the fast finish of any other week.
    func withFinish(_ run: RunDetails, on date: LocalDate, _ log: DayLog) -> RunDetails {
        guard targets?.endsAtRacePace == true, let pace = racePace(on: date, log) else {
            return withFastFinish(run, on: date, log)
        }
        let coolDown = 5
        let quarter = config.plan.unit.roundedDown(km: run.km / 4, isGrowing: true)
        let before = run.km - quarter - Double(coolDown) / lengths.pace
        // One with walking breaks has more than this one step.
        guard run.blocks.count == 1, var main = run.blocks.first, main.steps.count == 1, quarter > 0,
            before > 0
        else { return run }
        main.steps[0].length = .km((before * 10).rounded(.down) / 10)
        var run = run
        run.effort += 1
        run.blocks = [
            main, .init(repeats: 1, steps: [.init(kind: .hard, length: .km(quarter), target: pace)]),
            .calm(.coolDown, minutes: coolDown, calmTarget),
        ]
        return run
    }

    /// The same distance, with a few quick parts and a cool-down in place of its last part. A run that
    /// would be mostly finish stays as it is, and so does one with walking breaks.
    func withFastFinish(_ run: RunDetails, on date: LocalDate, _ log: DayLog) -> RunDetails {
        let finish = QualitySession(
            [.init(6, .seconds(20), easySeconds: 60)], effort: run.effort, kind: .quick)
        let coolDown = 5
        let finishMinutes = finish.easyMinutes(
            pace: lengths.pace, hardPace: log.hardPace(for: .quick, on: date))
        let finishKm = (finishMinutes + Double(coolDown)) / lengths.pace
        guard run.blocks.count == 1, var main = run.blocks.first, main.repeats == 1, main.steps.count == 1,
            case .km(let km) = main.steps[0].length, finishKm <= km / 2
        else { return run }
        main.steps[0].length = .km(((km - finishKm) * 10).rounded(.down) / 10)
        var run = run
        run.blocks =
            [main] + finish.blocks(.feel, calm: calmTarget)
            + [.calm(.coolDown, minutes: coolDown, calmTarget)]
        return run
    }
}
