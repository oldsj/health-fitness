import AppLogic
import Core
import Design
import Store
import SwiftUI

/// What there is to lift, so that every weight on screen can be loaded.
struct GymEditor: View {
    @State var gym: Gym
    /// By unit, so that trying the other one loses nothing.
    @State private var gyms: [WeightUnit: Gym] = [:]
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Unit", selection: unit) {
                        ForEach([WeightUnit.kg, .lb], id: \.self) { Text($0.name).tag($0) }
                    }
                    LabeledContent("The bar") {
                        HStack(spacing: 12) {
                            NumberField(
                                label: "The bar", prompt: "0",
                                milli: Binding {
                                    gym.bar
                                } set: {
                                    gym.bar = $0 ?? 0
                                })
                            Text(gym.unit.rawValue).foregroundStyle(.quietText)
                        }
                    }
                } footer: {
                    Text(
                        "The usual ones are filled in. Check them against your gym. Lifts you've done keep their unit."
                    )
                }
                if model.phoneLift != nil {
                    PlateInventory(gym: $gym)
                } else {
                    PlateRows(plates: $gym.plates, unit: gym.unit)
                }
                Section("Dumbbells") {
                    NavigationLink {
                        WeightList(title: "Dumbbells", unit: gym.unit, weights: $gym.dumbbells)
                    } label: {
                        LabeledContent("Weight of one", value: gym.dumbbells.range(gym.unit))
                    }
                }
            }
            .navigationTitle("Your gym")
            .closesKeyboard()
            .sheetButtons {
                model.save { writer in
                    try writer.saveGym(gym, model.lifting.gym, on: model.known.today)
                    // Setup asked for the unit too, and there is only one answer.
                    if var week = try WeekSettings(writer.reader), week.weightUnit != .init(gym.unit) {
                        week.weightUnit = .init(gym.unit)
                        // It says nothing about what is still a guess in the week.
                        try writer.save(week)
                    }
                }
            }
        }
    }

    private var unit: Binding<WeightUnit> {
        Binding {
            gym.unit
        } set: { unit in
            gyms[gym.unit] = gym
            gym = gyms[unit] ?? gym.changed(to: unit)
        }
    }
}

extension WeekSettings.WeightUnit {
    init(_ unit: Core::WeightUnit) { self = unit == .kg ? .kg : .lb }
}

extension WeightUnit {
    init(_ unit: WeekSettings.WeightUnit) { self = unit == .kg ? .kg : .lb }
}

/// How many pairs there are of each plate.
private struct PlateRows: View {
    @Binding var plates: [Gym.Plate]
    let unit: WeightUnit
    @State private var other: Int?

    private var sizes: [Int] {
        Set(Gym.plateSizes(unit) + plates.map(\.weight)).sorted(by: >)
    }

    var body: some View {
        Section {
            ForEach(sizes, id: \.self) { size in
                Stepper(value: pairs(size), in: 0...20) {
                    LabeledContent("\(number(size)) \(unit.rawValue)", value: "\(pairs(size).wrappedValue)")
                        .monospacedDigit()
                }
            }
            LabeledContent("Another size") {
                HStack(spacing: 12) {
                    NumberField(label: "Another size", milli: $other)
                    Button("Add") {
                        if let other, other > 0 { pairs(other).wrappedValue = 1 }
                        other = nil
                    }
                    .disabled(other ?? 0 == 0)
                }
            }
        } header: {
            Text("Pairs of plates")
        }
    }

    private func pairs(_ size: Int) -> Binding<Int> {
        Binding {
            plates.first { $0.weight == size }?.pairs ?? 0
        } set: { count in
            if let index = plates.firstIndex(where: { $0.weight == size }) {
                plates[index].pairs = count
            } else {
                plates.append(.init(size, pairs: count))
            }
        }
    }
}

extension [Int] {
    /// "5 to 100 kg"
    func range(_ unit: WeightUnit) -> String {
        guard let first = self.min(), let last = self.max() else { return "None" }
        return first == last
            ? "\(number(first)) \(unit.rawValue)" : "\(number(first)) to \(number(last)) \(unit.rawValue)"
    }
}

/// Weights that come one by one: dumbbells, the pins of a machine, or how much it can help.
struct WeightList: View {
    let title: String
    let unit: WeightUnit
    @Binding var weights: [Int]
    @State private var from: Int?
    @State private var to: Int?
    @State private var by: Int?
    @State private var one: Int?

    var body: some View {
        Form {
            Section {
                field("From", $from)
                field("To", $to)
                field("In steps of", $by)
                Button("Use these") {
                    if let from, let to, let by { weights = Gym.weights(from: from, to: to, by: by) }
                }
                .disabled(from ?? 0 == 0 || by ?? 0 == 0 || to ?? 0 < from ?? 0)
            } footer: {
                Text("This takes the place of the list below.")
            }
            Section("\(weights.count) weights") {
                LabeledContent("One more") {
                    HStack(spacing: 12) {
                        NumberField(label: "One more", milli: $one)
                        Button("Add") {
                            if let one, one > 0 { weights = Set(weights + [one]).sorted() }
                            one = nil
                        }
                        .disabled(one ?? 0 == 0)
                    }
                }
                ForEach(weights, id: \.self) { Text("\(number($0)) \(unit.rawValue)").monospacedDigit() }
                    .onDelete { weights.remove(atOffsets: $0) }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .closesKeyboard()
        .onAppear {
            guard from == nil, let first = weights.first, let last = weights.last else { return }
            (from, to) = (first, last)
            by = weights.count > 1 ? weights[1] - weights[0] : nil
        }
    }

    private func field(_ name: String, _ value: Binding<Int?>) -> some View {
        LabeledContent(name) {
            HStack(spacing: 12) {
                NumberField(label: name, milli: value)
                Text(unit.rawValue).foregroundStyle(.quietText)
            }
        }
    }
}
