#if DEBUG
    import Design
    import SwiftUI

    extension View {
        func rough(_ set: BarSet) -> some View {
            modifier(RoughNote(set: set))
        }
    }

    private struct RoughNote: ViewModifier {
        let set: BarSet
        @State private var explaining = false

        func body(content: Content) -> some View {
            content.toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        explaining = true
                    } label: {
                        HStack(spacing: 5) {
                            Text("Rough")
                            Image(systemName: "info.circle")
                        }
                    }
                    .accessibilityLabel("Rough. Why?")
                }
            }
            .sheet(isPresented: $explaining) {
                BarSheet(title: "Why it’s rough") {
                    Text(
                        "The phone follows the center of the plate. A slight tilt can make a straight lift look curved. A blurry frame can change the speed."
                    )
                    Text(
                        set.shape == .clean
                            ? "Peak speed is the fastest moment on the way up."
                            : "Average speed up is the distance up divided by the time it took to lift the bar from the bottom."
                    )
                    Text(
                        "The dashed line runs through the starting point. Tap the sideways scale to switch between four times the width and true proportions."
                    )
                    Text("These are examples. No video has been measured.")
                        .font(.subheadline).foregroundStyle(.quietText)
                }
            }
        }
    }

    private struct BarSheet<Content: View>: View {
        let title: String
        @ViewBuilder let content: () -> Content
        @Environment(\.dismiss) private var dismiss
        @Environment(\.dynamicTypeSize) private var type

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    content()
                    Button("Done") { dismiss() }.buttonStyle(.main)
                }
                .padding(22)
            }
            .presentationDetents(type.isAccessibilitySize ? [.large] : [.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    struct BarDetails: View {
        let set: BarSet
        let selected: Int?
        @Environment(\.dynamicTypeSize) private var type

        private var rows: [String] {
            return set.shape == .clean
                ? ["Pull height", "Catch height", "Drop"] : ["Depth", "Time down", "Time up"]
        }

        private func values(_ rep: BarSet.Rep) -> [String] {
            func cm(_ value: Double) -> String { "\(Int((value * 100).rounded())) cm" }
            func seconds(_ value: Double) -> String {
                value.formatted(.number.precision(.fractionLength(2))) + " s"
            }
            let distance = cm(rep.top - rep.low)
            if set.shape == .clean { return [cm(rep.top), cm(rep.low), distance] }
            guard let first = rep.path.first, let last = rep.path.last, let turn = rep.bottom else {
                return [distance, "—", "—"]
            }
            return [distance, seconds(turn.time - first.time), seconds(last.time - turn.time)]
        }

        var body: some View {
            BarSheet(title: set.details) {
                Text("Rough · Example set").font(.subheadline.bold()).foregroundStyle(.quietText)
                Text(
                    set.shape == .clean
                        ? "Heights run from the floor to the center of the plate. Drop is the distance from the top to the catch."
                        : "Depth is how far the bar traveled down. The way up starts at the bottom.")
                ViewThatFits(in: .horizontal) {
                    table.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(set.reps.indices, id: \.self) { index in
                            Text("Rep \(index + 1)").font(.headline)
                            let numbers = values(set.reps[index])
                            ForEach(rows.indices, id: \.self) { row in
                                LabeledContent(rows[row], value: numbers[row])
                            }
                            Divider()
                        }
                    }
                    .monospacedDigit()
                }
            }
        }

        private var table: some View {
            let numbers = set.reps.map(values)
            return Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    ForEach(set.reps.indices, id: \.self) { index in
                        Text("Rep \(index + 1)").foregroundStyle(.quietText)
                    }
                }
                ForEach(rows.indices, id: \.self) { row in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        Text(rows[row]).gridColumnAlignment(.leading)
                        ForEach(set.reps.indices, id: \.self) { index in
                            Text(numbers[index][row]).fontWeight(selected == index ? .bold : .regular)
                                .accessibilityLabel("Rep \(index + 1), \(rows[row]), \(numbers[index][row])")
                        }
                    }
                }
            }
            .font(.subheadline).monospacedDigit()
        }
    }
#endif
