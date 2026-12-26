import Core
import Foundation
import Testing

@testable import RunFollowing

/// G1 to G13 in docs/running.md.
@Suite struct RunFollowing {
    @Test func g1TheEndAndTheLimitAreEachSaidOnce() throws {
        var run = try InventedRun(.easy(km: 5, most: 6.2))
        try run.run(toKm: 6.5)
        try run.tell(.end)
        #expect(run.heard == [.thatsTheRun, .todaysLimit])
        #expect(abs(run.cues[0].km - 5) < 0.004 && abs(run.cues[1].km - 6.2) < 0.004)
        let km = try #require(run.record.km)
        #expect(run.record.end == .done && abs(km - 6.5) < 1e-6)
    }

    @Test func g2ALimitNearTheEndIsNotSaidAgain() throws {
        var run = try InventedRun(.easy(km: 5, most: 5.05))
        try run.run(toKm: 5.3)
        #expect(run.heard == [.thatsTheRun])
    }

    @Test func g3APauseIsLeftOut() throws {
        var run = try InventedRun(.easy(km: 3, most: 4))
        try run.run(toKm: 1.5)
        try run.tell(.pause)
        for _ in 1...90 {
            run.paused += 1
            try run.read()
        }
        try run.tell(.resume)
        try run.run(toKm: 3)
        try run.tell(.end)
        let record = run.record
        #expect(abs(record.activeSeconds - 1000) < 0.01)
        #expect(record.splits.allSatisfy { abs($0.seconds - 1000.0 / 3) < 0.01 } && record.splits.count == 3)
        #expect(run.paces.compactMap(\.self).allSatisfy { $0 == 335 })
        #expect(abs(record.endedAt.timeIntervalSince(record.startedAt) - 1090) < 0.01)
        let before = run.log.history.date(atSeconds: 400).timeIntervalSince(record.startedAt)
        let after = run.log.history.date(atSeconds: 600).timeIntervalSince(record.startedAt)
        #expect(before == 400 && after == 690)
    }

    @Test func g4AWrongReadingMovesNothing() throws {
        func run(jump: Double, back: Double) throws -> InventedRun {
            var run = try InventedRun(.easy(km: 3, most: 4))
            try run.run(300, every: 3)
            // 0.9 km is done, so 200 m too many would end the first split early.
            for off in [jump, 0, 0, back, 0] {
                (run.seconds, run.km) = (run.seconds + 3, run.km + 0.009)
                try run.read(off: off)
            }
            try run.run(toKm: 3, every: 3)
            return run
        }
        let (wrong, right) = (try run(jump: 0.2, back: -0.01), try run(jump: 0, back: 0))
        #expect(wrong.paces == right.paces)
        #expect(wrong.record.splits.count == 3)
        for (one, other) in zip(wrong.record.splits, right.record.splits) {
            #expect(abs(one.seconds - other.seconds) < 0.01)
        }
    }

    @Test func g5TheLastPieceHasItsLength() throws {
        var run = try InventedRun(.easy(km: 5.4, most: nil, unit: .miles))
        try run.run(toKm: 5.4, every: 4)
        try run.tell(.end)
        let splits = run.record.splits
        #expect(splits.count == 4 && splits.prefix(3).allSatisfy { $0.km == 1.609344 })
        #expect((splits[3].km / 1.609344 * 100).rounded() == 36)
    }

    @Test func g6ARunGoesOnFromAnyLineOfItsLog() throws {
        var run = try InventedRun(.repeats(3, hard: 30, easy: 40, coolDown: 60, most: 9))
        try run.run(630, every: 3)
        try run.tell(.pause)
        run.paused += 20
        try run.tell(.resume)
        try run.run(70, speed: 0.004)
        try run.tell(.skip)
        try run.run(50)
        try run.tell(.oneMore)
        try run.run(300)
        try run.tell(.end)
        #expect(run.record.parts.map(\.result).contains(.added))

        let data = try Data(contentsOf: run.log.url)
        let ends = data.indices.filter { data[$0] == UInt8(ascii: "\n") }
        #expect(ends.count == run.states.count + 1)
        let cut = run.log.url.deletingLastPathComponent().appending(path: "cut.jsonl")
        for (index, state) in run.states.enumerated() {
            let end = ends[index + 1]
            // After the line, and in the middle of the next one.
            for extra in [1, 21] where end + extra <= data.count {
                try data.prefix(end + extra).write(to: cut)
                #expect(try RunLog(reading: cut).history.state == state)
            }
        }

        // The app is gone for 8 seconds in the second repeat, with half a line in the log.
        let line = try #require(run.states.firstIndex { $0.results.count == 3 && $0.last.seconds > 675 })
        try data.prefix(ends[line + 1] + 21).write(to: cut)
        var after = run
        after.log = try RunLog(reading: cut)
        after.follower = after.log.history.follower
        (after.seconds, after.km) = (after.follower.here.seconds + 8, after.follower.here.km + 0.024)
        try after.run(400)
        try after.tell(.end)
        let record = try RunLog(reading: cut).history.record
        #expect(record.parts.map(\.seconds) == [600, 30, 40, 30, 40, 30, 40, 60])
        #expect(record.end == .done && record.km == after.km)
    }

