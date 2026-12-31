import SwiftUI

/// The same cuts at wrist size. The title and workout details stay outside the knobs.
public struct FlatWeek: View {
    let week: WeekPiece
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ week: WeekPiece) { self.week = week }

    public var body: some View {
        Board(
            week: week, look: Look(isDark: true, hasMoreContrast: contrast == .increased),
            text: .normal(1), hasWords: false, isFlat: true
        )
        .accessibilityElement(children: .contain)
    }
}

/// A single unshaded piece in a row or on the watch.
public struct FlatPiece: View {
    let day: DayPiece
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ kind: PieceKind, weekday: Weekday = .monday) {
        day = DayPiece(weekday, kind, state: .done)
    }

    public var body: some View {
        Face(day: day, contrast: contrast)
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

private struct Face: View {
    let day: DayPiece
    let contrast: ColorSchemeContrast

    var body: some View {
        let tone = Palette.tone(day, Look(isDark: true, hasMoreContrast: contrast == .increased))
        Canvas { context, size in
            guard let cut = PuzzleCut.week[day.weekday] else { return }
            let scale = min(size.width, size.height) / 128
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -cut.top.boundingRect.midX, y: 0)
            context.fill(cut.top, with: .color(tone.face.color))
            if day.state != .skipped {
                let icon = IconShape(day.kind).path(
                    in: CGRect(x: cut.inset - 26, y: -26, width: 52, height: 52))
                context.fill(icon, with: .color(tone.ink.color))
            }
        }
    }
}

/// The saved workout on the watch. One piece settles over its empty cut.
public struct FlatPlace: View, Animatable {
    let day: DayPiece
    var time: CGFloat

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(day: DayPiece, isIn: Bool) {
        self.day = day
        time = isIn || day.state != .today ? 1 : 0
    }

    public nonisolated var animatableData: CGFloat {
        get { time }
        set { time = newValue }
    }

    public var body: some View {
        let left = reduceMotion ? 0 : max(0, 1 - time / Snap.click)
        GeometryReader { proxy in
            let side = min(proxy.size.height, proxy.size.width * 0.64)
            ZStack {
                if left > 0, let cut = PuzzleCut.week[day.weekday] {
                    let scale = side / 128
                    cut.top.offsetBy(dx: 64 - cut.top.boundingRect.midX, dy: 64)
                        .stroke(day.kind.color, lineWidth: 3)
                        .frame(width: 128, height: 128)
                        .scaleEffect(scale)
                        .frame(width: side, height: side)
                }
                Face(day: day, contrast: contrast)
                    .offset(x: -side * 0.48 * left, y: -side * 0.1 * left)
            }
            .frame(width: side, height: side)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .sensoryFeedback(.impact, trigger: time >= Snap.click) { _, isIn in isIn }
        .accessibilityElement()
        .accessibilityLabel(day.spoken)
    }
}
