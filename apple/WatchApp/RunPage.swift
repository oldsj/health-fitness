import Core
import Design
import RunFollowing
import SwiftUI

/// The run at one glance: one big number, two smaller ones, and a bar that empties.
///
/// Nothing on it can be tapped, so a sleeve or rain does no harm. Only a part that ends by a tap has its
/// button here.
struct RunPage: View {
    let now: RunNow
    /// For a moment in place of the part's name.
    var notice: String?
    let next: () -> Void
    @Environment(\.isLuminanceReduced) private var isDim

    var body: some View {
        let face = RunFace(now)
        GeometryReader { space in
            let size = Sizes(width: space.size.width)
            ZStack(alignment: .top) {
                Text(notice ?? (now.isPaused ? "Paused" : face.label))
                    .font(.system(size: size.caption, weight: .bold))
                    .foregroundStyle(isDim ? AnyShapeStyle(.secondary) : AnyShapeStyle(textColor(face)))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: space.size.width * 0.62, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, size.side + 9)
                    .padding(.top, size.labelTop)
                numbers(face, size).padding(.top, size.numberTop)
                VStack(spacing: 4) {
                    Spacer(minLength: 0)
                    small(face, size)
                    band(face, size).frame(height: size.band)
                }
            }
            .opacity(isDim ? 0.7 : 1)
        }
        .ignoresSafeArea()
        .accessibilityElement(children: face.isNext ? .contain : .ignore)
        .accessibilityLabel(now.isPaused ? "Paused. \(face.spoken)" : face.spoken)
    }

    private func numbers(_ face: RunFace, _ size: Sizes) -> some View {
        VStack(spacing: 2) {
            big(face, size)
                .font(.system(size: size.number, weight: .heavy))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.4)
                .frame(height: size.number * 0.84)
                .opacity(now.isPaused ? 0.5 : 1)
            Text(face.caption).font(.system(size: size.caption, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, size.side)
    }

    /// With the wrist down the screen changes too seldom for seconds. Those that the system draws still run.
    @ViewBuilder private func big(_ face: RunFace, _ size: Sizes) -> some View {
        if isDim, !now.isPaused, case .seconds(let left)? = now.left, face.big == runClock(left.rounded(.up))
        {
            Text(timerInterval: .now...Date.now.addingTimeInterval(left), countsDown: true)
                .multilineTextAlignment(.center)
        } else {
            tight(face.big, by: 0.02 * size.number)
        }
    }

    /// Digits closer together. The space at the end keeps the last one from being cut off.
    private func tight(_ number: String, by points: Double) -> Text {
        Text("\(Text(number).tracking(-points))\u{200A}")
    }

    private func small(_ face: RunFace, _ size: Sizes) -> some View {
        HStack(spacing: 0) {
            ForEach(face.small, id: \.unit) { small in
                VStack(spacing: 0) {
                    tight(small.number, by: 0.015 * size.small)
                        .font(.system(size: size.small, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(height: size.small * 0.94)
                        .opacity(now.isPaused ? 0.5 : 1)
                    Text(small.unit).font(.system(size: size.unit, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, size.side)
    }

    @ViewBuilder private func band(_ face: RunFace, _ size: Sizes) -> some View {
        let color = barColor(face)
        if face.isNext {
            Button("Next", action: next)
                .buttonStyle(MainButton(fill: AnyShapeStyle(color), ink: .black))
                .handGestureShortcut(.primaryAction)
                .padding(.horizontal, size.side)
                .padding(.bottom, 6)
        } else {
            VStack(spacing: 1) {
                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        color.opacity(0.27)
                        color.frame(width: bar.size.width * min(1, max(0, face.share)))
                            // Each part starts with a full one, which doesn't fill up again before one's eyes.
                            .id(now.partIndex)
                            .animation(isDim ? nil : .linear(duration: 1), value: face.share)
                    }
                    .clipShape(.rect(cornerRadius: isDim ? 3 : 0))
                }
                .frame(height: isDim ? 5 : size.bar)
                .padding(.horizontal, isDim ? size.side * 2 : 0)
                .frame(height: size.bar, alignment: .bottom)
                Text(leftText(face)).font(.system(size: size.bandText, weight: .heavy)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, size.side * 2)
                Spacer(minLength: 0)
            }
        }
    }

    private func leftText(_ face: RunFace) -> String {
        guard isDim, now.stage == .following, case .seconds(let left)? = now.left,
            face.left == "\(runClock(left.rounded(.up))) left"
        else { return face.left }
        return "\(Int((left / 60).rounded(.up))) min left"
    }

    private func barColor(_ face: RunFace) -> Color {
        switch face.tone {
        case .day: now.kind.piece.color
        case .easy: PieceKind.easyRun.color
        case .gray: Color(white: 0.42)
        }
    }

    private func textColor(_ face: RunFace) -> Color {
        face.tone == .gray ? Color(white: 0.86) : barColor(face)
    }

    /// In points, between those for a watch of 40 mm and one of 46 mm.
    private struct Sizes {
        private let share: Double

        init(width: Double) { share = min(1.05, max(0, (width - 162) / 46)) }
        private func between(_ small: Double, _ large: Double) -> Double { small + (large - small) * share }

        var side: Double { between(8, 13) }
        var labelTop: Double { between(8, 12) }
        var numberTop: Double { between(26, 35) }
        var number: Double { between(73, 92) }
        var caption: Double { between(15, 17) }
        var small: Double { between(26, 30) }
        var unit: Double { between(11.5, 13) }
        var band: Double { between(48, 62) }
        var bar: Double { between(17, 22) }
        var bandText: Double { between(21, 25) }
    }
}
