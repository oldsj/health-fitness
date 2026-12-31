import SwiftUI

/// Centers are one piece apart horizontally. The upper point meets the shoulders of the next row.
enum Honeycomb {
    static let half: CGFloat = 28 * 3.0.squareRoot()
    static let rise: CGFloat = 100
    static let depth: CGFloat = 5

    /// Rows of 2, 3 and 2 that read like text. A step to the side is half a cell.
    private static func spot(_ day: Weekday) -> (column: Int, row: Int) {
        switch day {
        case .monday: (-1, 0)
        case .tuesday: (1, 0)
        case .wednesday: (-2, 1)
        case .thursday: (0, 1)
        case .friday: (2, 1)
        case .saturday: (-1, 2)
        case .sunday: (1, 2)
        }
    }
    /// The middle of a cell's top. 0, 0 is the middle of Thursday.
    static func middle(_ day: Weekday) -> CGPoint {
        CGPoint(x: CGFloat(spot(day).column) * half, y: CGFloat(spot(day).row - 1) * rise)
    }

    /// The day behind each edge, clockwise from the upper right. Nil is the outside.
    static func neighbors(_ day: Weekday) -> [Weekday?] {
        let here = spot(day)
        return [(1, -1), (2, 0), (1, 1), (-1, 1), (-2, 0), (-1, -1)].map { x, y in
            Weekday.allCases.first { spot($0) == (here.column + x, here.row + y) }
        }
    }

}

struct PuzzleCut {
    /// Room for the left cut without squeezing the largest text or the loose icon.
    let inset: CGFloat
    let outline: Path
    let top: Path

    static let week: [Weekday: Self] = Dictionary(
        uniqueKeysWithValues: Weekday.allCases.map { ($0, Self($0)) })

    private init(_ day: Weekday) {
        let half = Honeycomb.half
        let peak: CGFloat = 64
        let shoulder: CGFloat = 36
        let corners = [
            CGPoint(x: 0, y: -peak), CGPoint(x: half, y: -shoulder), CGPoint(x: half, y: shoulder),
            CGPoint(x: 0, y: peak), CGPoint(x: -half, y: shoulder), CGPoint(x: -half, y: -shoulder),
        ]
        let neighbors = Honeycomb.neighbors(day)
        inset = neighbors[4] == nil ? 0 : 5
        // Round the outside more than the joins. A shared edge keeps a small
        // radius so the three pieces still meet around each corner.
        func shoulderPoint(_ i: Int, toward j: Int) -> CGPoint {
            let corner = corners[i]
            let adjacent = corners[j]
            let outer = neighbors[i] == nil && neighbors[(i + 5) % 6] == nil
            let radius: CGFloat = outer ? 9 : 3.5
            let ratio = radius / hypot(adjacent.x - corner.x, adjacent.y - corner.y)
            return CGPoint(x: mix(corner.x, adjacent.x, ratio), y: mix(corner.y, adjacent.y, ratio))
        }
        let cut = Path { path in
            path.move(to: shoulderPoint(0, toward: 1))
            for edge in corners.indices {
                let from = corners[edge]
                let to = corners[(edge + 1) % 6]
                if neighbors[edge] != nil {
                    Self.knob(&path, from: from, to: to, edge: edge)
                }
                let next = (edge + 1) % 6
                path.addLine(to: shoulderPoint(next, toward: edge))
                path.addQuadCurve(to: shoulderPoint(next, toward: (next + 1) % 6), control: to)
            }
            path.closeSubpath()
        }
        // Cut the gap equally from both sides of the very same curve. Keep the
        // untrimmed shape for hit testing, including the round head.
        outline = cut
        top = cut.subtracting(cut.strokedPath(StrokeStyle(lineWidth: 2.7, lineJoin: .round)))
    }

    private static func knob(
        _ path: inout Path, from: CGPoint, to: CGPoint, edge: Int
    ) {
        let length = hypot(to.x - from.x, to.y - from.y)
        let x = (to.x - from.x) / length
        let y = (to.y - from.y) / length
        let side = edge == 1 || edge == 4
        // A diagonal socket sits toward its own point, clear of the type.
        let center = side ? length / 2 : (edge == 0 || edge == 5 ? length - 17 : 17)
        let radius: CGFloat = side ? 12 : 10
        let sign: CGFloat = edge < 3 ? 1 : -1
        func point(_ along: CGFloat, _ out: CGFloat) -> CGPoint {
            let a = center + along * radius
            let b = sign * out * radius
            return CGPoint(x: from.x + x * a + y * b, y: from.y + y * a - x * b)
        }
        path.addLine(to: point(-0.94, 0))
        path.addCurve(to: point(-0.72, 0.45), control1: point(-0.53, 0), control2: point(-0.44, 0.14))
        path.addCurve(to: point(0, 2.08), control1: point(-1.35, 1.09), control2: point(-0.92, 2.08))
        path.addCurve(to: point(0.72, 0.45), control1: point(0.92, 2.08), control2: point(1.35, 1.09))
        path.addCurve(to: point(0.94, 0), control1: point(0.44, 0.14), control2: point(0.53, 0))
    }
}

/// The full cut includes the narrow seam, so each knob is part of its own button.
struct PuzzleTarget: Shape {
    let day: Weekday

    func path(in rect: CGRect) -> Path {
        guard let cut = PuzzleCut.week[day] else { return Path() }
        return cut.outline.offsetBy(dx: rect.midX, dy: rect.midY)
    }
}
