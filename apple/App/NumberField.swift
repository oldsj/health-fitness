import Core
import Design
import SwiftUI

/// A number with a comma or a point, in thousandths. It counts while it is typed, so that Save works with the
/// keyboard still open.
struct NumberField: View {
    let label: String
    var prompt = "None"
    @Binding var milli: Int?
    @State private var text = ""
    @FocusState private var isFocused: Bool

    /// Nobody lifts more, and it keeps sums small.
    private static let most = 1_000.0

    var body: some View {
        TextField(label, text: $text, prompt: Text(prompt))
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .focused($isFocused)
            .accessibilityLabel(label)
            .onChange(of: text) { if isFocused { milli = Self.read(text) } }
            .onChange(of: milli, initial: true) {
                if !isFocused || Self.read(text) != milli { text = milli.map(number) ?? "" }
            }
            .onChange(of: isFocused) { if !isFocused { text = milli.map(number) ?? "" } }
    }

    private static func read(_ text: String) -> Int? {
        guard let value = Double(text.replacing(",", with: ".")), (0...most).contains(value) else {
            return nil
        }
        return Int((value * 1_000).rounded())
    }
}

extension View {
    /// The number keys have no key that closes them.
    func closesKeyboard() -> some View {
        scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(
                            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
    }
}

/// Asks for a weight. For an exercise with the body, first whether weight is added or taken away.
struct WeightRows: View {
    let equipment: LiftEquipment
    let unit: WeightUnit
    @Binding var weight: Weight?
    var prompt = "Not known yet"
    /// The weights that the gym has. Without them any weight is fine.
    var loads: LoadableWeights?
    /// "Weight added" or "With help" alone isn't a weight yet.
    var needsNumber = false
    @State private var kind = Kind.body

    enum Kind { case body, added, help }

    var body: some View {
        Group {
            if equipment == .added {
                Picker("Weight", selection: $kind) {
                    Text("Body weight").tag(Kind.body)
                    Text("Weight added").tag(Kind.added)
                    Text("With help").tag(Kind.help)
                }
                .onChange(of: kind) { old, new in
                    if new != Self.kind(weight) || new == .body { change(to: new) }
                }
            }
            if equipment != .added || kind != .body {
                LabeledContent {
                    HStack(spacing: 12) {
                        NumberField(label: name, prompt: prompt, milli: amount)
                        Text(unit.rawValue).foregroundStyle(.quietText)
                    }
                } label: {
                    Text(name)
                }
                if let loads, let weight, !loads.values.isEmpty {
                    // More help is less weight, and + makes the number on screen bigger.
                    let isHelp = weight.milli < 0
                    Stepper(
                        "One step", onIncrement: step(from: weight, up: !isHelp, loads),
                        onDecrement: step(from: weight, up: isHelp, loads))
                }
            }
        }
        // A choice without its number yet stays as it is when the row comes back on screen.
        .onAppear { if weight != nil { kind = Self.kind(weight) } }
    }

    private var name: String {
        kind == .help && equipment == .added
            ? "Help" : equipment == .dumbbells ? "Weight in each hand" : "Weight"
    }

    private static func kind(_ weight: Weight?) -> Kind {
        guard let milli = weight?.milli, milli != 0 else { return .body }
        return milli > 0 ? .added : .help
    }

    private func change(to kind: Kind) {
        switch kind {
        case .body: weight = Weight(milli: 0, unit: unit)
        case .added: weight = weight.map { Weight(milli: abs($0.milli), unit: $0.unit) }
        case .help: weight = weight.map { Weight(milli: -abs($0.milli), unit: $0.unit) }
        }
        if needsNumber, kind != .body, weight?.milli == 0 { weight = nil }
    }

    private var amount: Binding<Int?> {
        Binding {
            weight.flatMap { equipment == .added && $0.milli == 0 ? nil : abs($0.milli) }
        } set: { milli in
            let sign = equipment == .added && kind == .help ? -1 : 1
            weight = milli.map { Weight(milli: sign * $0, unit: unit) }
        }
    }

    private func step(from weight: Weight, up: Bool, _ loads: LoadableWeights) -> (() -> Void)? {
        let next =
            up
            ? loads.values.first { weight.isLighter(than: Weight(milli: $0, unit: loads.unit)) }
            : loads.values.last { Weight(milli: $0, unit: loads.unit).isLighter(than: weight) }
        return next.map { next in { self.weight = Weight(milli: next, unit: loads.unit) } }
    }
}
