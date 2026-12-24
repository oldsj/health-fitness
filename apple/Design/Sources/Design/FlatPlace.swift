import SwiftUI

/// A flat piece, for the watch and anywhere too small for depth and tabs.
public struct FlatPiece: View {
    let kind: PieceKind
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ kind: PieceKind) { self.kind = kind }

    public var body: some View {
        FlatFace(cell: Cell(), kind: kind, contrast: contrast)
            .aspectRatio(Cell.ratio, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

private struct FlatFace: View {
    let cell: Cell
    let kind: PieceKind
    let contrast: ColorSchemeContrast

    var body: some View {
        let look = Look(isDark: true, hasMoreContrast: contrast == .increased)
        let tone = Palette.tone(DayPiece(.monday, kind, state: .done), look)
        ZStack {
            cell.fill(tone.face.color)
            IconShape(kind).fill(tone.ink.color).scaleEffect(0.55)
        }
    }
}

/// Today on the watch: the same place and piece as `TodayPlace`, flat and seen from straight above.
/// A piece that comes down gets smaller until it fits.
public struct FlatPlace: View, Animatable {
    let day: DayPiece
    var time: CGFloat

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Like `TodayPlace`, set `isIn` inside `withAnimation(.pieceDrop)`, and it plays the haptic.
    public init(day: DayPiece, isIn: Bool) {
        self.day = day
        time = isIn ? 1 : 0
    }

    public nonisolated var animatableData: CGFloat {
        get { time }
        set { time = newValue }
    }

    public var body: some View {
        let look = Look(isDark: true, hasMoreContrast: contrast == .increased)
        let open = Palette.tone(DayPiece(day.weekday, day.kind, state: .today), look)
        let left = Snap.left(min(1, time / Snap.click), distance: 50)
        ZStack {
            Cell(day: day.weekday).fill(day.kind.color)
            Cell(day: day.weekday, ring: 4).fill(open.face.color)
            IconShape(day.kind).fill(open.ink.color).scaleEffect(0.55)
            FlatFace(cell: Cell(day: day.weekday), kind: day.kind, contrast: contrast)
                .scaleEffect(reduceMotion ? 1 : 1 + 0.5 * left)
                .opacity(reduceMotion ? time : min(1, time * 4))
        }
        .aspectRatio(Cell.ratio, contentMode: .fit)
        .sensoryFeedback(.impact, trigger: time >= Snap.click) { _, isIn in isIn }
        .accessibilityElement()
        .accessibilityLabel(day.spoken)
    }
}

/// A cell seen from straight above, as large as fits.
struct Cell: Shape {
    /// Gives it the tabs of that day, from 72 points up. Smaller, they look like damage.
    var day: Weekday?
    /// Leaves out a ring of this many units along the edge.
    var ring: CGFloat = 0

    /// Width to height. The tabs stick out of it.
    static let ratio = Honeycomb.half / Honeycomb.radius

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.height / 2 / Honeycomb.radius, rect.width / 2 / Honeycomb.half)
        let day = rect.height >= 72 ? day : nil
        return
            (ring > 0
            ? Honeycomb.hollow(day, ring: ring, tilt: 1) : Honeycomb.outline(day, tilt: 1))
            .applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: scale, y: scale))
    }
}
