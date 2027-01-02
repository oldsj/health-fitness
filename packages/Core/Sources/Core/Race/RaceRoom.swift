/// What a normal week holds of a mix: the runs that fit on the free days, and how far they go in the
/// time there is.
struct RaceRoom {
    /// With the runs that fit. The rest is as it was.
    var mix: Mix
    var runs: Int
    /// What keeps the other runs out. `nil` when all of them fit.
    var limit: RoomLimit?
    /// The furthest that the longest run can go, and all of them.
    var most = RaceLevel(longKm: 0, weekKm: 0)
    /// The furthest that each of the easy and long runs can go in the time of its day.
    private var easyKm: [Double] = []
    /// The minutes that each quality run has, and how far that is at an easy pace.
    private var hard: [(minutes: Double, km: Double)] = []
    private let unit: DistanceUnit
    private let longShareMax: Double

    /// - Parameters:
    ///   - monday: Of any week. They are all the same to it.
    ///   - pace: Minutes a km.
    init(_ own: Mix, isTarget: Bool, on monday: LocalDate, pace: Double, config: Config) {
        let plan = config.plan
        mix = own
        runs = 0
        unit = plan.unit
        longShareMax = plan.longShareMax
        // Every run is a ride then.
        guard !plan.ridesForRuns else { return }

        let kinds: [WorkoutKind] = [.quality, .long, .easy, .lift, .ride, .walk]
        let dates = (0..<7).map { monday.adding(days: $0) }
        let longRunDays = plan.longRunDays(among: dates)
        var layout = WeekLayout(
            days: dates.map { date in
                var day = WeekLayout.Day(date: date)
                let free = plan.freeDay(date)
                day.isFree = free != nil
                day.allowsTwo = free?.allowsTwo == true
                day.isLongRunDay = longRunDays.contains(date)
                if let free, Double(free.minutes ?? .max) >= plan.runMinutes {
                    day.allowed = Set(kinds.filter { own[$0] > 0 })
                }
                return day
            }, maxTrainDays: plan.maxTrainDays, maxDaysInRow: config.training.maxDaysInRow,
            liftRestDays: plan.liftRestDays)
        layout.owed = own
        layout.intent = isTarget ? .target : .finish
        layout.hasNeededLifts = plan.hasNeededLifts
        var trainDays = plan.maxTrainDays
        // What Aggressive adds depends on the score of each day, so nobody can count on it for a race.
        if plan.level == .relaxed {
            let lifts = layout.solve().cells.count(where: \.hasLift)
            for index in layout.days.indices { layout.days[index].allowsTwo = false }
            layout.hold(to: .relaxed, lifts: lifts, config)
            trainDays = plan.level.trainDays(trainDays)
        }

        var km: [(kind: WorkoutKind, minutes: Double, most: Double)] = []
        let cells = layout.solve().cells
        for (day, cell) in zip(layout.days, cells) {
            let minutes = plan.freeDay(day.date)?.minutes.map(Double.init) ?? .infinity
            km += cell.kinds.filter(\.isRun).map { ($0, minutes, minutes / pace) }
        }
        for kind in [WorkoutKind.long, .quality, .easy] { mix[kind] = km.count { $0.kind == kind } }
        runs = km.count
        let easyMost = plan.noLongMaxMinutes / pace
        let long =
            km.first { $0.kind == .long }?.most
            ?? min(easyMost, km.filter { $0.kind == .easy }.map(\.most).max() ?? easyMost)
        most.longKm = runs > 0 ? unit.roundedDown(km: long, isGrowing: true) : 0
        most.weekKm = km.reduce(0) { $0 + min($1.most, long) }
        easyKm = km.filter { $0.kind != .quality }.map(\.most)
        hard = km.filter { $0.kind == .quality }.map { ($0.minutes, $0.most) }

        if runs < own.runs {
            let free = layout.days.count(where: \.isFree)
            let lifts = cells.count { cell in
                cell.kinds.contains(.lift) && !cell.kinds.contains(where: \.isRun)
            }
            limit =
                free > trainDays
                ? .trainingDays(trainDays) : lifts > 0 ? .lifts(days: lifts, of: free) : .freeDays
        }
    }

