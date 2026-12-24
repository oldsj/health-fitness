import AppLogic
import Charts
import Core
import Design
import Store
import SwiftUI

/// The four numbers that set how far a run may go today.
struct RunningRows: View {
    let running: Facts.Running
    @Environment(AppModel.self) private var model

    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }

    var body: some View {
        LabeledContent("Last 7 days", value: running.weekKm.map(unit.text) ?? "Not known")
        LabeledContent("Usual week", value: running.usualWeekKm.map(unit.text) ?? "Not known yet")
        LabeledContent("Longest in 30 days", value: running.longestKm.map(unit.text) ?? "Not known")
        LabeledContent(
            "The most to run today",
            value: model.pick.isDone
                ? "Done for today"
                : model.pick.limits.allowsNoRun
                    ? "No run"
                    : unit.limit(
                        km: min(running.capKm, model.pick.limits.maxRunKm ?? .infinity),
                        isGrowing: model.pick.goal != nil))
    }
}

/// How far each of the last weeks went, with what is still planned for this one on top.
struct RunningChart: View {
    private struct Week: Identifiable {
        let start: LocalDate
        let done: Double
        let planned: Double
        var id: LocalDate { start }
    }

    @Environment(AppModel.self) private var model

    private var unit: WeekSettings.DistanceUnit { model.week?.distanceUnit ?? .km }

    private var weeks: [Week] {
        let (known, pick) = (model.known!, model.pick!)
        let runs = known.workouts.filter { $0.body.type == "run" }
        let planned = pick.week.days.filter { $0.day >= known.today }.flatMap { day in
            [day.main, day.second?.workout].compactMap { $0?.run?.km }
        }
        return (0..<6).reversed().map { known.today.weekStart.adding(days: -7 * $0) }
            // A week that isn't known as a whole isn't a week with few runs.
            .filter { start in known.log.from.map { $0 <= start } ?? false }
            .map { start in
                Week(
                    start: start,
                    done: runs.filter { $0.body.day.date.weekStart == start }.reduce(0) {
                        $0 + ($1.body.km ?? 0)
                    },
                    planned: start == known.today.weekStart ? planned.reduce(0, +) : 0)
            }
    }

    var body: some View {
        let weeks = weeks
        if weeks.count >= 3 {
            VStack(alignment: .leading, spacing: 8) {
                Text(
                    unit == .km
                        ? "Kilometers a week. Hatched is still planned."
                        : "Miles a week. Hatched is still planned."
                )
                .font(.subheadline)
                .foregroundStyle(.quietText)
                Chart(weeks) { week in
                    BarMark(
                        x: .value("Week", week.start.text()), y: .value("Done", unit.value(ofKm: week.done)),
                        width: .fixed(24)
                    )
                    .foregroundStyle(.quietText)
                    .accessibilityLabel("Week of \(week.start.text())")
                    .accessibilityValue(unit.text(km: week.done))
                    if week.planned > 0 {
                        BarMark(
                            x: .value("Week", week.start.text()),
                            y: .value("Planned", unit.value(ofKm: week.planned)), width: .fixed(24)
                        )
                        .foregroundStyle(ImagePaint(image: hatch, scale: 1))
                        .accessibilityLabel("Still planned this week")
                        .accessibilityValue(unit.text(km: week.planned))
                    }
                }
                .chartXAxis {
                    AxisMarks { mark in
                        AxisValueLabel {
                            Text(weeks[mark.index].start.shortText()).foregroundStyle(.quietText)
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                        AxisGridLine()
                        AxisValueLabel().foregroundStyle(.quietText)
                    }
                }
                .frame(height: 150)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .padding(.vertical, 8)
        }
    }

    /// Slanted lines that go on from one tile to the next.
    private var hatch: Image {
        Image(size: CGSize(width: 6, height: 6)) { context in
            var lines = Path()
            for x in [-6.0, 0, 6] {
                lines.move(to: CGPoint(x: x, y: 6))
                lines.addLine(to: CGPoint(x: x + 6, y: 0))
            }
            context.stroke(lines, with: .style(.quietText), lineWidth: 2)
        }
    }
}
