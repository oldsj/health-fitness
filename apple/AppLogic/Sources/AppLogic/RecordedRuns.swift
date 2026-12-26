import Core
import Foundation
import RunFollowing
import Store

// The runs that our own recorder saves, and how they count before and after Health has them.

/// Whether an app's bundle ID is that of this app, on the phone or the watch.
///
/// - Parameter own: The one of the app that asks.
public func isOurs(_ source: String, own: String? = Bundle.main.bundleIdentifier) -> Bool {
    ourBundles(own).contains(source)
}

/// The phone and the watch.
func ourBundles(_ own: String? = Bundle.main.bundleIdentifier) -> [String] {
    guard let phone = own?.replacing(".watchkitapp", with: ""), !phone.isEmpty else { return [] }
    return [phone, phone + ".watchkitapp"]
}

extension Writer {
    /// Saves what the recorder made of a run. The same run can come again.
    public func save(_ run: RunRecord) throws { try save(RunSession(run), id: RecordID(run.id)) }
}

extension RunSession {
    init(_ run: RunRecord) {
        let zone = TimeZone(identifier: run.timeZone) ?? .gmt
        self.init(
            pickID: run.pickID.map(RecordID.init), startedAt: Moment(run.startedAt),
            endedAt: Moment(run.endedAt), day: Day(LocalMoment(run.startedAt, in: zone)!.day),
            tz: run.timeZone,
            indoor: run.isIndoor, activeSeconds: run.activeSeconds, km: run.km, mostKm: run.mostKm,
            endedAs: Ending(rawValue: run.end.rawValue)!, parts: run.parts.map(Part.init),
            splits: run.splits.map { Split(km: $0.km, seconds: $0.seconds) })
    }

    /// The same run in Health. They overlap by at least half of the shorter one, as copies do.
    func isRun(_ workout: Store::Workout) -> Bool {
        guard workout.type == "run" else { return false }
        let overlap = min(endedAt, workout.endedAt).date
            .timeIntervalSince(max(startedAt, workout.startedAt).date)
        func length(_ start: Moment, _ end: Moment) -> Double { end.date.timeIntervalSince(start.date) }
        return overlap > 0
            && overlap >= min(length(startedAt, endedAt), length(workout.startedAt, workout.endedAt)) / 2
    }

    /// The same run, up to its end. The recorder leaves no shorter one in Health, and allows the same 30 seconds.
    func isWhole(_ workout: Store::Workout) -> Bool {
        isRun(workout) && workout.endedAt.date >= endedAt.date.addingTimeInterval(-30)
    }
}

extension RunSession.Part {
    fileprivate init(_ part: PartResult) {
        let isAlone = part.part.of <= 1
        self.init(
            role: Role(rawValue: part.part.role.rawValue)!, number: isAlone ? nil : part.part.number,
            of: isAlone ? nil : part.part.of, seconds: part.seconds, km: part.km,
            avgHR: part.averageHeartRate.map(Double.init), target: part.part.target,
            result: Result(rawValue: part.result.rawValue)!)
    }
}

/// A run of ours, and the workout that Health has for it, if it has one yet.
struct RecordedRun {
    let session: Saved<RunSession>
    let workout: Saved<Store::Workout>?

    /// One ID for the run, or it would count twice: this device can have the workout from Health before the
    /// other one, and the other one the run. The day from the phone says which of the two it counted.
    func id(in log: DayLog?) -> String {
        if let workout, log?.has(workout.id.text) == true { return workout.id.text }
        return session.id.text
    }

    /// What `Core` needs to give the kinds of hard runs their turns. `nil` for any other run.
    func hardRun(_ reader: Reader) throws -> HardRun? {
        struct Output: Decodable { var pick: Core::Workout }
        guard let id = session.body.pickID, let pick = try reader.find(Store::Pick.self, id)?.body,
            pick.kind == .runQuality,
            // One that can't be read was made by another version. Then its kind isn't known.
            let run = try? JSONDecoder().decode(Output.self, from: Data(pick.output.text.utf8)).pick.run
        else { return nil }
        let parts = session.body.parts.filter {
            ($0.role == .hard || $0.role == .quick) && $0.result != .added
        }
        // It ended in the warm-up, so that kind keeps its turn.
        guard !parts.isEmpty else { return nil }
        return HardRun(
            id: session.id.text, day: session.body.day.date, run: run,
            parts: parts.map {
                .init(seconds: $0.seconds, km: $0.km, target: $0.target, isWhole: $0.result == .done)
            }, effort: workout?.body.effortSource == .user ? workout?.body.effort : nil)
    }
}

extension Reader {
    /// The runs of the last 90 days that our recorder saved.
    func recordedRuns(among workouts: [Saved<Store::Workout>], today: LocalDate) throws -> [RecordedRun] {
        let first = today.adding(days: -HealthImport.months * 30)
        return try all(RunSession.self, days: Day(first)...Day(today.adding(days: 1)))
            .sorted { $0.body.startedAt < $1.body.startedAt }
            .map { session in
                RecordedRun(session: session, workout: workouts.first { session.body.isRun($0.body) })
            }
    }
}
