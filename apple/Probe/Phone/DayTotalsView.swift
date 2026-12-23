import ProbeLogic
import SwiftUI

/// Do Health's own day totals agree with its samples?
struct DayTotalsView: View {
    @Environment(ProbeModel.self) private var model
    @State private var result: Verdict?

    var body: some View {
        List {
            Todo("Compares steps and distance for the last 7 days, added up in two ways.")
            BigButton("Compare") { await compare() }
            result
        }
        .navigationTitle("Day totals")
    }

    private func compare() async {
        do {
            let verdicts = try await model.health.dayTotals().map(\.verdict).filter { $0 != .empty }
            let match = verdicts.count { $0 == .match }
            let missing = verdicts.count { $0 == .missing }
            let text = "\(match) of \(verdicts.count) totals match, \(missing) are missing"
            if verdicts.isEmpty {
                result = .no("No data found. Check Health permissions")
            } else {
                result = match == verdicts.count ? .yes(text) : .no(text)
            }
            model.record("Day totals", verdicts.isEmpty ? "no data found" : text)
        } catch {
            result = .no(plainWords(error))
        }
    }
}
