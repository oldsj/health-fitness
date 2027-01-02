import Testing

@testable import Core

// B1 to B11 from docs/records.md, without the test days of B8, B10 and B11.

private func effort(
    _ id: String, _ on: LocalDate, _ times: [RunDistance: Int], indoor: Bool? = false,
    meters: Double = 12_000,
    over: Bool = false, answer: Bool? = nil
) -> RunEffort {
    RunEffort(
        workoutID: id, day: on, isIndoor: indoor, meters: meters,
        stretches: BestStretches(isTrusted: true, times: times.mapValues { $0 * 1000 }), isOverLimit: over,
        answer: answer)
}

private func typed(
    _ id: String, _ on: LocalDate, _ distance: RunDistance, _ seconds: Double,
    _ method: ResultMethod = .handTimed, run: String? = nil, over: Bool = false
) -> TypedRun {
    TypedRun(
        id: id, day: on, distance: distance, milliseconds: Int((seconds * 1000).rounded()), method: method,
        workoutID: run, isOverLimit: over)
}

private func mark(_ line: RecordLine?) -> LiftMark? {
    if case .lift(let mark) = line?.result { mark } else { nil }
}

// Too little to go by, and the days on which comparing would push somebody.
@Test func b8AndB10OverALimit() {
    let sprints = RunRecords(
        efforts: [],
        typed: [
            typed("1", day(0), .m200, 35), typed("2", day(20), .m200, 33.4, over: true),
        ])
    #expect(sprints.results(.m200).count == 2 && sprints.line(for: "2") == nil)

    let runs = [
        effort("1", day(0), [.k10: 3700]), effort("2", day(10), [.k10: 3650]),
        effort("3", day(20), [.k10: 3600]),
    ]
    let before = RunRecords(efforts: runs)
    let after = RunRecords(efforts: runs + [effort("4", day(30), [.k10: 3520], meters: 12_500, over: true)])
    #expect(after.results(.k10).last?.milliseconds == 3_520_000 && after.line(for: "4") == nil)
    #expect(after.card(.k10, today: day(30)).next == before.card(.k10, today: day(30)).next)
    let over = effort("4", day(30), [.k10: 3520], meters: 12_500, over: true)
    #expect(RecordConfig().longestRuns(runs + [over], today: day(30)).map(\.workoutID) == ["4"])
}

// What must never count as a road best.
// A real sprint is faster than 2:10 a km, and must not be taken for an error.
