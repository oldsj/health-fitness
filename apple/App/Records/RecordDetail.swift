import AppLogic
import Charts
import Core
import Design
import Store
import SwiftUI

struct RecordDetail: View {
    let card: RecordCard
    @Binding var editor: ResultEntry?
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    ScreenTitle(card.isJump ? card.jumpName : card.title)
                    let sore = model.known.spots.first { $0.id == card.pausedBy }
                    Text(card.sentence(pausedBy: sore?.name)).font(.headline)
                }
                if let (row, old) = card.question {
                    MeasurementCheck(card: card, row: row, old: old) { answer(row, $0) }
                }
                if card.points.count >= 3 {
                    RecordChart(card: card, points: card.points)
                }
                if !card.repBests.isEmpty {
                    repBests
                } else if let best = card.best {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Best").sectionHeading()
                        Spacer()
                        Text(card.value(best)).font(.title2.bold()).monospacedDigit()
                    }
                    Text("\(best.day.longText()) · \(card.source(best))").foregroundStyle(.quietText)
                        .padding(.top, -10)
                }
                results
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func answer(_ row: RecordRow, _ isRecord: Bool?) {
        if let about = row.about { model.answer(about, isRecord: isRecord) }
    }

    private func delete(_ row: RecordRow) {
        guard let id = RecordID(row.id) else { return }
        model.changeRecords { try $0.delete(SavedResult.self, id) }
    }

    private var repBests: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Rep bests").sectionHeading().padding(.bottom, 6)
            ForEach(card.repBests, id: \.reps) { item in
                let best = item.bestInYear ?? item.best
                let layout =
                    size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    Text(counted(item.reps, "rep")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(card.text(best.weight)).bold().frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: size.isAccessibilitySize ? .leading : .trailing, spacing: 1) {
                        Text(best.day.shortText())
                        Text(RecordRow.Origin(best.origin).label)
                            .font(.caption).foregroundStyle(.quietText)
                    }
                }
                .monospacedDigit().frame(minHeight: 52)
                .accessibilityElement(children: .combine)
                Divider()
            }
            Text("A set of 5 also counts for 3 and 1.").font(.footnote).foregroundStyle(.quietText)
                .padding(.top, 8)
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Results").sectionHeading().padding(.vertical, 6)
            ForEach(card.rows.reversed()) { row in
                if row.id != card.question?.row.id {
                    let layout =
                        size.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(spacing: 6))
                    layout {
                        VStack(alignment: .leading, spacing: 4) {
                            let detail = card.detail(row)
                            Text(card.value(row) + (detail.isEmpty ? "" : " · \(detail)")).font(.headline)
                            Text("\(row.day.shortText()) · \(card.source(row))").foregroundStyle(.quietText)
                            if let estimate = card.estimates[row.id] {
                                Text("Estimated max \(card.label(estimate.value)) \(card.unit.rawValue)")
                                    .foregroundStyle(.quietText)
                            }
                            if let note = row.note { Text(note) }
                        }.font(.subheadline)
                        if !size.isAccessibilitySize { Spacer(minLength: 0) }
                        if row.origin == .typed {
                            if let entry = ResultEntry(row, model) { Button("Edit") { editor = entry } }
                            Button("Delete") { delete(row) }
                        } else if row.answer == false {
                            Button("Undo") { answer(row, nil) }
                        } else if case .asks = card.status[row.id] {
                            Button("It’s right") { answer(row, true) }
                        } else if card.status[row.id] == nil || card.status[row.id] == .counts {
                            Button("Not a record") { answer(row, false) }
                        }
                    }
                    .font(.subheadline.weight(.semibold)).buttonStyle(TextButton()).padding(.vertical, 6)
                    Divider()
                }
            }
        }
    }
}

/// Only counted results enter the line. A lift point is an estimate and always names its set.
private struct RecordChart: View {
    let card: RecordCard
    let points: [RecordRow]
    @State private var selected: Date?

    private var shown: RecordRow {
        guard let selected else { return points.last! }
        return points.min {
            abs($0.day.date.timeIntervalSince(selected)) < abs($1.day.date.timeIntervalSince(selected))
        }!
    }

    private var title: String {
        if card.isLift { return "Estimated max" }
        return card.isJump ? card.jumpMeasure : "Time"
    }

    private var domain: ClosedRange<Double> {
        let values = points.map(card.height)
        let low = values.min()!
        let high = values.max()!
        let margin = max(1, (high - low) * 0.16)
        return (low - margin)...(high + margin)
    }

    var body: some View {
        let current = shown
        let color =
            card.isJump
            ? SurfaceStyle.quietText : (card.isLift ? PieceKind.lift : .easyRun).chartMark
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.quietText)
            Text(card.reading(current)).font(.title3.bold()).monospacedDigit()
            Text("\(current.day.shortText()) · \(card.source(current))").font(.subheadline)
                .foregroundStyle(.quietText)
            Chart(points) { row in
                LineMark(x: .value("Date", row.day.date), y: .value(title, card.height(row)))
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                PointMark(x: .value("Date", row.day.date), y: .value(title, card.height(row)))
                    .symbol {
                        Circle().fill(current.id == row.id ? SurfaceStyle.mainText : color)
                            .stroke(.paper, lineWidth: 2)
                            .frame(width: current.id == row.id ? 13 : 10)
                    }
                    .accessibilityLabel("\(row.day.text()), \(card.source(row))")
                    .accessibilityValue(card.reading(row))
            }
            .chartYScale(domain: domain)
            .chartXSelection(value: $selected)
            .chartXScale(range: .plotDimension(padding: 8))
            .chartXAxis {
                AxisMarks(values: [points[0].day.date, points[points.count - 1].day.date]) { tick in
                    AxisValueLabel(anchor: tick.index == 0 ? .topLeading : .topTrailing) {
                        if let date = tick.as(Date.self) {
                            Text(LocalDate(date).shortText()).foregroundStyle(.quietText)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { tick in
                    AxisGridLine()
                    AxisValueLabel {
                        if let value = tick.as(Double.self) {
                            Text(card.label(value)).foregroundStyle(.quietText)
                        }
                    }
                }
            }
            .frame(height: 116)
            .padding(.top, 4)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }
}
