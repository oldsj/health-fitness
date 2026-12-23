import SwiftUI

struct WakeUpsView: View {
    @Environment(ProbeModel.self) private var model
    @State private var saved: Verdict?

    var body: some View {
        let log = model.wakeUps.log
        List {
            Todo("Leave the app closed for a day, but don't swipe it away. Then read the number.")
            Verdict.number("\(model.wakeUps.total) wake-ups in \(howLong(since: log.since))")
            ForEach(WakeUps.kinds, id: \.name) { kind in
                LabeledContent(kind.name, value: "\(log.counts[kind.name] ?? 0)")
            }
            LabeledContent("Last one", value: log.last.map { "\(howLong(since: $0)) ago" } ?? "None yet")
            if let problem = model.wakeUps.problem { Verdict.no(problem) }
            BigButton("Keep this answer") {
                let counts = WakeUps.kinds.map { "\($0.name) \(log.counts[$0.name] ?? 0)" }
                model.record("Wake-ups", "\(counts.joined(separator: ", ")) in \(howLong(since: log.since))")
                saved = .yes("Kept")
            }
            BigButton("Save a test workout") {
                do {
                    try await model.health.saveTestWorkout()
                    saved = .yes("Saved. It should wake the app on the other device")
                } catch {
                    saved = .no(plainWords(error))
                }
            }
            saved
            BigButton("Start counting again") { model.wakeUps.reset() }
        }
        .navigationTitle("Wake-ups")
    }
}
