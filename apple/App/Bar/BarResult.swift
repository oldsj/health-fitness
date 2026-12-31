#if DEBUG
    import Design
    import SwiftUI

    struct BarResult<Heading: View, Footer: View>: View {
        let set: BarSet
        let earlier: [BarSet]
        @ViewBuilder let heading: () -> Heading
        @ViewBuilder let footer: () -> Footer
        @Environment(\.horizontalSizeClass) private var width
        @Environment(\.dynamicTypeSize) private var type
        @Environment(\.accessibilityReduceMotion) private var reduce
        @State private var selected: Int?
        @State private var playing: Date?
        @State private var enlarged = true
        @State private var details = false
        @State private var checking = false
        @State private var side: LifterSide?

        init(
            set: BarSet, earlier: [BarSet], @ViewBuilder heading: @escaping () -> Heading,
            @ViewBuilder footer: @escaping () -> Footer
        ) {
            self.set = set
            self.earlier = earlier
            self.heading = heading
            self.footer = footer
            _selected = State(initialValue: set.shape == .clean ? set.reps.indices.first : nil)
        }

        private var shown: [Int] {
            if let selected { return [selected] }
            let all = Array(set.reps.indices)
            return set.shape == .clean || all.count < 3 ? all : [0, all.count - 1]
        }

        var body: some View {
            BarPage { size in
                heading()
                if let mismatch = set.mismatch { Text(mismatch).font(.subheadline) }
                BarColumns {
                    figure(
                        height: min(
                            width == .regular ? 460 : 425,
                            max(225, size.height - (width == .regular ? 235 : 465))))
                } second: {
                    readings
                }
                .frame(maxHeight: .infinity)
                footer()
            }
            .navigationTitle("Bar path")
            .rough(set)
            .sheet(isPresented: $details) { BarDetails(set: set, selected: selected) }
            .sheet(isPresented: $checking) {
                if let still = set.reading?.still { PlateCheck(set: set, still: still) }
            }
            .onChange(of: reduce) { playing = nil }
            .onDisappear { playing = nil }
        }

        private func figure(height: CGFloat) -> some View {
            let paths = set.reps.map(\.path)
            let bounds = BarScale(paths: paths, floorStart: set.shape == .clean)
            let duration = selected.map { set.reps[$0].duration } ?? 0
            return VStack(spacing: 0) {
                TimelineView(.animation(paused: playing == nil)) { tick in
                    let time = playing.map { max(0, tick.date.timeIntervalSince($0)) }
                    BarPath(
                        paths: paths, indices: shown, bounds: bounds, enlarged: enlarged,
                        elapsed: time.flatMap { $0 < duration ? $0 : nil })
                }
                .frame(height: height)
                .accessibilityElement()
                .accessibilityLabel("Bar path from the side. " + shown.map(set.words).joined(separator: " "))
                .task(id: playing) {
                    guard playing != nil else { return }
                    do {
                        try await Task.sleep(for: .seconds(duration))
                        playing = nil
                    } catch {}
                }
                BarLine {
                    HStack(spacing: 5) {
                        Canvas { context, size in
                            var stroke = Path()
                            stroke.addLines([
                                CGPoint(x: 0, y: 5), CGPoint(x: size.width, y: 0),
                                CGPoint(x: size.width, y: 12), CGPoint(x: 0, y: 7),
                            ])
                            stroke.closeSubpath()
                            context.fill(stroke, with: .color(PieceKind.lift.color))
                            context.stroke(stroke, with: .color(PieceKind.lift.ink), lineWidth: 0.7)
                        }
                        .frame(width: 32, height: 12).accessibilityHidden(true)
                        Text("Thicker is faster").foregroundStyle(.quietText)
                    }
                } trailing: {
                    ScaleButton(enlarged: $enlarged)
                }
                .font(.footnote)
            }
        }

        private var readings: some View {
            VStack(alignment: .leading, spacing: 8) {
                BarLine {
                    SpeedTitle(set: set)
                } trailing: {
                    let all = set.shape == .clean || set.reps.count <= 2
                    GroupButton(text: all ? "All reps" : "First and last", active: selected == nil) {
                        playing = nil
                        selected = nil
                    }
                }
                let count = type.isAccessibilitySize ? 1 : min(3, max(1, set.reps.count))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: count)) {
                    ForEach(set.reps.indices, id: \.self) { index in
                        repButton(index)
                    }
                }
                ForEach(shown, id: \.self) { index in
                    if set.reps[index].interrupted {
                        Text("Rep \(index + 1) · The plate was briefly out of view.").font(.subheadline)
                    }
                }
                VStack(spacing: 0) {
                    Button {
                        details = true
                    } label: {
                        row(set.details, icon: "arrow.up.and.down")
                    }
                    if set.reading?.still != nil {
                        Divider()
                        Button {
                            checking = true
                        } label: {
                            row("Check the plate", icon: "circle.dashed")
                        }
                    }
                    // No set is saved yet, so only an example has earlier ones.
                    if !earlier.isEmpty {
                        Divider()
                        NavigationLink {
                            BarHistory(set: set, earlier: earlier)
                        } label: {
                            row("Earlier sets", icon: "clock.arrow.circlepath")
                        }
                    }
                    Divider()
                    sidePicker
                }
                .padding(.top, 4)
                .buttonStyle(.plain)
            }
        }

        private func row(_ title: String, icon: String) -> some View {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 22)
                Text(title).fontWeight(.semibold)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.quietText)
            }
            .padding(.vertical, 6)
            .frame(minHeight: 49)
            .contentShape(.rect)
        }

        private func repButton(_ index: Int) -> some View {
            let active = selected == index
            return Button {
                selected = index
                playing = reduce ? nil : .now
            } label: {
                VStack(spacing: 3) {
                    HStack(spacing: 4) {
                        if selected == nil && shown.contains(index) {
                            BarKey(index)
                        } else if !reduce {
                            Image(systemName: "play.fill").imageScale(.small)
                                .foregroundStyle(active ? PieceKind.lift.chartMark : .quietText)
                        } else if active {
                            Image(systemName: "checkmark")
                        }
                        Text("Rep \(index + 1)")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(active ? SurfaceStyle.paper : .quietText)
                    Text(set.speed(index)).font(.title.bold()).monospacedDigit()
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 76)
                .foregroundStyle(active ? SurfaceStyle.paper : .mainText)
                .background(active ? SurfaceStyle.mainText : .quietFill, in: .rect(cornerRadius: 15))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(set.words(index))
            .accessibilityHint(reduce ? "Shows this path." : "Plays this rep with its speed.")
            .accessibilityAddTraits(active ? .isSelected : [])
        }

        private enum LifterSide: String {
            case left = "Left"
            case right = "Right"
        }

        private var sidePicker: some View {
            VStack(alignment: .leading, spacing: 4) {
                Menu {
                    Button("Left") { side = .left }
                    Button("Right") { side = .right }
                    Button("Leave out") { side = nil }
                } label: {
                    HStack {
                        Image(systemName: "person").frame(width: 22)
                        Text("Lifter’s side")
                        Spacer()
                        Text(side?.rawValue ?? "Optional").foregroundStyle(.quietText)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .frame(minHeight: 46).contentShape(.rect)
                }
                .accessibilityHint("Choose where you stood in the picture to see toward and away.")
                if let side {
                    ForEach(shown, id: \.self) { index in
                        let rep = set.reps[index]
                        if let point = set.shape == .clean ? rep.path.last : rep.bottom {
                            let distance = point.right * (side == .right ? 100 : -100)
                            let place = set.shape == .clean ? "catch" : "bottom"
                            let amount = abs(distance).formatted(.number.precision(.fractionLength(1)))
                            let direction = distance >= 0 ? "toward you" : "away from you"
                            Text("Rep \(index + 1) at the \(place) · \(amount) cm \(direction)")
                                .font(.subheadline).foregroundStyle(.quietText)
                        }
                    }
                }
            }
        }
    }

    struct SpeedTitle: View {
        let set: BarSet
        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(set.metric).font(.title3.bold())
                Text("m/s").font(.subheadline).foregroundStyle(.quietText)
            }
        }
    }

    struct BarLine<Leading: View, Trailing: View>: View {
        @ViewBuilder let leading: () -> Leading
        @ViewBuilder let trailing: () -> Trailing
        var body: some View {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    leading().fixedSize()
                    Spacer(minLength: 0)
                    trailing().fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    leading()
                    trailing()
                }
            }
        }
    }

    struct GroupButton: View {
        let text: String
        let active: Bool
        let action: () -> Void
        var body: some View {
            Button(action: action) {
                Label(text, systemImage: "square.3.layers.3d")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .foregroundStyle(active ? SurfaceStyle.paper : .mainText)
                    .background(active ? SurfaceStyle.mainText : .quietFill, in: .capsule)
            }
            .buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
        }
    }

    struct ScaleButton: View {
        @Binding var enlarged: Bool
        var body: some View {
            Button {
                enlarged.toggle()
            } label: {
                Label(enlarged ? "Sideways ×4" : "True scale", systemImage: "arrow.left.and.right")
                    .fontWeight(.semibold)
            }
            .buttonStyle(TextButton())
            .accessibilityLabel(enlarged ? "Sideways scale, four times" : "True proportions")
            .accessibilityHint(enlarged ? "Show true proportions." : "Enlarge sideways movement four times.")
        }
    }
#endif
