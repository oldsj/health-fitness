#if DEBUG
    import Charts
    import Core
    import Design
    import SwiftUI

    struct RecordDetail: View {
        let card: ProgressCard
        @Binding var history: RecordHistory
        @Binding var editor: DemoResult?
        @Environment(\.dynamicTypeSize) private var size

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        ScreenTitle(card.key.event == .jump ? card.key.event.rawValue : card.key.title)
                        Text(card.sentence).font(.headline)
                    }
                    if let row = card.question, case .asks(let old) = card.status[row.id] {
                        MeasurementCheck(row: row, old: old) { history.answer(row, $0) }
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
                            Text(best.value).font(.title2.bold()).monospacedDigit()
                        }
                        Text("\(best.day.longText()) · \(best.source)").foregroundStyle(.quietText).padding(
                            .top, -10)
                    }
                    results
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
            }
            .navigationBarTitleDisplayMode(.inline)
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
                        Text(best.weight.text).bold().frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: size.isAccessibilitySize ? .leading : .trailing, spacing: 1) {
                            Text(best.day.shortText())
                            Text(best.origin == .logged ? "From your watch" : "Added by hand")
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
                    if row.id != card.question?.id {
                        let layout =
                            size.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                            : AnyLayout(HStackLayout(spacing: 6))
                        layout {
                            VStack(alignment: .leading, spacing: 4) {
                                let detail = card.detail(row)
                                Text(row.value + (detail.isEmpty ? "" : " · \(detail)")).font(.headline)
                                Text("\(row.day.shortText()) · \(row.source)").foregroundStyle(.quietText)
                                if let estimate = card.estimates[row.id] {
                                    Text("Estimated max \(card.label(estimate)) kg").foregroundStyle(
                                        .quietText)
                                }
                                if !row.note.isEmpty { Text(row.note) }
                            }.font(.subheadline)
                            if !size.isAccessibilitySize { Spacer(minLength: 0) }
                            if row.typed {
                                Button("Edit") { editor = row }
                                Button("Delete") {
                                    history.results.removeAll { $0.id == row.id }
                                }
                            } else if row.answer == false {
                                Button("Undo") { history.answer(row, nil) }
                            } else if card.status[row.id] == nil || card.status[row.id] == .counts {
                                Button("Not a record") { history.answer(row, false) }
                            }
                        }
                        .font(.subheadline.weight(.semibold)).buttonStyle(TextButton()).padding(.vertical, 6)
                        Divider()
                    }
                }
            }
        }
    }

    struct MeasurementCheck: View {
        let row: DemoResult
        let old: Int?
        let answer: (Bool) -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text("Was it measured right?").font(.headline)
                if let old {
                    Text(
                        "\(row.value) from your watch, \((old - row.milli) / 1000) s faster. A track or a steep downhill can fool the watch."
                    )
                } else {
                    Text("Your watch didn’t say if this run was outdoors.")
                }
                HStack(spacing: 16) {
                    Button("It’s right") { answer(true) }
                    Spacer(minLength: 0)
                    Button("Not a record") { answer(false) }
                }
                .font(.headline).buttonStyle(TextButton())
            }
            .font(.subheadline)
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            .background(.quietFill, in: .rect(cornerRadius: 16))
        }
    }

    /// Only counted results enter the line. A lift point is an estimate and always names its set.
    private struct RecordChart: View {
        let card: ProgressCard
        let points: [DemoResult]
        @State private var selected: Date?

        private var shown: DemoResult {
            guard let selected else { return points.last! }
            return points.min {
                abs($0.day.date.timeIntervalSince(selected)) < abs($1.day.date.timeIntervalSince(selected))
            }!
        }

        private var title: String {
            if card.key.event.isLift { return "Estimated max" }
            return card.key.event == .jump ? "Distance" : "Time"
        }

        private var domain: ClosedRange<Double> {
            let values = points.map(card.value)
            let low = values.min()!
            let high = values.max()!
            let margin = max(1, (high - low) * 0.16)
            return (low - margin)...(high + margin)
        }

        var body: some View {
            let current = shown
            let color =
                card.key.event == .jump
                ? SurfaceStyle.quietText : (card.key.event.isLift ? PieceKind.lift : .easyRun).chartMark
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.quietText)
                Text(card.reading(current)).font(.title3.bold()).monospacedDigit()
                Text("\(current.day.shortText()) · \(current.source)").font(.subheadline).foregroundStyle(
                    .quietText)
                Chart(points) { row in
                    LineMark(x: .value("Date", row.day.date), y: .value(title, card.value(row)))
                        .foregroundStyle(color)
                        .accessibilityHidden(true)
                    PointMark(x: .value("Date", row.day.date), y: .value(title, card.value(row)))
                        .symbol {
                            Circle().fill(current.id == row.id ? SurfaceStyle.mainText : color)
                                .stroke(.paper, lineWidth: 2)
                                .frame(width: current.id == row.id ? 13 : 10)
                        }
                        .accessibilityLabel("\(row.day.text()), \(row.source)")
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
#endif
