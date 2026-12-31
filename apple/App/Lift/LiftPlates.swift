import AppLogic
import Core
import Design
import SwiftUI

struct LiftPlates: View {
    let weight: Weight
    let exercise: LiftExercise
    let gym: Gym
    var small = false

    var body: some View {
        if exercise.equipment == .barbell {
            if let side = gym.platesOnSide(for: weight, exerciseID: exercise.id) {
                if side.isEmpty {
                    Text("Bar only").font(.callout).foregroundStyle(.quietText)
                } else {
                    let plates = side.map { plate in
                        PlateStamp(
                            number(plate.weight),
                            size: Weight(milli: plate.weight, unit: weight.unit).value(in: .kg) / 25,
                            paint: plate.color?.paint)
                    }
                    ViewThatFits(in: .horizontal) {
                        if !small { rack(plates, .full) }
                        rack(plates, .small)
                        Text(side.map { number($0.weight) }.joined(separator: " + ") + " each side")
                            .font(.headline).monospacedDigit()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        "Each side, "
                            + side.map { plate in
                                [
                                    plate.color?.rawValue, number(plate.weight), weight.unit.rawValue,
                                    plate.kind?.rawValue,
                                ]
                                .compactMap(\.self).joined(separator: " ")
                            }.joined(separator: ", "))
                }
            } else {
                Text("No matching plates").font(.callout).foregroundStyle(.quietText)
            }
        }
    }

    private func rack(_ plates: [PlateStamp], _ style: PlateRack.Style) -> some View {
        HStack(spacing: 12) {
            PlateRack(plates, style: style)
            Text("Each side").font(.subheadline).foregroundStyle(.quietText)
        }.fixedSize()
    }
}

extension Gym.Plate.Color {
    var paint: PlateStamp.Paint? { .init(rawValue: rawValue) }
}

struct PlateInventory: View {
    @Binding var gym: Gym
    @Environment(AppModel.self) private var model
    @State private var editing: Item?

    private struct Item: Identifiable {
        let id: Int
        let plate: Gym.Plate
    }

    private var kinds: [Gym.Plate.Kind] { gym.plateOrder ?? Gym.Plate.Kind.allCases }

    var body: some View {
        Section {
            NavigationLink("Start from a set") { PlateSets(gym: $gym) }
            ForEach(gym.plates.indices, id: \.self) { index in
                let plate = gym.plates[index]
                Button {
                    editing = Item(id: index, plate: plate)
                } label: {
                    PlateLine(plate: plate, unit: gym.unit)
                }
            }
            .onMove { gym.plates.move(fromOffsets: $0, toOffset: $1) }
            Button("Add plates", systemImage: "plus") {
                editing = Item(id: gym.plates.count, plate: Gym.Plate(0, pairs: 1))
            }
        } header: {
            Text("Plates")
        } footer: {
            Text(
                "Set pairs to zero to leave a plate out. Drag plates of the same weight and kind into the order you prefer."
            )
        }
        .sheet(item: $editing) { item in
            PlateEditor(plate: item.plate, unit: gym.unit) { plate in
                if gym.plates.indices.contains(item.id) {
                    gym.plates[item.id] = plate
                } else {
                    gym.plates.append(plate)
                }
            }
        }

        Section {
            ForEach(kinds.indices, id: \.self) { index in
                let name = kinds[index].rawValue.capitalizedFirst
                HStack {
                    Text("\(index + 1). \(name)")
                    Spacer()
                    move(index, -1, name)
                    move(index, 1, name)
                }
            }
            if let next = model.phoneLift?.flow.planned, let weight = next.set.weight,
                weight.unit == gym.unit, next.exercise.plan.exercise.equipment == .barbell
            {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(next.exercise.plan.name) · \(weight.text)").font(.headline)
                    LiftPlates(weight: weight, exercise: next.exercise.plan.exercise, gym: gym, small: true)
                }
            }
        } header: {
            Text("Loading order")
        } footer: {
            Text(
                "Use the fewest plates. When two loads fit, prefer the kinds higher on this list, then heavier plates. For the same weight and kind, colors come before black, white or gray."
            )
        }
    }

    private func move(_ index: Int, _ step: Int, _ name: String) -> some View {
        Button {
            var order = kinds
            order.swapAt(index, index + step)
            gym.plateOrder = order
        } label: {
            Image(systemName: step < 0 ? "chevron.up" : "chevron.down")
                .frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .disabled(!kinds.indices.contains(index + step))
        .accessibilityLabel("Use \(name.lowercased()) plates \(step < 0 ? "earlier" : "later")")
    }
}

