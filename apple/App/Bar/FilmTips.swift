import Design
import SwiftUI

/// How to film a set so that it can be measured. What each tip is worth is in docs/measuring.md.
struct FilmTips: View {
    enum Reason: Identifiable {
        /// Before the first recording.
        case first
        case asked
        var id: Self { self }
    }

    let reason: Reason
    let done: () -> Void
    @State private var page = 0

    private static let tips: [(title: String, text: String)] = [
        (
            "From the side, 3 meters away",
            "Stand the phone upright at hip height, facing the flat side of the plate. Use a full-size plate, 45 cm across: the app measures everything by it, and a smaller one makes every number too high."
        ),
        (
            "One plain background",
            "Put a wall behind the plate, or close the garage door. A black plate that moves from daylight to shade gets lost. Turn the lights on too."
        ),
        (
            "The plate in view all the time",
            "Leave room for the whole lift, and let nobody walk past. Hold the bar still for a second before the first rep, and film until it is back. Then tap Stop."
        ),
    ]

    private var isLast: Bool { page == Self.tips.count - 1 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TabView(selection: $page) {
                    ForEach(Self.tips.indices, id: \.self) { index in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                TipPicture(page: index).aspectRatio(1.35, contentMode: .fit)
                                    .frame(maxWidth: 440).frame(maxWidth: .infinity)
                                Text(Self.tips[index].title).font(.title.bold())
                                    .accessibilityAddTraits(.isHeader)
                                Text(Self.tips[index].text).font(.title3)
                            }
                            .padding(.horizontal, 22).padding(.bottom, 44)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .tag(index)
                    }
                }
                .tabViewStyle(.page)
                .indexViewStyle(.page(backgroundDisplayMode: .always))
                Button(isLast ? (reason == .first ? "Film the set" : "Done") : "Next") {
                    if isLast { done() } else { withAnimation { page += 1 } }
                }
                .buttonStyle(.main).padding(.horizontal, 22).padding(.bottom, 12)
            }
            .foregroundStyle(.mainText)
            .background(.paper)
            .navigationTitle("How to film a set").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(reason == .first ? "Skip" : "Close", action: done)
                }
            }
        }
    }
}

/// Drawn, in a space of 270 by 200.
private struct TipPicture: View {
    let page: Int

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 270, size.height / 200)
            context.translateBy(x: (size.width - 270 * scale) / 2, y: (size.height - 200 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            switch page {
            case 0: side(&context)
            case 1: background(&context)
            default: view(&context)
            }
        }
        .accessibilityHidden(true)
    }

    private func plate(
        _ context: inout GraphicsContext, _ x: Double, _ y: Double, _ r: Double, _ color: Color
    ) {
        func disc(_ r: Double, _ color: Color) {
            context.fill(
                Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(color))
        }
        disc(r, color)
        disc(r * 0.34, Color(white: 0.8))
        disc(r * 0.14, Color(white: 0.2))
    }

    private func line(
        _ context: inout GraphicsContext, _ points: [(Double, Double)], width: Double = 2, dash: [Double] = []
    ) {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        context.stroke(
            path, with: .style(SurfaceStyle.quietText),
            style: StrokeStyle(
                lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash.map { CGFloat($0) }))
    }

    private func phone(_ context: inout GraphicsContext, _ rect: CGRect) {
        context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .style(.mainText))
    }

    /// From behind the lifter: the bar lies across, and the phone looks along it at the flat side of the plate.
    private func side(_ context: inout GraphicsContext) {
        line(&context, [(10, 168), (260, 168)])
        line(&context, [(40, 138), (128, 138)], width: 5)
        for x in [48.0, 112.0] {
            context.fill(
                Path(roundedRect: CGRect(x: x, y: 108, width: 9, height: 60), cornerRadius: 3),
                with: .color(PieceKind.lift.color))
        }
        phone(&context, CGRect(x: 234, y: 84, width: 7, height: 34))
        line(&context, [(237, 120), (226, 168)])
        line(&context, [(237, 120), (248, 168)])
        line(&context, [(230, 100), (128, 62)], width: 1.5, dash: [5, 5])
        line(&context, [(230, 100), (128, 166)], width: 1.5, dash: [5, 5])
        line(&context, [(124, 184), (236, 184)], width: 1.5)
        line(&context, [(129, 180), (124, 184), (129, 188)], width: 1.5)
        line(&context, [(231, 180), (236, 184), (231, 188)], width: 1.5)
        context.draw(Text("3 m").font(.system(size: 13, weight: .bold)), at: CGPoint(x: 180, y: 194))
    }

    /// The same black plate before a half-open door, and before a wall.
    private func background(_ context: inout GraphicsContext) {
        for (x, isGood) in [(8.0, false), (142.0, true)] {
            let frame = CGRect(x: x, y: 14, width: 120, height: 140)
            var inside = context
            inside.clip(to: Path(roundedRect: frame, cornerRadius: 12))
            inside.fill(Path(frame), with: .color(isGood ? Color(white: 0.72) : Color(white: 0.16)))
            if !isGood {
                inside.fill(
                    Path(CGRect(x: x, y: 14, width: 120, height: 72)),
                    with: .color(Color(red: 1, green: 0.97, blue: 0.84)))
            }
            plate(&inside, x + 60, 88, 34, Color(white: 0.1))
            context.draw(
                Text(Image(systemName: isGood ? "checkmark.circle.fill" : "xmark.circle.fill"))
                    .font(.system(size: 24, weight: .bold)), at: CGPoint(x: x + 60, y: 176))
        }
    }

    /// The phone's picture with the whole lift in it.
    private func view(_ context: inout GraphicsContext) {
        let frame = CGRect(x: 84, y: 4, width: 102, height: 188)
        context.stroke(
            Path(roundedRect: frame, cornerRadius: 14), with: .style(.mainText), lineWidth: 5)
        line(&context, [(96, 176), (174, 176)])
        context.opacity = 0.35
        plate(&context, 135, 52, 24, PieceKind.lift.color)
        context.opacity = 1
        line(&context, [(135, 126), (135, 54)], width: 3)
        line(&context, [(129, 62), (135, 54), (141, 62)], width: 3)
        plate(&context, 135, 150, 24, PieceKind.lift.color)
    }
}
