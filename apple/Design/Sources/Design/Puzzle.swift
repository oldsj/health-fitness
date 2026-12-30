import SwiftUI

extension GraphicsContext {
    /// Draw every side before any tops. A head can lie over the edge of a
    /// piece in either row. The loose piece uses the same cut, all the way down.
    func puzzleSide(_ day: Weekday, tint: RGB) {
        guard let top = PuzzleCut.week[day]?.top else { return }
        let depth = WeekLook.current.depth
        for step in stride(from: depth, through: 1, by: -1) {
            fill(top.offsetBy(dx: 0, dy: step), with: .color(tint.darker(0.24 + step * 0.025).color))
        }
    }

    func puzzleTop(_ day: Weekday, tint: RGB, bottom: RGB? = nil, look: Look) {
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
        guard let bottom else { return }
        fill(cut.hollow, with: .color(tint.darker(0.5).color))
        var inside = self
        inside.clip(to: cut.hollow)
        inside.fill(cut.hollow.offsetBy(dx: 0, dy: 2), with: .color(bottom.color))
        if look.hasMoreContrast {
            stroke(cut.hollow, with: .color(look.isDark ? .white : .black), lineWidth: 1.4)
        }
    }

    /// A single shallow tray. Its front edge spans both days of the last row.
    func weekTray(look: Look) {
        let moon = Palette.layer(.sleep, look)
        let fork = Palette.layer(.food, look)
        let edge = moon.face.mixed(with: fork.face, 0.5)
        let rim = look.isDark ? edge.darker(0.38) : edge.lighter(0.58)
        let path = TrayShape.top
        let front = path.offsetBy(dx: 0, dy: 23)
        fill(front, with: .color(edge.darker(0.19).color))
        fill(TrayShape.band, with: .color(edge.color))
        fill(path, with: .color(rim.color))
        stroke(path, with: .color(edge.lighter(0.18).color), lineWidth: 2)
        for (icon, x, tone) in [(Icon.sleep, -15.0, moon), (.food, 15.0, fork)] {
            let sign = IconShape(icon).path(in: CGRect(x: x - 8, y: 176.5, width: 16, height: 16))
            fill(sign, with: .color(tone.ink.color))
        }
    }
}

/// Cut the tray once, outside the animation.
private enum TrayShape {
    static let top =
        readPath(
            "M-49 -171 H49 Q63 -171 91 -151 L144 -60 Q154 -47 154 -30 V32 Q154 47 146 63 "
                + "L99 155 Q90 173 72 173 H-72 Q-90 173 -99 155 L-146 63 Q-154 47 -154 32 "
                + "V-30 Q-154 -47 -144 -60 L-91 -151 Q-63 -171 -49 -171 Z") ?? Path()
    static let band =
        readPath(
            "M-99 155 Q-90 173 -72 173 H72 Q90 173 99 155 V178 Q90 196 72 196 H-72 Q-90 196 -99 178 Z")
        ?? Path()
}
