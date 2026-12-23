import SwiftUI

/// Everything with depth is drawn here, from flat polygons. Nothing moves by itself: a frame is
/// drawn only when a value changes.
extension GraphicsContext {
    /// A raised cell. `center` is the middle of its top.
    func drawPrism(
        at center: CGPoint, radius: CGFloat = Honeycomb.radius, tilt: CGFloat, thickness: CGFloat,
        face: RGB, look: Look, gloss: Double = 0.1
    ) {
        let corners = Honeycomb.corners(center, radius: radius, tilt: tilt)
        let edge = StrokeStyle(lineWidth: 1.6, lineJoin: .round)
        drawSides(corners, thickness: thickness, face: face)

        let top = Honeycomb.outline(corners)
        fill(top, with: .color(face.color))
        fill(
            top,
            with: .linearGradient(
                Gradient(colors: [.white.opacity(gloss), .white.opacity(0)]),
                startPoint: corners[5], endPoint: corners[2]))
        stroke(top, with: .color(face.darker(look.hasMoreContrast ? 0.6 : 0.2).color), style: edge)
        stroke(
            Honeycomb.outline(Honeycomb.corners(center, radius: radius - 2, tilt: tilt)),
            with: .color(face.lighter(look.isDark && face.contrast(with: RGB(0)) < 5 ? 0.22 : 0.43).color),
            style: edge)
    }

    /// Today's place: a cell with a hollow top. The ring is thick and in the color of what
    /// goes in, so that it stands out in dark mode too.
    func drawOpenPlace(
        at center: CGPoint, radius: CGFloat = Honeycomb.radius, tilt: CGFloat, thickness: CGFloat,
        ring: RGB, bottom: RGB, depth: CGFloat = 5, look: Look
    ) {
        let corners = Honeycomb.corners(center, radius: radius, tilt: tilt)
        drawSides(corners, thickness: thickness, face: ring)
        let rim = Honeycomb.outline(corners)
        fill(rim, with: .color(ring.color))
        stroke(
            rim, with: .color(ring.darker(0.2).color), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))

        let hollow = Honeycomb.outline(Honeycomb.corners(center, radius: radius - 6.5, tilt: tilt))
        fill(hollow, with: .color(ring.darker(look.isDark ? 0.72 : 0.42).color))
        drawLayer { inside in
            inside.clip(to: hollow)
            inside.fill(hollow.offsetBy(dx: 0, dy: depth * tilt), with: .color(bottom.color))
        }
        if look.hasMoreContrast {
            stroke(hollow, with: .color(look.isDark ? .white : .black), lineWidth: 1.6)
        }
    }

    /// The two sides that face the viewer.
    private func drawSides(_ corners: [CGPoint], thickness: CGFloat, face: RGB) {
        guard thickness > 0 else { return }
        for (from, to, shade) in [(2, 3, 0.26), (3, 4, 0.16)] {
            let (a, b) = (corners[from], corners[to])
            let side = Honeycomb.outline([
                a, b, CGPoint(x: b.x, y: b.y + thickness), CGPoint(x: a.x, y: a.y + thickness),
            ])
            fill(side, with: .color(face.darker(shade).color))
            stroke(
                side, with: .color(face.darker(0.25).color),
                style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
        }
    }
}
