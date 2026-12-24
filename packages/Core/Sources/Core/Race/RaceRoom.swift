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
    /// And each quality run.
    private var hardKm: [Double] = []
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
            }, maxTrainDays: plan.maxTrainDays, maxDaysInRow: config.training.maxDaysInRow)
        layout.owed = own
        layout.intent = isTarget ? .target : .finish

        var km: [(kind: WorkoutKind, most: Double)] = []
        let cells = layout.solve().cells
        for (day, cell) in zip(layout.days, cells) {
            let minutes = plan.freeDay(day.date)?.minutes.map(Double.init) ?? .infinity
            km += cell.kinds.filter(\.isRun).map { ($0, minutes / pace) }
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
        hardKm = km.filter { $0.kind == .quality }.map(\.most)

        if runs < own.runs {
            let free = layout.days.count(where: \.isFree)
            let lifts = cells.count { cell in
                cell.kinds.contains(.lift) && !cell.kinds.contains(where: \.isRun)
            }
            limit =
                free > plan.maxTrainDays
                ? .trainingDays(plan.maxTrainDays) : lifts > 0 ? .lifts(days: lifts, of: free) : .freeDays
        }
    }

    /// What is left of `level` in such a week.
    ///
    /// - Parameter sessions: How far each of its quality runs goes, the longest form first. Without them
    ///   a quality run counts as an easy one.
    func held(_ level: RaceLevel, sessions: [[Double]] = []) -> RaceLevel {
        var level = level.capped(by: most)
        guard runs > 0 else { return level }
        let others = sessions.isEmpty ? easyKm + hardKm : easyKm
        /// All quality runs, as the day sizes them: at most a share of the week, but in no shorter form
        /// than the last.
        func qualityKm(_ level: RaceLevel) -> Double {
            zip(sessions, hardKm).reduce(0) { sum, run in
                let size = run.0.first { $0 <= level.weekKm * RunLengths.qualityShare } ?? run.0.last ?? 0
                return sum + min(size, run.1, level.longKm)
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

    /// The furthest that the longest run may go in a week of `weekKm`.
    func mostLongKm(ofWeek weekKm: Double) -> Double {
        runs == 1 ? weekKm : weekKm * longShareMax
    }
}

/// Laying out a week takes a while, and the other ways on ask for the same weeks.
final class RaceRooms {
    private struct Key: Hashable {
        var mix: Mix
        var isTarget: Bool
    }

    private var known: [Key: RaceRoom] = [:]
    private var knownSizes: [QualitySession: [Double]] = [:]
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

    /// How far a quality run goes, in each of its forms.
    func sizes(of session: QualitySession) -> [Double] {
        let sizes = knownSizes[session] ?? session.sizes.map { $0.runKm(pace: pace) }
        knownSizes[session] = sizes
        return sizes
    }
}
