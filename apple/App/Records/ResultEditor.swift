#if DEBUG
    import Core
    import Design
    import SwiftUI

    struct ResultEditor: View {
        let editing: Bool
        let save: (DemoResult) -> Void
        @Environment(\.dismiss) private var dismiss
        @State private var item: DemoResult
        @State private var time: String
        @State private var amount: Int?
        @State private var more = false

        init(result: DemoResult, editing: Bool, save: @escaping (DemoResult) -> Void) {
            self.editing = editing
            self.save = save
            _item = State(initialValue: result)
            _time = State(initialValue: result.event.distance != nil && editing ? result.value : "")
            _amount = State(initialValue: result.event.distance == nil && editing ? result.milli : nil)
        }

        /// A time is entered as minutes and seconds, with or without the colon on the keypad.
        private var entered: DemoResult? {
            var result = item
            if let distance = item.event.distance {
                let digits = time.replacing(":", with: "")
                guard (3...6).contains(digits.count), digits.allSatisfy(\.isNumber),
                    time == digits || time == digits.dropLast(2) + ":" + digits.suffix(2),
                    let minutes = Int(digits.dropLast(2)), let seconds = Int(digits.suffix(2)), seconds < 60
                else { return nil }
                result.milli = (minutes * 60 + seconds) * 1000
                guard let run = result.run,
                    RunRecords(efforts: [], typed: [run]).results(
                        distance, treadmill: item.method == .treadmill
                    )
                    .first?.status == .counts
                else { return nil }
            } else {
                guard let amount, amount > 0 else { return nil }
                result.milli = amount
            }
            return result
        }

        var body: some View {
            NavigationStack {
                Page(
                    title: editing ? "Edit result" : "Add a result",
                    note: more ? nil : "The app finds your bests automatically. Adding one here is optional.",
                    button: "Done", isReady: entered != nil
                ) {
                    if let entered {
                        save(entered)
                        dismiss()
                    }
                } content: {
                    Section {
                        Picker("What", selection: $item.event) {
                            ForEach(RecordEvent.allCases, id: \.self) { event in
                                Text(event.rawValue).tag(event)
                            }
                        }
                        .onChange(of: item.event) {
                            time = ""
                            amount = nil
                            item.method = item.event.methods[0]
                            item.race = false
                        }
                        if item.event.distance != nil {
                            LabeledContent("Time") {
                                TextField("Time", text: $time, prompt: Text("Min:sec"))
                                    .multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
                                    .monospacedDigit()
                            }
                        } else {
                            let label = item.event.isLift ? "Weight, kg" : "Distance, cm"
                            LabeledContent(label) {
                                NumberField(label: label, prompt: "Enter a number", milli: $amount)
                            }
                            if item.event.isLift {
                                Stepper(counted(item.reps, "rep"), value: $item.reps, in: 1...999)
                            }
                        }
                        DisclosureGroup("More", isExpanded: $more) {
                            DatePicker(
                                "Day",
                                selection: Binding(get: { item.day.date }, set: { item.day = LocalDate($0) }),
                                in: ...RecordHistory.today.date, displayedComponents: .date)
                            if item.event.distance != nil {
                                Toggle("Race", isOn: $item.race)
                                    .onChange(of: item.race) {
                                        if !item.race && item.method == .race { item.method = .handTimed }
                                    }
                            }
                            if !item.event.isLift {
                                Picker("Measured", selection: $item.method) {
                                    ForEach(item.event.methods, id: \.self) { method in
                                        Text(method == .race ? "Race clock" : method.label).tag(method)
                                    }
                                }
                                .onChange(of: item.method) { if item.method == .race { item.race = true } }
                            }
                            TextField("Note", text: $item.note, axis: .vertical)
                        }
                    } footer: {
                        if item.event.distance != nil, !time.isEmpty, entered == nil {
                            Text("Check the time. Use minutes and seconds, like 24:05.")
                        }
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
    }
#endif
