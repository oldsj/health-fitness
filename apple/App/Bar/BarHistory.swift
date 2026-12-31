#if DEBUG
    import Design
    import SwiftUI

    struct BarHistory: View {
        let set: BarSet
        let earlier: [BarSet]
        @State private var selected: Int?
        @State private var enlarged = true
        @Environment(\.dynamicTypeSize) private var type
        @Environment(\.horizontalSizeClass) private var width

        private var sets: [BarSet] {
            [set] + earlier.filter { $0.exercise == set.exercise && $0.shape == set.shape }.prefix(2)
        }

        var body: some View {
            let columns = sets
            let bounds = BarScale(
                paths: columns.flatMap { $0.reps.map(\.path) }, floorStart: set.shape == .clean)
            let rows = columns.map(\.reps.count).max() ?? 0
            return BarPage { size in
                Text(set.exercise).font(.largeTitle.weight(.heavy)).fontWidth(.expanded)
                let height = min(340, max(164, size.height - 500))
                let columnWidth = max(
                    (min(760, size.width - 40) - 2) / CGFloat(columns.count),
                    type.isAccessibilitySize ? 230 : 88)
                ScrollView(.horizontal) {
                    Grid(horizontalSpacing: 0, verticalSpacing: 5) {
                        GridRow {
                            ForEach(columns.indices, id: \.self) { index in
                                let item = columns[index]
                                VStack(spacing: 4) {
                                    Text(index == 0 ? "This set" : "Earlier").font(.footnote)
                                    Text(item.date).font(.headline)
                                    Text(item.weight ?? "").font(.subheadline)
                                    Text("Rough").font(.footnote).foregroundStyle(.quietText)
                                    let indices = selected.map { [$0] } ?? Array(item.reps.indices)
                                    BarPath(
                                        paths: item.reps.map(\.path), indices: indices,
                                        bounds: bounds, enlarged: enlarged, miniature: true
                                    )
                                    .frame(height: height).padding(.horizontal, 5)
                                    .accessibilityHidden(true)
                                }
                                .frame(width: columnWidth)
                                .overlay(alignment: .leading) { if index > 0 { Divider() } }
                            }
                        }
                        GridRow {
                            SpeedTitle(set: set).frame(maxWidth: .infinity, alignment: .leading)
                                .gridCellColumns(columns.count)
                        }
                        ForEach(0..<rows, id: \.self) { rep in
                            Divider().gridCellUnsizedAxes(.horizontal)
                            GridRow {
                                ForEach(columns.indices, id: \.self) { index in
                                    let item = columns[index]
                                    if item.reps.indices.contains(rep) {
                                        speed(item, rep).frame(width: columnWidth)
                                    } else {
                                        Text("—").accessibilityLabel("No rep")
                                    }
                                }
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                BarLine {
                    GroupButton(text: "All reps", active: selected == nil) { selected = nil }
                } trailing: {
                    ScaleButton(enlarged: $enlarged)
                }
                Text("Demo · All sets use the same scale. All numbers are made up.")
                    .font(.footnote).foregroundStyle(.quietText)
            }
            .navigationTitle("Earlier sets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .rough(set)
        }

        private func speed(_ item: BarSet, _ rep: Int) -> some View {
            let layout =
                width == .regular && !type.isAccessibilitySize
                ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 2))
            return Button {
                selected = rep
            } label: {
                layout {
                    HStack(spacing: 4) {
                        BarKey(rep)
                        Text("Rep \(rep + 1)").font(.footnote).foregroundStyle(.quietText)
                    }
                    Text(item.speed(rep)).font(.headline).monospacedDigit()
                }
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(.quietFill.opacity(selected == rep ? 1 : 0), in: .rect(cornerRadius: 10))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.date), \(item.weight ?? ""), rough. \(item.words(rep))")
            .accessibilityHint("Show rep \(rep + 1) in all sets.")
            .accessibilityAddTraits(selected == rep ? .isSelected : [])
        }
    }
#endif
