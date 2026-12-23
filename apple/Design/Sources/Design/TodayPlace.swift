import SwiftUI

/// Today on the phone: one open place with the icon that fits, and its piece above it.
///
/// It only shows. When the workout is saved, set `isIn` inside `withAnimation(.pieceDrop)` and the
/// piece lands by itself. With Reduce Motion it fades from one to the other.
public struct TodayPlace: View {
    let day: DayPiece
    let isIn: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(day: DayPiece, isIn: Bool) {
        self.day = day
        self.isIn = isIn
    }

    public var body: some View {
        let size = Landing.bounds.size
        GeometryReader { proxy in
            let scale = proxy.size.width / size.width
            ZStack(alignment: .bottom) {
                WeekBase(frame: Landing.frame, pose: .today, scale: scale)
                    .frame(height: Landing.frame.bounds.height * scale)
                Landing(
                    kind: day.kind, look: Look(scheme, contrast), fall: isIn ? 1 : 0, fades: reduceMotion)
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(day.spoken)
    }
}

extension Animation {
    /// How a piece falls into its place: faster and faster, for 0.45 seconds.
    public static let pieceDrop = Animation.timingCurve(0.5, 0, 0.95, 0.6, duration: 0.45)
}

private struct Landing: View, Animatable {
    let kind: PieceKind
    let look: Look
    /// 0 while the piece hangs over its place, 1 when it is in.
    var fall: CGFloat
    let fades: Bool

    nonisolated var animatableData: CGFloat {
        get { fall }
        set { fall = newValue }
    }

    static let frame = BoardFrame(count: 1, pose: .today)
    /// The base, with room for the piece above it.
    static let bounds: CGRect = {
        let below = frame.bounds
        return CGRect(x: below.minX, y: hangsAt - 50, width: below.width, height: below.maxY - hangsAt + 50)
    }()
    private static let hangsAt: CGFloat = -108
    /// The piece just fits the hollow, and stands out a little so that it still reads as a piece.
    private static let restsAt: CGFloat = -3
    private static let radius = Honeycomb.radius - 7

    var body: some View {
        Canvas { context, size in
            let scale = size.width / Self.bounds.width
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -Self.bounds.minX, y: -Self.bounds.minY)

            let open = Palette.tone(DayPiece(.monday, kind, state: .today), look)
            context.drawOpenPlace(
                at: .zero, tilt: Pose.today.tilt, thickness: Pose.today.thickness,
                ring: Palette.tone(kind).face, bottom: open.face, depth: 9, look: look)
            drawIcon(context, y: 4, size: 44, ink: open.ink)

            if fades {
                drawPiece(context, y: Self.hangsAt, opacity: 1 - fall)
                drawPiece(context, y: Self.restsAt, opacity: fall)
            } else {
                drawPiece(context, y: Self.hangsAt + (Self.restsAt - Self.hangsAt) * fall, opacity: 1)
            }
        }
    }

    private func drawPiece(_ context: GraphicsContext, y: CGFloat, opacity: Double) {
        guard opacity > 0 else { return }
        var context = context
        context.opacity = opacity
        let tone = Palette.tone(DayPiece(.monday, kind, state: .done), look)
        // What is below the rim is inside the place, and can't be seen.
        let thickness = min(14, max(3, -y))
        context.drawPrism(
            at: CGPoint(x: 0, y: y), radius: Self.radius, tilt: Pose.today.tilt, thickness: thickness,
            face: tone.face, look: look, gloss: 0.28)
        drawIcon(context, y: y + 1.6, size: 52, ink: RGB(0xFFFFFF), opacity: 0.38)
        drawIcon(context, y: y, size: 52, ink: tone.ink)
    }

    private func drawIcon(
        _ context: GraphicsContext, y: CGFloat, size: CGFloat, ink: RGB, opacity: Double = 1
    ) {
        let icon = IconShape(kind).path(in: CGRect(x: -size / 2, y: -size / 2, width: size, height: size))
        let place = CGAffineTransform(translationX: 0, y: y).scaledBy(x: 1, y: Pose.today.tilt)
        context.fill(icon.applying(place), with: .color(ink.color.opacity(opacity)))
    }
}