private struct PlateLine: View {
    let plate: Gym.Plate
    let unit: WeightUnit

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(plate.color?.paint?.face ?? .clear)
                .overlay { Circle().strokeBorder(.secondary) }.frame(width: 30, height: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                let kind = plate.kind.map { " · " + $0.rawValue.capitalizedFirst } ?? ""
                Text("\(number(plate.weight)) \(unit.rawValue)\(kind)").font(.headline)
                Text(
                    counted(plate.pairs, "pair") + " · "
                        + (plate.color?.rawValue.capitalizedFirst ?? "No color")
                )
                .font(.subheadline).foregroundStyle(.quietText)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct PlateEditor: View {
    @State var plate: Gym.Plate
    let unit: WeightUnit
    let save: (Gym.Plate) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Weight in \(unit.rawValue)") {
                        NumberField(
                            label: "Weight",
                            milli: Binding {
                                plate.weight > 0 ? plate.weight : nil
                            } set: {
                                plate.weight = $0 ?? 0
                            })
                    }
                    Stepper(counted(plate.pairs, "pair"), value: $plate.pairs, in: 0...max(20, plate.pairs))
                    Picker("Kind", selection: $plate.kind) {
                        Text("Not set").tag(Gym.Plate.Kind?.none)
                        ForEach(Gym.Plate.Kind.allCases, id: \.self) {
                            Text($0.rawValue.capitalizedFirst).tag(Optional($0))
                        }
                    }
                } footer: {
                    Text("Set pairs to zero to leave these plates out.")
                }
                Section("Color") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))], spacing: 8) {
                        ForEach(Gym.Plate.Color.allCases, id: \.self) { color in
                            Button {
                                plate.color = color
                            } label: {
                                VStack {
                                    Circle().fill(color.paint?.face ?? .gray).frame(width: 32, height: 32)
                                        .overlay { Circle().strokeBorder(.secondary) }
                                        .overlay {
                                            if plate.color == color {
                                                Image(systemName: "checkmark").bold()
                                                    .foregroundStyle(color.paint?.ink ?? .white)
                                            }
                                        }
                                    Text(color.rawValue.capitalizedFirst).font(.subheadline)
                                }
                                .frame(maxWidth: .infinity, minHeight: 64).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(color.rawValue)
                            .accessibilityAddTraits(plate.color == color ? .isSelected : [])
                        }
                    }
                    Button("No color") { plate.color = nil }.frame(minHeight: 44)
                        .accessibilityAddTraits(plate.color == nil ? .isSelected : [])
                }
            }
            .onChange(of: plate.weight) { plate.diameter = nil }
            .onChange(of: plate.kind) { plate.diameter = nil }
            .navigationTitle("Plate")
            .navigationBarTitleDisplayMode(.inline)
            .closesKeyboard()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        save(plate)
                        dismiss()
                    }.disabled(plate.weight <= 0)
                }
            }
        }
    }
}

private struct PlateSets: View {
    @Binding var gym: Gym
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(PlateSet.all.filter { $0.unit == gym.unit }) { set in
                Section(set.name) {
                    ForEach(set.plates, id: \.self) { PlateLine(plate: $0, unit: set.unit) }
                    Button("Add this set") {
                        gym.add(set)
                        dismiss()
                    }.frame(minHeight: 44)
                }
            }
        }
        .navigationTitle("Start from a set")
        .navigationBarTitleDisplayMode(.inline)
    }
}
