import Core
import Foundation
import Store

extension Store {
    /// Brings in a copy. One whose settings the rules refuse changes nothing, because the app couldn't open
    /// with them.
    ///
    /// Into a week that is still partly a guess, the rest of it comes from the copy. What the user said here stays,
    /// whatever its date is.
    ///
    /// A copy and Health can both have a workout, and a lift from a file can be in only one of them. So copies are
    /// marked and lifts tied once more after it, and the result is the same whichever came first.
    ///
    /// - Parameter own: The bundle ID of this app. Of two copies of a workout, its own one counts.
    public func bringIn(
        _ copy: Data, now: Date = .now, in timeZone: TimeZone = .current,
        own: String? = Bundle.main.bundleIdentifier
    ) throws -> Writer.MergeResult {
        var here: SaidHere?
        return try importFile(copy) {
            here = try SaidHere($0)
        } after: { writer, records in
            try writer.settle(after: records, here, now: now, in: timeZone, own: own)
        }
    }
}

extension Writer {
    /// Has everything fit together again after records came in from a copy or the server. Throws if the rules refuse
    /// the settings, because the app couldn't open with them.
    ///
    /// - Parameter here: What the user had said about their week on this phone before that, if it has to stay.
    func settle(after records: [Record], _ here: SaidHere?, now: Date, in timeZone: TimeZone, own: String?)
        throws
    {
        try here?.save(self)
        do {
            _ = try Core::Config(reader.config()?.body, reader.profile()?.body)
        } catch is DecodingError {
            throw StoreError.damaged("the settings")
        }
        let hasWorkouts = records.contains { $0.kind == .workout || $0.kind == .liftEvent }
        guard role == .phone, hasWorkouts else { return }
        try settleWorkouts(own: own)
        try linkCheckIns(today: Day(LocalMoment(now, in: timeZone)!.day))
    }
}

extension Writer {
    /// Goes through all workouts as `HealthImport` does with those it reads: one that is there twice counts once,
    /// and each lift from a file has its workout.
    fileprivate func settleWorkouts(own: String?) throws {
        let all = try reader.all(Store::Workout.self)
        guard let first = all.first?.body.day.date, let last = all.last?.body.day.date else { return }
        let days = Dictionary(grouping: all, by: \.body.day.date)
        var settled: [RecordID: Store::Workout] = [:]
        // Copies are at most two days apart, so a month at a time is enough.
        for start in stride(from: 0, through: last.days(since: first), by: 30) {
            let from = first.adding(days: start)
            let workouts = (-2..<32).flatMap { days[from.adding(days: $0)] ?? [] }
            let range = Day(from)...Day(from.adding(days: 29))
            for (id, workout) in countingOnce(
                Dictionary(uniqueKeysWithValues: workouts.map { ($0.id, $0.body) }), own: own)
            where range.contains(workout.day) {
                settled[id] = workout
            }
        }
        // Two phones can have tied one lift from a file to two workouts, and then each would take the place of the
        // lift. Those are tied anew.
        let fromFiles = Set(try reader.importedSpans().map(\.id))
        let ties = Dictionary(grouping: settled.filter(\.value.counts), by: \.value.liftSessionID)
        for (lift, workouts) in ties where workouts.count > 1 && lift.map(fromFiles.contains) == true {
            for id in workouts.map(\.key) { settled[id]!.liftSessionID = nil }
        }
        for (id, workout) in settled.sorted(by: { $0.key < $1.key }) { try save(workout, id: id) }
        try linkImports(days: Day(first)...Day(last))
    }
}
