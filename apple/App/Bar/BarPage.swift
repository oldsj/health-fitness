#if DEBUG
    import Design
    import SwiftUI

    struct BarPage<Content: View>: View {
        @ViewBuilder let content: (CGSize) -> Content

        var body: some View {
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        content(proxy.size)
                    }
                    .frame(maxWidth: 980, minHeight: max(0, proxy.size.height - 24))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .foregroundStyle(.mainText)
            .background(.paper)
        }
    }

    struct BarHeading<Line: View>: View {
        let exercise: String
        @ViewBuilder let line: () -> Line
        @Environment(\.dynamicTypeSize) private var type

        var body: some View {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(exercise).font(.largeTitle.weight(.heavy)).fontWidth(.expanded)
                        .accessibilityAddTraits(.isHeader)
                    line().font(.title3.weight(.medium)).foregroundStyle(.quietText)
                }
                Spacer(minLength: 0)
                if !type.isAccessibilitySize {
                    PieceView(DayPiece(.thursday, .lift, state: .done))
                        .frame(width: 68).accessibilityHidden(true)
                }
            }
        }
    }

    /// Which set the video belongs to. One tap changes it.
    struct SetMenu: View {
        let sets: [LoggedBarSet]
        @Binding var chosen: LoggedBarSet?

        private var exercises: [String] {
            sets.map(\.exercise).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        }

        var body: some View {
            Menu {
                ForEach(exercises, id: \.self) { exercise in
                    Picker(exercise, selection: $chosen) {
                        ForEach(sets.filter { $0.exercise == exercise }) { set in
                            Text(exercises.count > 1 ? "\(exercise) · \(set.words)" : set.words).tag(
                                Optional(set))
                        }
                    }
                    .pickerStyle(.inline)
                }
            } label: {
                HStack(spacing: 6) {
                    if let chosen {
                        Text("\(chosen.words)\n\(chosen.day)").multilineTextAlignment(.leading)
                    } else {
                        Text("Choose the set").foregroundStyle(.mainText)
                    }
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Changes which set the video is for.")
        }
    }

    /// Changing layout keeps the same children, including playback and the selected rep.
    struct BarColumns<First: View, Second: View>: View {
        @Environment(\.horizontalSizeClass) private var width
        @ViewBuilder let first: () -> First
        @ViewBuilder let second: () -> Second

        var body: some View {
            let wide = width == .regular
            let layout = wide ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(spacing: 10))
            layout {
                first().frame(maxWidth: .infinity)
                second().frame(maxWidth: wide ? 410 : .infinity)
            }
        }
    }

    struct PlatePicture: View {
        let blocked: Bool

        var body: some View {
            Canvas { context, size in
                let scale = min(size.width / 358, size.height / 243)
                context.translateBy(x: size.width / 2, y: size.height / 2)
                context.scaleBy(x: scale, y: scale)
                let guide = SurfaceStyle.quietText
                for x in [-1.0, 1.0] {
                    for y in [-1.0, 1.0] {
                        var corner = Path()
                        corner.addLines([
                            CGPoint(x: x * 62, y: y * 88), CGPoint(x: x * 88, y: y * 88),
                            CGPoint(x: x * 88, y: y * 62),
                        ])
                        context.stroke(
                            corner, with: .style(guide),
                            style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                    }
                }
                if !blocked {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: 30))
                    path.addCurve(
                        to: CGPoint(x: -18, y: -72), control1: CGPoint(x: 46, y: -27),
                        control2: CGPoint(x: -30, y: -36))
                    path.addCurve(
                        to: CGPoint(x: 19, y: -63), control1: CGPoint(x: -6, y: -101),
                        control2: CGPoint(x: 20, y: -88))
                    context.stroke(path, with: .color(PieceKind.lift.color), lineWidth: 5)
                    var guides = Path(ellipseIn: CGRect(x: -13, y: -95, width: 64, height: 64))
                    guides.move(to: CGPoint(x: 0, y: -72))
                    guides.addLine(to: CGPoint(x: 0, y: 32))
                    context.stroke(
                        guides, with: .style(guide.opacity(0.45)),
                        style: StrokeStyle(lineWidth: 1.4, dash: [4, 5]))
                    context.fill(
                        Path(ellipseIn: CGRect(x: 12, y: -70, width: 14, height: 14)), with: .style(.mainText)
                    )
                    context.fill(
                        Path(CGRect(x: -155, y: 85, width: 310, height: 1.5)),
                        with: .style(guide.opacity(0.3)))
                    context.translateBy(x: 0, y: 32)
                }
                let rings: [(Double, Color)] = [
                    (53, PieceKind.lift.ink), (51, .orange), (49, PieceKind.lift.color),
                    (41, .orange), (40, PieceKind.lift.color), (31, .orange), (29, PieceKind.lift.color),
                    (18, Color(white: 0.3)), (16, Color(white: 0.86)), (11, .gray), (7, Color(white: 0.16)),
                ]
                for (r, color) in rings {
                    context.fill(
                        Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)),
                        with: .color(color))
                }
                if blocked {
                    context.fill(
                        Path(CGRect(x: 1, y: -104, width: 46, height: 208)), with: .color(Color(white: 0.29)))
                    for row in -3...3 {
                        let hole = CGRect(x: 20, y: Double(row * 27 - 6), width: 12, height: 12)
                        context.fill(Path(ellipseIn: hole), with: .color(Color(white: 0.12)))
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }
#endif
