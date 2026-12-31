import Core
import Foundation
import Store

// What the watch adds to the day that the phone sent.

/// What was done from some day on.
struct NewTraining {
    var runs: [Run]
    var lifts: [Lift]
    var rides: [Ride]
    var walks: [Walk]
    var others: [OtherWorkout]
}

extension History {
    func training(from day: LocalDate) -> NewTraining {
        NewTraining(
            runs: runs.filter { $0.day >= day }, lifts: lifts.filter { $0.day >= day },
            rides: rides.filter { $0.day >= day }, walks: walks.filter { $0.day >= day },
            others: (others ?? []).filter { $0.day >= day })
    }
}

extension Today {
    mutating func add(_ new: NewTraining) {
        (runs, lifts, rides, walks) = (new.runs, new.lifts, new.rides, new.walks)
        others = new.others.isEmpty ? nil : new.others
    }
}

extension SentDay {
    /// What the watch saw in Health that the phone may not have had yet. The rules skip what they have.
    func newer(in history: History) -> NewTraining {
        history.training(from: snapshot.derived.asOf)
    }

    /// The training that both know of, day by day.
    func log(with history: History, _ health: HealthImport.Progress, on today: LocalDate) -> DayLog {
        var log = snapshot.derived.log
        let new = newer(in: history)
        log.add(
            runs: new.runs, lifts: new.lifts, rides: new.rides, walks: new.walks, others: new.others,
            config: snapshot.config.training)
        // Without access Health is empty and doesn't say why, so only one that has given something can say
        // that a day had nothing. The watch keeps about a week of it.
        if health.hasFound, health.lastRead != nil,
            today.days(since: snapshot.derived.asOf) <= snapshot.config.plan.derivedMaxDays
        {
            log.through = max(log.through, history.through)
        }
        return log
    }
}

extension Known {
    /// On the watch: how many days old what the phone sent is.
    public var age: Int { sent.map { max(0, today.days(since: $0.snapshot.derived.asOf)) } ?? 0 }

    /// The run is on, as far as this app can tell, until it comes in from Health. The Workout app doesn't
    /// say when one ends or was never begun, so after this many hours it counts as over.
    ///
    /// - Parameter start: `LocalState.runStarted`.
    public func isOutOnRun(since start: Date?, now: Date) -> Bool {
        guard let start, (0..<Self.longestRunHours * 3_600).contains(now.timeIntervalSince(start)) else {
            return false
        }
        return !workouts.contains { $0.body.type == "run" && $0.body.endedAt.date > start }
    }
    private static let longestRunHours = 6.0

    /// A sore spot has ruled out running by now, so the steps of a run that is going on are over. The way back
    /// is still recorded.
    public var endsSteps: Bool { limitsNow.contains(where: \.forbidsRuns) }
}

/// Today on the watch.
public struct WatchToday: Sendable {
    public let known: Known
    /// `nil` while the past isn't enough for one (`Known.hasPlan`), and while something about a sore spot is
    /// still on its way from the phone. Then nobody knows whether a run is fine.
    public let pick: Recommendation?
    /// What may be recorded while the past isn't enough for a pick. `nil` once it is, also when the pick can't
    /// be offered right now: then nothing starts until the rest has come. Also while the phone is new and waits for its
    /// server.
    public let own: OwnWorkouts?
}

extension Store {
    /// Works out today on the watch, by itself, from the last day that the phone sent and all that was said
    /// since. Call it when the app opens, after every change and message, and again before a run starts.
    public func watchToday(
        sent: SentDay, health: HealthImport.Progress, now: Date, in timeZone: TimeZone
    ) throws -> WatchToday {
        let known = try refresh(health: health, now: now, in: timeZone, sent: sent)
        // The state of a sore spot that isn't here yet stays due.
        guard !known.isBehind, try read({ try $0.painStatesDue().isEmpty }) else {
            return WatchToday(known: known, pick: nil, own: nil)
        }
        guard known.hasPlan else { return WatchToday(known: known, pick: nil, own: known.ownWorkouts()) }
        return WatchToday(known: known, pick: try pickToOffer(known, now: now), own: nil)
    }

    /// Makes today's pick and keeps it. `nil` if what came since rules out offering it.
    private func pickToOffer(_ known: Known, now: Date) throws -> Recommendation? {
        let pick = known.decide()
        try write(now: now) { try $0.keep(pick, known) }
        return try read { try $0.pickToOffer(on: Day(known.today)) != nil } ? pick : nil
    }
}
