import AppLogic
import Charts
import Core
import Design
import Store
import SwiftUI

struct RecordDetail: View {
    let card: RecordCard
    @Binding var editor: ResultEntry?
    /// Called before the card gets or loses its pin.
    let onPin: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size
    /// Years of runs are hundreds of rows. The last few are what most people look for.
    @State private var showsAll = false
    private static let most = 20
    /// Said once, right after the pin.
    @State private var pinNote: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    ScreenTitle(card.isJump ? card.jumpName : card.title)
                    let sore = model.known.spots.first { $0.id == card.pausedBy }
                    Text(card.sentence(pausedBy: sore?.name)).font(.headline)
                    pin
                }
                if let (row, old) = card.question {
                    MeasurementCheck(card: card, row: row, old: old) { answer(row, $0) }
                }
                if card.points.count >= 3 {
                    RecordChart(card: card, points: card.points)
                }
                if !card.repBests.isEmpty {
                    repBests
                } else if card.now == nil, let best = card.best {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Best").sectionHeading()
                        Spacer()
                        Text(card.value(best)).font(.title2.bold()).monospacedDigit()
                    }
                    Text("\(best.day.shortText(asOf: card.today)) · \(card.source(best))")
                        .foregroundStyle(.quietText).padding(.top, -10)
                }
                if let about = card.about {
                    Text(about).font(.footnote).foregroundStyle(.quietText)
                }
                results
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var pin: some View {
        let isPinned = model.cardChoice.isPinned(card.key)
        Button {
            onPin()
            model.chooseCards { $0.pin(isPinned ? nil : card.key) }
            pinNote = isPinned ? nil : model.pinNote(card)
        } label: {
            Label(isPinned ? "Unpin" : "Pin to the top", systemImage: isPinned ? "pin.slash" : "pin")
                .font(.headline)
        }
        .buttonStyle(TextButton())
        if let pinNote { Text(pinNote).foregroundStyle(.quietText) }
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
                        Text(best.day.shortText(asOf: card.today))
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
        let rows = card.rows.filter { $0.id != card.question?.row.id }
        return LazyVStack(alignment: .leading, spacing: 0) {
            Text("Results").sectionHeading().padding(.vertical, 6)
            ForEach(rows.suffix(showsAll ? rows.count : Self.most).reversed()) { row in
                VStack(alignment: .leading, spacing: 0) {
                    let layout =
                        size.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(spacing: 6))
                    layout {
                        VStack(alignment: .leading, spacing: 4) {
                            let detail = card.detail(row)
                            Text(card.value(row) + (detail.isEmpty ? "" : " · \(detail)")).font(.headline)
                            Text(
                                [row.day.shortText(asOf: card.today), card.source(row)]
                                    .filter { !$0.isEmpty }.joined(separator: " · ")
                            )
                            .foregroundStyle(.quietText)
                            if let estimate = card.estimates[row.id] {
                                Text("Estimated max \(card.label(estimate.value)) \(card.unit.rawValue)")
                                    .foregroundStyle(.quietText)
                            }
                            if let note = row.note { Text(note) }
                        }.font(.subheadline)
                        if !size.isAccessibilitySize { Spacer(minLength: 0) }
                        if row.origin == .typed {
                            if let entry = ResultEntry(row, model) { Button("Edit") { editor = entry } }
                            DeleteButton(what: "\(card.value(row)) · \(row.day.shortText(asOf: card.today))")
                            {
                                delete(row)
                            }
                        } else {
                            VStack(alignment: size.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                                if row.answer == false {
                                    // To what it was before, or a time that the user called right would be asked
                                    // about again.
                                    Button("Undo") { answer(row, row.answerBefore) }
                                } else if case .asks = card.status[row.id] {
                                    Button("It’s right") { answer(row, true) }
                                } else if row.about == nil {
                                    // Nothing that could be a record.
                                } else if card.status[row.id] == nil || card.status[row.id] == .counts {
                                    Button("Not a record") { answer(row, false) }
                                }
                                if let place = row.place, let about = row.about {
                                    let other = place == .outside ? RunPlace.treadmill : .outside
                                    Button(other == .outside ? "Outside" : "Treadmill") {
                                        model.say(other, of: [about])
                                    }
                                    .accessibilityHint("Says that this run was there")
                                }
                            }
                        }
                    }
                    .font(.subheadline.weight(.semibold)).buttonStyle(TextButton()).padding(.vertical, 6)
                    Divider()
                }
            }
            if rows.count > Self.most {
                Button {
                    showsAll.toggle()
                } label: {
                    HStack {
                        Text(showsAll ? "Show fewer" : "Show all \(rows.count)")
                        Image(systemName: showsAll ? "chevron.up" : "chevron.down").imageScale(.small)
                    }.font(.headline)
                }
                .buttonStyle(TextButton(fullWidth: true))
            }
        }
    }
}

private struct DeleteButton: View {
    /// Names the result in the question.
    let what: String
    let action: () -> Void
    @State private var isAsking = false

    var body: some View {
        Button("Delete") { isAsking = true }
            .confirmationDialog("Delete this result?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Delete it", role: .destructive, action: action)
            } message: {
                Text(what)
            }
    }
}

/// Only counted results enter the line. A lift point is an estimate and always names its set.
private struct RecordChart: View {
    let card: RecordCard
    let points: [RecordRow]
    @State private var selected: Date?

    /// With more, the dots would hide the line. The chosen one always has its dot.
    private var hasDots: Bool { points.count <= 60 }

    private var shown: RecordRow {
        guard let selected else { return points.last! }
        return points.min {
            abs($0.day.date.timeIntervalSince(selected)) < abs($1.day.date.timeIntervalSince(selected))
        }!
    }

    private var title: String {
        if card.isLift { return "Estimated max" }
        if card.isEasyRuns { return "Pace" }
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
            Text("\(current.day.shortText(asOf: card.today)) · \(card.source(current))").font(.subheadline)
                .foregroundStyle(.quietText)
            Chart {
                ForEach(points) { row in
                    LineMark(x: .value("Date", row.day.date), y: .value(title, card.height(row)))
                        .foregroundStyle(color)
                        .accessibilityLabel("\(row.day.longText()), \(card.source(row))")
                        .accessibilityValue(card.reading(row))
                        .accessibilityHidden(hasDots)
                }
                ForEach(hasDots ? points : [current]) { row in
                    PointMark(x: .value("Date", row.day.date), y: .value(title, card.height(row)))
                        .symbol {
                            Circle().fill(current.id == row.id ? SurfaceStyle.mainText : color)
                                .stroke(.paper, lineWidth: 2)
                                .frame(width: current.id == row.id ? 13 : 10)
                        }
                        .accessibilityLabel("\(row.day.longText()), \(card.source(row))")
                        .accessibilityValue(card.reading(row))
                        .accessibilityHidden(!hasDots)
                }
            }
            .chartYScale(domain: domain)
            .chartXSelection(value: $selected)
            .chartXScale(range: .plotDimension(padding: 8))
            .chartXAxis {
                AxisMarks(values: [points[0].day.date, points[points.count - 1].day.date]) { tick in
                    AxisValueLabel(anchor: tick.index == 0 ? .topLeading : .topTrailing) {
                        if let date = tick.as(Date.self) {
                            let day = LocalDate(date)
                            Text(
                                points[0].day.year == points.last!.day.year ? day.shortText() : day.longText()
                            )
                            .foregroundStyle(.quietText)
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
