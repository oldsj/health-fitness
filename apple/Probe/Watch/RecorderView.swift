#if os(watchOS)
    import RunFollowing
    import RunRecorder
    import SwiftUI

    /// S10, one outing: a loop with our recorder, then the same loop with Apple's Workout app.
    struct RecorderView: View {
        @Environment(ProbeModel.self) private var model
        @State private var result: Verdict?

        private var recorder: Recorder { model.recorder }
        #if DEBUG && targetEnvironment(simulator)
            /// `simctl launch <watch> <app> -timesFaster 5` for a slower one.
            private let timesFaster = Double(UserDefaults.standard.string(forKey: "timesFaster") ?? "") ?? 20
        #endif

        var body: some View {
            List {
                switch recorder.phase {
                case .idle, .failed: before
                case .starting: Todo("Allow everything it asks for")
                case .countdown(let left):
                    Button("\(left)") { recorder.skipCountdown() }.font(.largeTitle.bold())
                case .running: if let now = recorder.now { RunRows(now: now, recorder: recorder) }
                case .askingToKeep(let run):
                    Todo("This run stopped after \(Int(run.activeSeconds)) seconds. Keep it?")
                    BigButton("Keep it") { await recorder.keep() }
                    BigButton("Drop it") { recorder.drop() }
                case .saving: Todo("Saving…")
                case .saved(let run, let isComplete): after(run, isComplete: isComplete)
                }
            }
            .navigationTitle("S10 Our recorder")
        }

        @ViewBuilder private var before: some View {
            Todo("Once around a loop of about 1 km. Wrist down for the cues, and count those you feel.")
            if case .failed(let problem) = recorder.phase {
                Verdict.no(problem == .healthRefused ? "Health said no" : "It didn't start")
            }
            BigButton("Start") {
                RecorderTest.noteBattery()
                await recorder.start(RecorderTest.script)
            }
            BigButton("Compare the runs") { await compare() }
            result
            #if DEBUG && targetEnvironment(simulator)
                BigButton("Replay, \(Int(timesFaster)) times faster") {
                    await recorder.replay(RecorderTest.script, timesFaster: timesFaster)
                }
            #endif
        }

        @ViewBuilder private func after(_ run: RunRecord, isComplete: Bool) -> some View {
            if isComplete {
                Verdict.yes("Saved")
            } else {
                Verdict.no("Not all of it is saved. Open the app again")
            }
            LabeledContent("Parts", value: "\(run.parts.count)")
            if recorder.isWithoutLocation { Verdict.no("Without location") }
            Todo("How many of the five cues did you feel? Leave out the short ticks before the faster parts.")
            ForEach(0..<6) { count in
                BigButton("\(count)") {
                    let gap =
                        recorder.carriedOnAfter.map { ", carried on \(Int($0)) s after the crash" } ?? ""
                    model.record(
                        "S10",
                        "\(count) of 5 cues felt\(gap), battery \(RecorderTest.batteryUsed)% in \(Int(run.endedAt.timeIntervalSince(run.startedAt) / 60)) min"
                    )
                    recorder.done()
                }
            }
        }

        private func compare() async {
            do {
                guard let check = try await model.health.checkRecorder() else {
                    result = .no("No test run in the last 6 hours")
                    return
                }
                result = check.passes ? .yes(check.line) : .no(check.line)
                model.record("S10", check.line)
            } catch {
                result = .no(plainWords(error))
            }
        }
    }

    /// Not the real run screen, only its numbers and all of its buttons.
    private struct RunRows: View {
        let now: RunNow
        let recorder: Recorder

        var body: some View {
            Text(title).font(.title3.bold())
            Text(left).font(.largeTitle.bold().monospacedDigit())
            LabeledContent("Heart rate", value: now.heartRate.map { "\($0)" } ?? "–")
            LabeledContent("Pace", value: (now.partPace ?? now.pace).map { clock(Double($0)) } ?? "–")
            LabeledContent("Distance", value: "\(two(now.km / now.unit.km)) \(now.unit.rawValue)")
            LabeledContent("Time", value: clock(now.seconds))
            if let gap = recorder.carriedOnAfter { Text("Carried on after \(Int(gap)) s") }
            if now.endsByTap { Button("Next") { recorder.next() } }
            if now.isPaused {
                Button("Resume") { recorder.resume() }
            } else {
                Button("Pause") { recorder.pause() }
            }
            if now.canSkip { Button("Skip") { recorder.skip() } }
            if now.canAddOneMore { Button("One more") { recorder.oneMore() } }
            Button("Crash now", role: .destructive) { fatalError("The owner asked for this crash") }
            Button("Something feels wrong") { recorder.somethingFeelsWrong() }
            Button("End", role: .destructive) { recorder.end() }
        }

        private var title: String {
            if now.isPaused { return "Paused" }
            switch now.stage {
            case .following:
                return now.part.map { "\(name($0)) \($0.of > 1 ? "\($0.number) of \($0.of)" : "")" } ?? ""
            case .afterThePlan: return "That's the run"
            case .walkingBack: return "Stop running and walk back"
            case .ended: return "Ended"
            }
        }

        private var left: String {
            switch now.left {
            case .seconds(let seconds): clock(seconds.rounded(.up))
            case .km(let km): two(km / now.unit.km)
            case .tap: "Tap"
            case nil: two(now.km / now.unit.km)
            }
        }

        private func name(_ part: RunScript.Part) -> String {
            switch part.role {
            case .warmUp: "Warm-up"
            case .hard, .quick: "Faster"
            case .recovery, .run: "Easy"
            case .walk: "Walk"
            case .coolDown: "Cool-down"
            }
        }

        private func clock(_ seconds: Double) -> String {
            Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
        }

        private func two(_ number: Double) -> String {
            number.formatted(.number.precision(.fractionLength(2)))
        }
    }
#endif
