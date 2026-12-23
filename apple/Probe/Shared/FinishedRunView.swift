import SwiftUI

/// S2. The same screen on both devices.
struct FinishedRunView: View {
    @Environment(ProbeModel.self) private var model
    @State private var run: HealthReader.FinishedRun?
    @State private var message: String?

    var body: some View {
        List {
            Todo("End the test session in the Workout app and save it. Then tap Check.")
            BigButton("Check") { await check() }
            if let message { Verdict.no(message) }
            if let run {
                switch run.plan {
                case .ours: Verdict.yes("The plan came back")
                case .unknown: Verdict.yes("A plan came back, but not one of ours")
                case .none: Verdict.no("The run has no plan")
                case .error(let text): Verdict.no("The plan can't be read. \(text)")
                }
                Verdict.number("\(run.stepsFound) of \(run.stepsPlanned) timed steps found")
                LabeledContent("Run ended", value: "\(howLong(since: run.ended)) ago")
                LabeledContent("Activities", value: "\(run.activities)")
                LabeledContent("With heart rate", value: "\(run.activitiesWithHeartRate)")
                LabeledContent("Segments", value: "\(run.segments)")
                LabeledContent("Laps", value: "\(run.laps)")
                LabeledContent("Markers", value: "\(run.markers)")
                if !run.segmentLabels.isEmpty {
                    Text("Segment labels: \(run.segmentLabels.joined(separator: ", "))").font(.footnote)
                }
            }
        }
        .navigationTitle("S2 After the run")
    }

    private func check() async {
        do {
            run = try await model.health.finishedRun(started: IssuedPlans.all)
            message = run == nil ? "No run in the last day. Wait a minute, then check again" : nil
        } catch {
            run = nil
            message = plainWords(error)
        }
        guard let run else {
            model.record("S2", message ?? "no run found")
            return
        }
        let plan =
            switch run.plan {
            case .ours: "plan ID came back"
            case .unknown: "a plan came back with an unknown ID"
            case .none: "no plan on the run"
            case .error(let text): "plan could not be read: \(text)"
            }
        model.record(
            "S2",
            "\(plan); \(run.stepsFound) of \(run.stepsPlanned) timed steps; \(run.activities) activities, "
                + "\(run.activitiesWithHeartRate) with heart rate; \(run.segments) segments, \(run.laps) laps, "
                + "\(run.markers) markers; labels: \(run.segmentLabels.joined(separator: " "))")
    }
}
