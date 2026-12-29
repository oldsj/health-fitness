import Core
import Foundation
import RunFollowing
import Store

/// One of this week's runs, using the same copy and distance as the week. Nothing here is saved.
public struct FinishedRun: Identifiable, Sendable {
    public let run: Run
    public var id: String { run.id }
    public let workoutID: UUID?
    public let indoor: Bool?
    public let timeZone: TimeZone
    public let activeSeconds: Double?
    public let averageHR: Double?
    public let ending: RunSession.Ending?
    public let parts: [RunSession.Part]
    public let soreSpots: [RecordID]
    let savedSplits: [RunSession.Split]

    public var km: Double? { run.km > 0 ? run.km : nil }
    public var seconds: Double { activeSeconds ?? run.minutes * 60 }
    public var pace: Double? {
        guard let km, let activeSeconds, activeSeconds > 0 else { return nil }
        return activeSeconds / km
    }

    init(
        _ run: Run, workout: Saved<Store::Workout>?, session: Saved<RunSession>?,
        copies: [RecordID], spots: [Known.Spot]
    ) {
        self.run = run
        workoutID = workout.flatMap { UUID(uuidString: $0.id.text) }
        let own = session?.body
        indoor = own?.indoor ?? workout?.body.indoor
        timeZone = TimeZone(identifier: workout?.body.tz ?? own?.tz ?? "") ?? .current
        activeSeconds = own?.activeSeconds ?? workout?.body.activeMin.map { $0 * 60 }
        averageHR = workout?.body.avgHR
        ending = own?.endedAs
        parts = (own?.parts ?? []).map { part in
            var part = part
            if run.km <= 0 { part.km = nil }
            return part
        }
        savedSplits = run.km > 0 ? own?.splits ?? [] : []
        // A check-in is about one workout, even on a day with two runs. A correction can take it back.
        let ids = Set(copies + [session?.id, workout?.id].compactMap(\.self))
        soreSpots = spots.compactMap { spot in
            let answer = spot.checks.compactMap { check in
                check.body.workoutUUID.map(ids.contains) == true ? check.body.during : nil
            }.max { $0.at < $1.at }
            return (answer?.value ?? 0) > 0 ? spot.id : nil
        }
    }

    /// When the user changes units, interpolate between the saved boundaries.
    public func splits(each: Double) -> [RunSession.Split] {
        guard !savedSplits.isEmpty else { return [] }
        if savedSplits.allSatisfy({ $0.km <= each + 1e-9 }),
            savedSplits.dropLast().allSatisfy({ abs($0.km - each) < 1e-9 })
        {
            return savedSplits
        }
        var mark = RunMark.start
        return Self.splits(
            each: each,
            marks: savedSplits.map {
                mark.seconds += $0.seconds
                mark.km += $0.km
                return mark
            })
    }

    static func splits(each: Double, marks: [RunMark]) -> [RunSession.Split] {
        Splits.measured(each: each, marks: marks).map { .init(km: $0.km, seconds: $0.seconds) }
    }
}
