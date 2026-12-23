import SwiftUI

/// S1. The question waits on disk, because the run may outlast the app.
struct StartRunView: View {
    @Environment(ProbeModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("s1.waitingForTaps") private var isWaiting = false
    @State private var tapped: Date?
    @State private var delay: Double?
    @State private var result: Verdict?

    var body: some View {
        List {
            if isWaiting {
                Todo("How many taps in Workout before the clock ran? A countdown isn't a tap.")
                ForEach(0..<4) { taps in
                    BigButton(taps == 3 ? "3 or more" : "\(taps)") { answer(taps) }
                }
                BigButton("It never opened") {
                    result = .no("Workout didn't open")
                    model.record("S1", "Workout did not open, no error given")
                    isWaiting = false
                }
            } else {
                Todo("Tap Start. Count your taps in Workout until the clock runs.")
                BigButton("Start") { await start() }
            }
            result
        }
        .navigationTitle("S1 Start")
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, let tapped, delay == nil { delay = Date().timeIntervalSince(tapped) }
        }
    }

    private func start() async {
        result = nil
        delay = nil
        let id = UUID()
        IssuedPlans.add(id)
        model.connection.sendStarted(id)
        tapped = Date()
        isWaiting = true
        do {
            try await openInWorkoutApp(TestRuns.session, id: id)
        } catch {
            isWaiting = false
            result = .no(plainWords(error))
            model.record("S1", "Workout did not open: \(plainWords(error))")
        }
    }

    private func answer(_ taps: Int) {
        let total = taps == 3 ? "4 or more" : "\(taps + 1)"
        result = .number("\(total) taps in all")
        let wait =
            delay.map { ", Workout showed after \($0.formatted(.number.precision(.fractionLength(1)))) s" }
            ?? ""
        model.record("S1", "opened, \(total) taps in all, counting ours\(wait)")
        isWaiting = false
    }
}