    /// What is left of `level` in such a week.
    ///
    /// - Parameter sessions: All forms of each of its quality runs, in the order a day tries them.
    ///   Without them a quality run counts as an easy one.
    func held(_ level: RaceLevel, sessions: [[QualitySize]] = []) -> RaceLevel {
        var level = level.capped(by: most)
        guard runs > 0 else { return level }
        let others = sessions.isEmpty ? easyKm + hard.map(\.km) : easyKm
        /// All quality runs, as the day sizes them. The last form may be more than its share of the week,
        /// and a day with too little time for that one has none.
        func qualityKm(_ level: RaceLevel) -> Double {
            zip(sessions, hard).reduce(0) { sum, run in
                let (sizes, day) = run
                guard let last = sizes.last, Double(last.minutes) <= day.minutes else { return sum }
                return sum + (fitting(sizes, day.minutes, level)?.km ?? min(last.km, level.longKm))
            }
        }
        // Without a long run the easy ones are all about as long, and a single run is the whole week.
        if (mix.long == 0 || runs == 1) && !others.isEmpty {
            let each = (level.weekKm - qualityKm(level)) / Double(others.count)
            level.longKm = min(level.longKm, unit.roundedDown(km: each, isGrowing: true))
        }
        // A shorter week has shorter quality runs, and beside nothing but those also a shorter long run.
        // So until neither changes any more.
        while true {
            let last = level
            level.weekKm = min(
                level.weekKm, others.reduce(qualityKm(level)) { $0 + min($1, last.longKm) })
            if mix.long > 0, others.count == 1, !sessions.isEmpty {
                level.longKm = min(
                    level.longKm, unit.roundedDown(km: mostLongKm(ofWeek: level.weekKm), isGrowing: true))
            }
            if level == last { return level }
        }
    }

    /// The first form of a quality run that fits its minutes, the cap on a single run and the share of
    /// the week.
    private func fitting(_ sizes: [QualitySize], _ minutes: Double, _ level: RaceLevel) -> QualitySize? {
        let most = min(level.weekKm * RunLengths.qualityShare, level.longKm)
        return sizes.first { Double($0.minutes) <= minutes && $0.km <= most }
    }

    /// Which session the week's first quality run comes to. The easy runs get what it leaves of the week.
    func session(_ sizes: [QualitySize], in level: RaceLevel) -> QualitySession {
        hard.first.flatMap { fitting(sizes, $0.minutes, level) }?.session ?? .light
    }

    /// The furthest that the longest run may go in a week of `weekKm`.
    func mostLongKm(ofWeek weekKm: Double) -> Double {
        runs == 1 ? weekKm : weekKm * longShareMax
    }

    /// The same share, from what the other runs of its week come to.
    func mostLongKm(beside othersKm: Double) -> Double {
        runs == 1 || mix.long == 0 ? .infinity : othersKm * longShareMax / (1 - longShareMax)
    }
}

/// One form of a quality run.
struct QualitySize {
    /// In its longest form.
    var session: QualitySession
    var km: Double
    var minutes: Int
}

/// Laying out a week takes a while, and the other ways on ask for the same weeks.
final class RaceRooms {
    private struct Key: Hashable {
        var mix: Mix
        var isTarget: Bool
    }

    private var known: [Key: RaceRoom] = [:]
    private var knownSizes: [[QualitySession]: [QualitySize]] = [:]
    private let make: (Mix, Bool) -> RaceRoom
    private let pace: Double

    init(on day: LocalDate, pace: Double, config: Config) {
        self.pace = pace
        make = { RaceRoom($0, isTarget: $1, on: day.weekStart, pace: pace, config: config) }
    }

    func room(for mix: Mix, isTarget: Bool) -> RaceRoom {
        let key = Key(mix: mix, isTarget: isTarget)
        let room = known[key] ?? make(mix, isTarget)
        known[key] = room
        return room
    }

    /// All forms of a quality run, in the order a day tries them.
    func sizes(of session: QualitySession, isTarget: Bool) -> [QualitySize] {
        let sessions = session.orLess(isTarget: isTarget)
        let sizes =
            knownSizes[sessions]
            ?? (sessions + [.light]).flatMap { session in
                session.sizes.map {
                    QualitySize(
                        session: session, km: $0.runKm(pace: pace), minutes: $0.runMinutes(pace: pace))
                }
            }
        knownSizes[sessions] = sizes
        return sizes
    }
}
