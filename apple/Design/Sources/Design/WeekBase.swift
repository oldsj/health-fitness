import SwiftUI

/// Sleep and food, under the whole week: a quiet tray that follows the cells.
///
/// It is the same every week, for everyone. It says what a week stands on, never how it went, so
/// it has no input about sleep or food. How a poor week shows isn't decided. If it ever changes
/// the base, this is the one view to replace.
struct WeekBase: View {
    let frame: BoardFrame
    let pose: Pose
    let scale: CGFloat

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tone = Palette.base(isDark: scheme == .dark)
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -frame.bounds.minX, y: -frame.bounds.minY)
                // The tops of the cells are at 0, and the tray begins under them.
                context.translateBy(x: 0, y: pose.thickness)
                draw(context, tone.face)
            }
            .shadow(color: .black.opacity(0.14), radius: 6 * scale, y: 8 * scale)
            front(.sleep, x: -Honeycomb.step.width / 4, slope: 1, tone.ink)
            front(.food, x: Honeycomb.step.width / 4, slope: -1, tone.ink)
        }
        .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ face: RGB) {
        let rim = StrokeStyle(lineWidth: 2 * BoardFrame.margin, lineJoin: .round)
        for place in frame.places {
            var corners = Honeycomb.corners(place, tilt: pose.tilt)
            for i in 2...4 { corners[i].y += pose.lip }
            let body = Honeycomb.outline(corners)
            context.fill(body, with: .color(face.color))
            context.stroke(body, with: .color(face.color), style: rim)
        }
        for place in frame.places {
            let top = Honeycomb.outline(Honeycomb.corners(place, tilt: pose.tilt))
            context.fill(top, with: .color(face.lighter(0.2).color))
            context.stroke(top, with: .color(face.lighter(0.2).color), style: rim)
        }
    }

    /// An icon on one of the two front faces nearest the middle, slanted like the face.
    private func front(_ icon: Icon, x: CGFloat, slope: CGFloat, _ ink: RGB) -> some View {
        // The front row has a corner in the middle, or a gap between two cells.
        let row = frame.places.map(\.y).max()
        let hasCornerInMiddle = frame.places.contains { $0.x == 0 && $0.y == row }
        let slant = (hasCornerInMiddle ? slope : -slope) * 0.577 * pose.tilt
        let size: CGFloat = 24
        // The middle of a front edge, down to the middle of the lip.
        let edge = frame.front - Honeycomb.radius / 4 * pose.tilt
        let y = edge + pose.thickness + BoardFrame.margin * pose.tilt * 0.6 + pose.lip / 2
        return IconShape(icon)
            .fill(ink.color)
            .frame(width: size, height: size)
            .transformEffect(
                CGAffineTransform(a: 1, b: slant, c: 0, d: 1, tx: 0, ty: -slant * size / 2)
            )
            .scaleEffect(scale)
            .position(x: (x - frame.bounds.minX) * scale, y: (y - frame.bounds.minY) * scale)
    }
}
