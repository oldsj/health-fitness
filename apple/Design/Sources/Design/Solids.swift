import SwiftUI

/// Everything with depth is drawn here, from flat polygons around the middle of a cell's top.
/// Nothing moves by itself: a frame is drawn only when a value changes.
extension GraphicsContext {
    /// Which signs are on the front of a piece. In the week only the two that flank the middle
    /// join have one, so that the layers read as one foundation.
    enum Signs { case none, sleep, food, both }

    /// What is under the top: the thickness of the workout, then sleep, then food. The two lower
    /// layers are the same for every day, whatever the sleep or food was.
    ///
    /// Still open: a small moon on a day that short nights changed. Its place is the right face of
    /// the sleep layer, where a whole piece has no sign.
    func drawBody(_ day: Weekday, tint: RGB, signs: Signs, look: Look) {
        if WeekLook.current != .layered { return puzzleSide(day, tint: tint) }
        let sleep = Palette.layer(.sleep, look)
        let food = Palette.layer(.food, look)
        let (cap, band) = (Honeycomb.cap, Honeycomb.band)
        drawSides(food.face, from: cap + band, height: band)
        drawSides(sleep.face, from: cap, height: band)
        let side = Honeycomb.half / 2
        switch signs {
        case .none: break
        case .both:
            drawSign(.sleep, x: -side, from: cap, ink: sleep.ink)
            drawSign(.food, x: side, from: cap + band, ink: food.ink)
        case .sleep: drawSign(.sleep, x: side, from: cap, ink: sleep.ink)
        case .food: drawSign(.food, x: -side, from: cap + band, ink: food.ink)
        }

        guard signs == .both, let top = Honeycomb.tops[day] else {
            return drawSides(tint.darker(0.16), from: 0, height: cap)
        }
        // On a loose piece the thickness shows at the tabs too, and sleep through the cuts.
        fill(Honeycomb.plainTop.offsetBy(dx: 0, dy: cap), with: .color(sleep.face.lighter(0.18).color))
        let low = top.offsetBy(dx: 0, dy: cap)
        fill(low, with: .color(tint.darker(0.19).color))
        stroke(low, with: .color(tint.darker(0.29).color), lineWidth: 1)
        fill(top.offsetBy(dx: 0, dy: cap / 2), with: .color(tint.darker(0.18).color))
    }

    func drawTop(_ day: Weekday, face: RGB, look: Look) {
        if WeekLook.current != .layered { return puzzleTop(day, tint: face, look: look) }
        guard let top = Honeycomb.tops[day] else { return }
        fill(top, with: .color(face.color))
        fill(
            top,
            with: .linearGradient(
                Gradient(colors: [.white.opacity(0.12), .white.opacity(0)]),
                startPoint: CGPoint(x: -Honeycomb.half, y: -Honeycomb.radius),
                endPoint: CGPoint(x: Honeycomb.half, y: 0)))
        stroke(
            top, with: .color(face.darker(look.hasMoreContrast ? 0.6 : 0.24).color),
            style: StrokeStyle(lineWidth: 1.65, lineJoin: .round))
        // The edge that catches the light.
        let rim = look.isDark && face.contrast(with: RGB(0)) < 5 ? 0.18 : 0.43
        stroke(
            top.applying(CGAffineTransform(scaleX: 0.965, y: 0.965)), with: .color(face.lighter(rim).color),
            style: StrokeStyle(lineWidth: 1.45, lineJoin: .round))
    }

    /// Today's place: the ring is thick and in the color of what goes in, so that it stands out in
    /// dark mode too.
    func drawOpenTop(_ day: Weekday, ring: RGB, bottom: RGB, look: Look) {
        if WeekLook.current != .layered { return puzzleTop(day, tint: ring, bottom: bottom, look: look) }
        guard let top = Honeycomb.tops[day], let hollow = Honeycomb.hollows[day] else { return }
        fill(top, with: .color(ring.color))
        stroke(
            top, with: .color(ring.darker(0.24).color), style: StrokeStyle(lineWidth: 1.65, lineJoin: .round))
        fill(hollow, with: .color(ring.darker(look.isDark ? 0.72 : 0.42).color))
        drawLayer { inside in
            inside.clip(to: hollow)
            inside.fill(hollow.offsetBy(dx: 0, dy: 4), with: .color(bottom.color))
        }
        if look.hasMoreContrast {
            stroke(hollow, with: .color(look.isDark ? .white : .black), lineWidth: 1.6)
        }
    }

    /// One layer of the two sides that face the viewer.
    private func drawSides(_ tint: RGB, from top: CGFloat, height: CGFloat) {
        let (w, near) = (Honeycomb.half, Honeycomb.radius * Honeycomb.tilt)
        for (x, face, edge) in [(-w, tint, tint.darker(0.09)), (w, tint.darker(0.09), tint.darker(0.21))] {
            let side = Path { path in
                path.addLines([
                    CGPoint(x: 0, y: near + top), CGPoint(x: x, y: near / 2 + top),
                    CGPoint(x: x, y: near / 2 + top + height), CGPoint(x: 0, y: near + top + height),
                ])
                path.closeSubpath()
            }
            fill(side, with: .color(face.color))
            stroke(side, with: .color(edge.color), style: StrokeStyle(lineWidth: 0.9, lineJoin: .round))
        }
    }

    /// An icon that lies on one of the two sides.
    private func drawSign(_ icon: Icon, x: CGFloat, from top: CGFloat, ink: RGB) {
        let slope = (x < 0 ? 1 : -1) * Honeycomb.tilt / 3.0.squareRoot()
        let y = Honeycomb.radius * Honeycomb.tilt + x * slope + top + Honeycomb.band / 2
        let size: CGFloat = 13.8
        let sign = IconShape(icon).path(in: CGRect(x: -size / 2, y: -size / 2, width: size, height: size))
        fill(
            sign.applying(CGAffineTransform(a: 1, b: slope, c: 0, d: 1, tx: x, ty: y)),
            with: .color(ink.color))
    }
}
