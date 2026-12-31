import SwiftUI

extension GraphicsContext {
    /// Draw every side before any tops. A head can lie over the edge of a
    /// piece in either row. The loose piece uses the same cut, all the way down.
    func puzzleSide(_ day: Weekday, tint: RGB) {
        guard let top = PuzzleCut.week[day]?.top else { return }
        let depth = Honeycomb.depth
        for step in stride(from: depth, through: 1, by: -1) {
            fill(top.offsetBy(dx: 0, dy: step), with: .color(tint.darker(0.24 + step * 0.025).color))
        }
    }

    func puzzleTop(_ day: Weekday, tint: RGB, look: Look) {
        guard let cut = PuzzleCut.week[day] else { return }
        let dark = tint.contrast(with: RGB(0)) < 5
        let border = dark ? tint.lighter(0.36) : tint.darker(0.32)
        let ink = look.hasMoreContrast ? (dark ? Color.white : .black) : border.color
        let light = tint.lighter(dark ? 0.06 : 0.14)
        fill(
            cut.top,
            with: .linearGradient(
                Gradient(colors: [light.color, tint.color]), startPoint: CGPoint(x: -20, y: -60),
                endPoint: CGPoint(x: 12, y: 22)))
        // A narrow bevel catches light along the back of each curved cut.
        var surface = self
        surface.clip(to: cut.top)
        surface.stroke(
            cut.top.offsetBy(dx: 0, dy: 0.8), with: .color(.white.opacity(dark ? 0.18 : 0.52)),
            style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        stroke(
            cut.top, with: .color(ink),
            style: StrokeStyle(lineWidth: look.hasMoreContrast ? 1.4 : 0.7, lineJoin: .round))
    }
}
