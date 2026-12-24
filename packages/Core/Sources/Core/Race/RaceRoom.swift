/// What a normal week holds of a mix: the runs that fit on the free days, and how far they go in the
/// time there is.
struct RaceRoom {
    /// With the runs that fit. The rest is as it was.
    var mix: Mix
    var runs: Int
    /// The furthest that the longest run can go, and all of them.
    var most = RaceLevel(longKm: 0, weekKm: 0)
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
        var layout = WeekLayout(
            days: (0..<7).map { offset in
                var day = WeekLayout.Day(date: monday.adding(days: offset))
                let free = plan.freeDay(day.date)
                day.isFree = free != nil
                day.allowsTwo = free?.allowsTwo == true
                day.isLongRunDay = plan.longRunDays.contains(day.date.weekday)
                if let free, Double(free.minutes ?? .max) >= plan.runMinutes {
                    day.allowed = Set(kinds.filter { own[$0] > 0 })
                }
                return day
            }, maxTrainDays: plan.maxTrainDays, maxDaysInRow: config.training.maxDaysInRow)
        layout.owed = own
        layout.intent = isTarget ? .target : .finish

        var km: [(kind: WorkoutKind, most: Double)] = []
        for (day, cell) in zip(layout.days, layout.solve().cells) {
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
    }

    /// What is left of `level` in such a week.
    func held(_ level: RaceLevel) -> RaceLevel {
        var level = level.capped(by: most)
        // Without a long run they are all about as long, and a single run is the whole week.
        if mix.long == 0 || runs == 1, runs > 0 {
            level.longKm = min(
                level.longKm, unit.roundedDown(km: level.weekKm / Double(runs), isGrowing: true))
        }
        level.weekKm = min(level.weekKm, Double(runs) * level.longKm)
        return level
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
    private let make: (Mix, Bool) -> RaceRoom

    init(on day: LocalDate, pace: Double, config: Config) {
        make = { RaceRoom($0, isTarget: $1, on: day.weekStart, pace: pace, config: config) }
    }

    func room(for mix: Mix, isTarget: Bool) -> RaceRoom {
        let key = Key(mix: mix, isTarget: isTarget)
        let room = known[key] ?? make(mix, isTarget)
        known[key] = room
        return room
    }
}
