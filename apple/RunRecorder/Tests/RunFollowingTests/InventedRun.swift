import Core
import Foundation

@testable import RunFollowing

/// An invented run, told to a follower and a log the way the watch does it.
struct InventedRun {
    var log: RunLog
    var follower: RunFollower
    /// What the runner really did.
    var seconds = 0.0
    var km = 0.0
    var paused = 0.0
    var cues: [Heard] = []
    /// The state after each line of the log.
    var states: [RunState] = []
    var paces: [Int?] = []

    struct Heard: Equatable {
        var cue: RunFollower.Cue
        var seconds: Double
        var km: Double
    }

    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    init(_ script: RunScript) throws {
        let folder = URL.temporaryDirectory.appending(path: "run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        log = RunLog(in: folder, script: script, startedAt: Self.start, timeZone: .gmt)
        try log.add([], at: Self.start)
        follower = RunFollower(script)
    }

    var record: RunRecord { log.history.record }
    var heard: [RunFollower.Cue] { cues.map(\.cue) }

    mutating func tell(_ event: RunFollower.Event) throws {
        let new = follower.take(event)
        for step in follower.takeSteps() {
            try log.add([step], at: Self.start + seconds + paused)
            states.append(log.history.state)
        }
        cues += new.map { Heard(cue: $0, seconds: seconds, km: km) }
    }

    /// A reading of where the runner is, or one that is `off` by some kilometers.
    mutating func read(heartRate: Int? = 140, off: Double = 0, isMeasured: Bool = true) throws {
        // As the recorder does it: the log says how long the run has gone on.
        let active = log.history.activeSeconds(at: Self.start + seconds + paused)
        try tell(
            .reading(
                .init(
                    seconds: active, distance: isMeasured ? .init(seconds: active, km: km + off) : nil,
                    heartRate: heartRate)))
        paces.append(follower.now.pace)
    }

    /// Runs for some seconds, with a reading at the end of every step.
    mutating func run(
        _ time: Double, every step: Double = 1, speed: Double = 0.003, heartRate: Int? = 140,
        isMeasured: Bool = true
    ) throws {
        let end = seconds + time
        while seconds < end - 1e-9 {
            let next = min(step, end - seconds)
            seconds += next
            km += next * speed
            try read(heartRate: heartRate, isMeasured: isMeasured)
        }
    }

    mutating func run(toKm end: Double, every step: Double = 1, speed: Double = 0.003) throws {
        try run((end - km) / speed, every: step, speed: speed)
    }
}

extension RunScript {
    static func easy(km: Double, most: Double?, unit: DistanceUnit = .km) -> RunScript {
        RunScript(
            title: "Easy run", unit: unit, mostKm: most,
            parts: [Part(.run, .km(km), target: .heartRate(atMost: 150))])
    }

    /// 10 minutes easy, the repeats with their recoveries, and a cool-down.
    static func repeats(
        _ count: Int, hard: Int, easy: Int, coolDown: Int = 600, most: Double? = nil
    ) -> RunScript {
        let middle = (1...count).flatMap { number in
            [
                Part(.hard, .seconds(hard), target: .feel, number: number, of: count),
                Part(.recovery, .seconds(easy), number: number, of: count),
            ]
        }
        return RunScript(
            title: "Quality run", unit: .km, mostKm: most,
            parts: [Part(.warmUp, .seconds(600))] + middle + [Part(.coolDown, .seconds(coolDown))])
    }
}
