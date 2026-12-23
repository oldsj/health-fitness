@testable import Core

// The app has to pass its settings everywhere, so nobody can forget them. Tests mean the defaults.

extension DayLog {
    init(
        runs: [Run] = [], lifts: [Lift] = [], rides: [Ride] = [], from: LocalDate?, through: LocalDate,
        statedLongestKm: Double? = nil
    ) {
        self.init(
            runs: runs, lifts: lifts, rides: rides, from: from, through: through,
            statedLongestKm: statedLongestKm, config: TrainingConfig())
    }

    mutating func add(runs: [Run] = [], lifts: [Lift] = [], rides: [Ride] = []) {
        add(runs: runs, lifts: lifts, rides: rides, config: TrainingConfig())
    }

    func acwr(on day: LocalDate, plannedKm: Double) -> Double? {
        acwr(on: day, plannedKm: plannedKm, config: TrainingConfig())
    }
    func runCapKm(on day: LocalDate, step: Double? = nil) -> Double {
        runCapKm(on: day, step: step, config: TrainingConfig())
    }
    func runningBefore(_ day: LocalDate) -> RunningBefore { runningBefore(day, config: TrainingConfig()) }
    func runBreak(on day: LocalDate) -> RunBreak? { runBreak(on: day, config: TrainingConfig()) }
    func afterRace(on day: LocalDate) -> AfterRace? { afterRace(on: day, config: TrainingConfig()) }
}

extension PainRecord {
    func status(on day: LocalDate, log: DayLog) -> PainStatus {
        status(on: day, log: log, config: Config())
    }
}

extension WellbeingLog {
    func status(on day: LocalDate, training: DayLog) -> Wellbeing {
        status(on: day, training: training, config: PainConfig())
    }
}

extension DailyInput {
    /// Nothing wrong, and no run planned.
    init(day: LocalDate, log: DayLog, pain: [PainRecord] = []) {
        self.init(
            day: day, log: log, wellbeing: WellbeingLog(), pain: pain, hasNewSoreSpot: false, plannedKm: 0)
    }
}

extension DailyRules {
    init(_ input: DailyInput) { self.init(input, config: Config()) }
}
