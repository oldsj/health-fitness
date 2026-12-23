import SwiftUI

/// A flat cell of a finished kind, for the watch and anywhere too small for depth.
public struct FlatPiece: View {
    let kind: PieceKind
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ kind: PieceKind) { self.kind = kind }

    public var body: some View {
        let look = Look(isDark: true, hasMoreContrast: contrast == .increased)
        let tone = Palette.tone(DayPiece(.monday, kind, state: .done), look)
        ZStack {
            Hexagon().fill(tone.face.color)
            IconShape(kind).fill(tone.ink.color).scaleEffect(0.55)
        }
        .aspectRatio(Honeycomb.step.width / (2 * Honeycomb.radius), contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Today on the watch: the same place and piece as `TodayPlace`, flat and seen from straight above.
/// A piece that comes down gets smaller until it fits.
public struct FlatPlace: View, Animatable {
    let day: DayPiece
    var fall: CGFloat

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Like `TodayPlace`, set `isIn` inside `withAnimation(.pieceDrop)`.
    public init(day: DayPiece, isIn: Bool) {
        self.day = day
        fall = isIn ? 1 : 0
    }

    public nonisolated var animatableData: CGFloat {
        get { fall }
        set { fall = newValue }
    }

    public var body: some View {
        let look = Look(isDark: true, hasMoreContrast: contrast == .increased)
        let open = Palette.tone(DayPiece(day.weekday, day.kind, state: .today), look)
        let size = reduceMotion ? 1 : 1.5 - 0.5 * fall
        ZStack {
            Hexagon().inset(by: 1.5).fill(open.face.color)
            Hexagon().inset(by: 1.5)
                .stroke(day.kind.color, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            IconShape(day.kind).fill(open.ink.color).scaleEffect(0.55)
            FlatPiece(day.kind)
                .scaleEffect(size)
                .opacity(fall)
        }
        .aspectRatio(Honeycomb.step.width / (2 * Honeycomb.radius), contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(day.spoken)
    }
}

/// A flat cell, as large as fits.
struct Hexagon: InsettableShape {
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.height / 2, rect.width / Honeycomb.step.width * Honeycomb.radius) - inset
        return Honeycomb.outline(
            Honeycomb.corners(CGPoint(x: rect.midX, y: rect.midY), radius: max(0, radius)))
    }
    func inset(by amount: CGFloat) -> Hexagon { Hexagon(inset: inset + amount) }
}