    @Test func g7AHighHeartRateIsSaidAtMostEveryTwoMinutes() throws {
        var run = try InventedRun(.easy(km: 5, most: 6))
        try run.run(60)
        try run.run(300, heartRate: 154)
        try run.run(120, heartRate: nil)
        #expect(run.heard == [.easeOff, .easeOff, .easeOff])
        // The first reading over the limit is the one at 61 seconds.
        #expect(run.cues.map(\.seconds) == [91, 211, 331])
        #expect(run.follower.now.heartRate == nil)

        // The same without a plan, on a day that has to stay easy. Not once something feels wrong.
        for (most, times) in [(145, 3), (nil, 0)] {
            let script = RunScript(title: "Run", unit: .km, mostKm: 6, maxHeartRate: most, parts: [])
            var own = try InventedRun(script)
            try own.run(60)
            try own.run(300, heartRate: 154)
            #expect(own.heard == Array(repeating: .easeOff, count: times))
            try own.tell(.feelsWrong)
            try own.run(300, heartRate: 154)
            #expect(own.heard.count == times)
        }
    }

    @Test func g8PartsByTimeDoNotDrift() throws {
        var run = try InventedRun(.repeats(6, hard: 120, easy: 120))
        try run.run(600 + 6 * 240 + 600 + 5, every: 3.7)
        let parts = run.record.parts
        #expect(parts.count == 14 && parts[1...12].allSatisfy { abs($0.seconds - 120) < 1e-6 })
        #expect(abs(parts[13].to.seconds - 2640) < 1e-6)
        let last = try #require(run.cues.last)
        #expect(last.cue == .thatsTheRun && last.seconds - 2640 < 3.7)
        #expect(
            run.heard == Array(repeating: [.getReady, .go, .easeOff], count: 6).flatMap(\.self) + [
                .thatsTheRun
            ])
    }

    @Test func g9AGapGivesOneCue() throws {
        var run = try InventedRun(.repeats(3, hard: 30, easy: 60))
        try run.run(615)
        run.cues = []
        try run.run(100, every: 100)
        #expect(run.heard == [.go] && run.follower.now.part?.number == 2)
        #expect(run.record.parts[1...2].map(\.seconds) == [30, 60])
        #expect(run.record.parts[1...2].allSatisfy { $0.result == .done })
    }

    @Test func g10ASkippedRepeatKeepsItsRecovery() throws {
        var run = try InventedRun(.repeats(6, hard: 120, easy: 120))
        try run.run(600 + 3 * 240 + 30)
        #expect(run.follower.now.part?.number == 4)
        try run.tell(.skip)
        #expect(run.follower.now.part?.role == .recovery && run.follower.now.part?.number == 4)
        try run.run(120)
        #expect(run.follower.now.part?.role == .hard && run.follower.now.part?.number == 5)
        #expect(run.record.parts[7].result == .skipped && run.record.parts[7].seconds == 30)
    }

    @Test func g11OneMoreHasToFitTodaysLimit() throws {
        // At 3 m/s: 600 + 3 × 240 + 600 seconds are 5.76 km, and one more with its recovery is 0.72 km.
        for (most, fits) in [(6.49, true), (6.28, false)] {
            var run = try InventedRun(.repeats(3, hard: 120, easy: 120, most: most))
            try run.run(600 + 2 * 240 + 30)
            #expect(run.follower.now.canAddOneMore == fits)
            try run.run(90 + 120 + 40)
            #expect(run.follower.now.part?.role == .coolDown && run.follower.now.canAddOneMore == fits)
            try run.tell(.oneMore)
            try run.run(800)
            try run.tell(.end)
            let added = run.record.parts.filter { $0.result == .added }
            #expect(added.map(\.part.role) == (fits ? [.recovery, .hard] : []))
            let km = try #require(run.record.km)
            #expect(km <= most || !fits)
        }
        var early = try InventedRun(.repeats(3, hard: 120, easy: 120, most: 20))
        try early.run(700)
        #expect(!early.follower.now.canAddOneMore)
        var unknown = try InventedRun(.repeats(3, hard: 120, easy: 120, most: nil))
        try unknown.run(600 + 2 * 240 + 30)
        #expect(!unknown.follower.now.canAddOneMore)
    }

    /// Unknown isn't zero: the distance shown would leave room for more.
    @Test func oneMoreNeedsADistance() throws {
        for measured in [0.0, 300] {
            var run = try InventedRun(.repeats(3, hard: 120, easy: 120, most: 20))
            try run.run(measured)
            try run.run(600 + 2 * 240 + 30 - measured, isMeasured: false)
            #expect(!run.follower.now.canAddOneMore)
            try run.run(5)
            #expect(run.follower.now.canAddOneMore)
        }
    }

    /// Two failed writes in a row, and then the file is back.
    @Test func noLineIsMissingAfterFailedWrites() throws {
        var run = try InventedRun(.repeats(3, hard: 30, easy: 40))
        try run.run(590)
        let (url, files) = (run.log.url, FileManager.default)
        func allow(file: Int, folder: Int) throws {
            try files.setAttributes(
                [.posixPermissions: folder], ofItemAtPath: url.deletingLastPathComponent().path)
            try files.setAttributes([.posixPermissions: file], ofItemAtPath: url.path)
        }
        try allow(file: 0, folder: 0o500)
        for _ in 1...20 {
            run.seconds += 1
            let mark = RunMark(seconds: run.seconds, km: run.seconds * 0.003)
            _ = run.follower.take(.reading(.init(seconds: run.seconds, distance: mark)))
            try? run.log.add(run.follower.takeSteps(), at: InventedRun.start + run.seconds)
        }
        try allow(file: 0o600, folder: 0o700)
        run.km = run.seconds * 0.003
        try run.run(15)
        #expect(try RunLog(reading: url).history.state == run.log.history.state)
    }

    @Test func g12NothingIsCuedOnceSomethingFeelsWrong() throws {
        var run = try InventedRun(.repeats(6, hard: 120, easy: 120, most: 6))
        try run.run(600 + 240 + 30)
        run.cues = []
        try run.tell(.feelsWrong)
        try run.run(1500)
        try run.tell(.skip)
        try run.tell(.oneMore)
        try run.tell(.end)
        #expect(run.heard.isEmpty)
        let record = try RunLog(reading: run.log.url).history.record
        #expect(record.end == .feltWrong && record.parts.map(\.result) == [.done, .done, .done, .short])
        #expect(record.km == run.km)
    }

    /// What an emergency does on the watch. Nobody answers "Keep it?" then.
    @Test func aRunThatAnEmergencyEndsIsKept() throws {
        var run = try InventedRun(.easy(km: 5, most: 6))
        try run.run(20)
        try run.tell(.feelsWrong)
        try run.tell(.end)
        let history = try RunLog(reading: run.log.url).history
        #expect(!history.asksToKeep && history.record.end == .feltWrong)
    }

    @Test func g13APickFromTheVersionBeforeOpens() throws {
        let saved = """
            {"kind": "run_quality", "title": "Quality run", "minutes": 32, "isLight": false, "maxHeartRate": 150,
             "run": {"km": 4.3, "effort": 6, "noHills": false, "blocks": [
               {"repeats": 1, "steps": [{"kind": "easy", "length": {"seconds": {"_0": 600}}}]},
               {"repeats": 2, "steps": [{"kind": "hard", "length": {"seconds": {"_0": 30}}},
                                        {"kind": "easy", "length": {"seconds": {"_0": 90}}}]},
               {"repeats": 1, "steps": [{"kind": "easy", "length": {"km": {"_0": 1.5}}}]}]}}
            """
        let workout = try JSONDecoder().decode(Workout.self, from: Data(saved.utf8))
        let script = try #require(RunScript(workout, unit: .km))
        #expect(script.parts.map(\.role) == [.warmUp, .hard, .recovery, .hard, .recovery, .coolDown])
        #expect(script.parts.map(\.maxHeartRate) == [150, nil, 150, nil, 150, 150])
        #expect(script.mostKm == nil && script.parts[3].number == 2 && script.parts[3].of == 2)
        // On a treadmill: 1.5 km at 32 minutes for 4.3 km.
        #expect(RunScript(workout, unit: .km, isIndoor: true)?.parts.last?.length == .seconds(670))
    }
}
