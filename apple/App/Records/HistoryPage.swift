#if DEBUG
    import AppLogic
    import Core
    import Design
    import SwiftUI

    struct HistoryPage: View {
        @State private var history = RecordHistory()
        @State private var selection: RecordKey?
        @State private var showingAll = false
        @State private var editor: DemoResult?
        @Environment(\.horizontalSizeClass) private var width
        @Environment(\.dynamicTypeSize) private var size

        private var wide: Bool { width == .regular && !size.isAccessibilitySize }

        var body: some View {
            let cards = history.cards
            let selected = cards.first { $0.key == selection }
            NavigationStack {
                HStack(alignment: .top, spacing: 0) {
                    progress(cards, active: wide ? (selected ?? cards.first)?.key : nil)
                    if wide, let card = selected ?? cards.first {
                        Divider()
                        detail(card)
                    }
                }
                .background(.paper)
                .navigationBarTitleDisplayMode(.inline)
                // The same selection drives a push on the closed phone and the second column
                // when open. A fold doesn't dismiss a result sheet or discard a chosen card.
                .navigationDestination(
                    isPresented: Binding(
                        get: { !wide && selected != nil },
                        set: { if !$0 && !wide { selection = nil } }
                    )
                ) {
                    if let selected { detail(selected) }
                }
            }
            .sheet(item: $editor) { result in
                ResultEditor(result: result, editing: history.results.contains { $0.id == result.id }) {
                    updated in
                    history.save(updated)
                    if wide || selection != nil { selection = updated.key }
                    if !history.cards.prefix(5).contains(where: { $0.key == updated.key }) {
                        showingAll = true
                    }
                }
            }
            .foregroundStyle(.mainText)
        }

        private func detail(_ card: ProgressCard) -> some View {
            RecordDetail(card: card, history: $history, editor: $editor)
                .id(card.key)
                .frame(maxWidth: .infinity)
                .background(.paper)
        }

        private func progress(_ cards: [ProgressCard], active: RecordKey?) -> some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        ScreenTitle("Progress")
                        Spacer(minLength: 4)
                        Button {
                            editor = DemoResult(
                                id: UUID().uuidString, event: .five, day: RecordHistory.today,
                                milli: 0, method: .handTimed)
                        } label: {
                            Label("Add a result", systemImage: "plus").font(.headline)
                        }
                        .buttonStyle(TextButton())
                    }
                    .padding(.bottom, 8)
                    ForEach(cards.prefix(showingAll ? cards.count : 5)) { card in
                        Button {
                            selection = card.key
                        } label: {
                            ProgressRow(card: card, active: active == card.key)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active == card.key ? .isSelected : [])
                        Divider()
                    }
                    Button {
                        showingAll.toggle()
                    } label: {
                        HStack {
                            Text(showingAll ? "Show fewer" : "All")
                            Image(systemName: showingAll ? "chevron.up" : "chevron.down").imageScale(.small)
                        }.font(.headline)
                    }
                    .buttonStyle(TextButton(fullWidth: true))
                    Text("Past workouts").sectionHeading().padding(.top, 10).padding(.bottom, 6)
                    ForEach(history.workouts.prefix(6)) { row in
                        NavigationLink {
                            RecordSummary(
                                row: row, line: history.line(for: row),
                                status: cards.first { $0.key == row.key }?.status[row.id]
                            ) { history.answer(row, $0) }
                        } label: {
                            HStack(spacing: 12) {
                                DayBadge(kind: row.event.isLift ? .lift : .hardRun)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.workout).font(.headline)
                                    Text(row.day.text()).font(.subheadline).foregroundStyle(.quietText)
                                }
                                Spacer(minLength: 4)
                                Text(row.total).monospacedDigit()
                                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(
                                    .quietText)
                            }
                            .frame(minHeight: 56)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private struct ProgressRow: View {
        let card: ProgressCard
        let active: Bool
        @Environment(\.dynamicTypeSize) private var size

        private var layout: AnyLayout {
            size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 5))
        }

        var body: some View {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    layout {
                        Text(card.key.title).font(.headline)
                        if !size.isAccessibilitySize { Spacer(minLength: 0) }
                        if let best = card.best {
                            Text("Best").font(.subheadline).foregroundStyle(.quietText)
                            Text(best.value).font(.headline).monospacedDigit()
                        }
                    }
                    if let lately = card.lately {
                        line("Lately", lately)
                    }
                    if let next = card.next {
                        line("Next", next)
                    }
                }
                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.quietText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 52)
            .padding(.vertical, 9)
            .padding(.horizontal, 10)
            .background(.quietFill.opacity(active ? 1 : 0), in: .rect(cornerRadius: 14))
            .padding(.horizontal, -10)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }

        private func line(_ name: String, _ value: String) -> some View {
            layout {
                Text(name).foregroundStyle(.quietText)
                if !size.isAccessibilitySize { Spacer(minLength: 4) }
                Text(value)
            }.font(.subheadline)
        }
    }

    extension DemoResult {
        fileprivate var workout: String { event.isLift ? event.rawValue : "\(event.rawValue) run" }
        fileprivate var total: String { event.isLift ? counted(sets, "set") : value }
    }

    /// Each workout in the sample log contains just one exercise or one measured distance.
    private struct RecordSummary: View {
        let row: DemoResult
        let line: RecordLine?
        let status: RunResult.Status?
        let answer: (Bool) -> Void
        @Environment(AppModel.self) private var model
        @Environment(\.dismiss) private var dismiss
        @State private var saveRecord = true
        @State private var checkIn: Known.Spot?

        @ViewBuilder private var record: some View {
            if let spot = model.known.spots.first(where: {
                $0.status.needsCheckIn || $0.status.state == .stop
            }) {
                Button {
                    checkIn = spot
                } label: {
                    if spot.status.state == .stop {
                        Label(spot.status.result(runs: model.runs), systemImage: "hand.raised.fill")
                            .foregroundStyle(.stop)
                    } else {
                        Label("How is your \(spot.name)?", systemImage: spot.status.state.symbol)
                    }
                }
                .font(.headline)
                .buttonStyle(TextButton(fullWidth: true, minHeight: 52))
            } else if case .asks(let old) = status {
                MeasurementCheck(row: row, old: old) {
                    answer($0)
                    dismiss()
                }
            } else if let line {
                VStack(alignment: .leading, spacing: 6) {
                    Text(line.text(for: row)).font(.headline)
                    if row.answer == nil, line.kind == .newBest || line.kind == .bestInAYear {
                        Toggle("Save as a record", isOn: $saveRecord).tint(.green).frame(minHeight: 52)
                        Button("Done") {
                            // An ordinary best already counts. Only a deliberate opt-out
                            // changes that. Never turn it into a verified watch time.
                            if !saveRecord { answer(false) }
                            dismiss()
                        }
                        .buttonStyle(.main)
                    }
                }
            } else if row.answer == false {
                Text("Not a record").foregroundStyle(.quietText)
            }
        }

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            ScreenTitle(row.event.isLift ? "Lift" : "Run")
                            Text(row.event.isLift ? "\(row.workout) · \(row.total)" : row.workout)
                                .font(.title3.weight(.semibold))
                        }
                        Spacer(minLength: 0)
                        PieceView(
                            DayPiece(
                                Weekday(rawValue: row.day.weekday)!, row.event.isLift ? .lift : .hardRun,
                                state: .done)
                        )
                        .frame(width: 76).accessibilityHidden(true)
                    }
                    Divider()
                    if row.event.isLift {
                        Text("Your sets").sectionHeading()
                        SetRow(
                            name: row.event.rawValue,
                            lines: ["\(row.sets) × \(row.reps) at \(number(row.milli)) kg"],
                            blocks: Array(
                                repeating: SetBlock(label: "\(row.reps)", done: true), count: row.sets))
                    } else if let effort = row.effort {
                        let secondsPerKm = Double(row.milli) / effort.meters
                        LabeledContent("Elapsed time", value: row.value)
                        LabeledContent("Pace per km", value: clock(Int(secondsPerKm.rounded())))
                        Divider()
                    }
                    Text(row.source).font(.subheadline).foregroundStyle(.quietText)
                    record
                }
                .frame(maxWidth: 520, alignment: .leading).padding(22)
            }
            .frame(maxWidth: .infinity)
            .background(.paper)
            .navigationTitle(row.day.text())
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $checkIn) { spot in
                CheckInScreen(spot: spot, asks: spot.asks(model.known, now: .now))
            }
        }
    }
#endif
