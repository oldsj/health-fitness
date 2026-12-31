import AppLogic
import Core
import Design
import Store
import SwiftUI

extension View {
    /// Keeps `AppModel.records` as it is saved, for as long as this is on screen.
    func readsRecords() -> some View { modifier(ReadsRecords()) }
}

private struct ReadsRecords: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.task(id: model.recordsChanged) { await model.readRecords() }
    }
}

/// Under the summary of a run or a lift: one line about a best with its switch, or the question about a time that looks
/// too fast. A check-in that is due comes first. Nothing at all for most workouts.
struct RecordNoteView: View {
    /// The run in Health, or the lift.
    let workout: RecordID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The line that the switch belongs to. Off takes the best away, and the switch has to stay to turn it on again.
    @State private var switched: RecordNote?
    @State private var saves = true
    @State private var checkIn: Known.Spot?

    var body: some View {
        if let records = model.records, let note = switched ?? records.note(on: workout) {
            VStack(alignment: .leading, spacing: 6) {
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
                } else if let card = records.card(note.key) {
                    content(note, card)
                } else if note.what == .notARecord {
                    Text("Not a record").foregroundStyle(.quietText)
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .sheet(item: $checkIn) { spot in
                CheckInScreen(spot: spot, asks: spot.asks(model.known, now: .now))
            }
        }
    }

    @ViewBuilder private func content(_ note: RecordNote, _ card: RecordCard) -> some View {
        switch note.what {
        case .notARecord: Text("Not a record").foregroundStyle(.quietText)
        case .asks(let row, let old):
            MeasurementCheck(card: card, row: row, old: old) {
                model.answer(note.about, isRecord: $0)
                dismiss()
            }
        case .line(let line):
            Text(card.text(line)).font(.headline)
            if line.kind == .newBest || line.kind == .bestInAYear {
                // An ordinary best already counts. Only switching it off changes that, and it is saved at once, however
                // the page is left. Leaving it on is no word on whether the watch was right.
                Toggle(
                    "Save as a record",
                    isOn: Binding(
                        get: { saves },
                        set: { isOn in
                            (switched, saves) = (note, isOn)
                            // On is what it was before, which can be "It's right".
                            if !model.answer(note.about, isRecord: isOn ? note.answer : false) {
                                saves.toggle()
                            }
                        })
                )
                .tint(.green).frame(minHeight: 52)
                Button("Done") { dismiss() }.buttonStyle(.main)
            }
        }
    }
}

struct MeasurementCheck: View {
    let card: RecordCard
    let row: RecordRow
    let old: Int?
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Was it measured right?").font(.headline)
            if let old, case .time(let time) = row.value {
                Text(
                    "\(card.value(row)) from your watch, \((old - time) / 1000) s faster. A track or a steep downhill can fool the watch."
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
        .questionBox()
    }
}

/// Years of runs come in at once, and an older app may not have said where they were. That is one question for all of
/// them. No answer is chosen, and until there is one they don't count.
struct PlaceQuestion: View {
    @Environment(AppModel.self) private var model
    /// The answer, for as long as the page is open.
    @State private var said: (place: RunPlace, runs: [RecordID])?

    var body: some View {
        if let said {
            VStack(alignment: .leading, spacing: 0) {
                let runs = counted(said.runs.count, "older run")
                let isOne = said.runs.count == 1
                Text(
                    said.place == .outside
                        ? "\(runs) \(isOne ? "counts" : "count") as outside."
                        : "\(runs) \(isOne ? "is" : "are") in the treadmill lists.")
                Button("Undo") { if model.say(nil, of: said.runs) { self.said = nil } }
                    .font(.headline).buttonStyle(TextButton())
            }
            .questionBox()
        } else if let runs = model.records?.unplaced, !runs.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(
                    runs.count == 1
                        ? "1 older run doesn’t say where it was. Was it outside?"
                        : "\(runs.count) older runs don’t say where they were. Were they outside?"
                )
                .font(.headline)
                Text("They count once you answer. You can change a single run later.")
                HStack(spacing: 16) {
                    Button("Outside") { say(.outside, runs) }
                    Spacer(minLength: 0)
                    Button("Treadmill") { say(.treadmill, runs) }
                }
                .font(.headline).buttonStyle(TextButton())
            }
            .questionBox()
        }
    }

    private func say(_ place: RunPlace, _ runs: [RecordID]) {
        if model.say(place, of: runs) { said = (place, runs) }
    }
}

extension View {
    fileprivate func questionBox() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .font(.subheadline)
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            .background(.quietFill, in: .rect(cornerRadius: 16))
    }
}
