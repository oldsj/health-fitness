import SwiftUI

/// The phone's design preview. The watch keeps its own flat drawing.
public enum WeekLook: String, Sendable {
    case layered, jigsaw, tray, classic

    public static let current: Self = {
        #if DEBUG && os(iOS)
            let args = ProcessInfo.processInfo.arguments
            if let index = args.firstIndex(of: "-week"), index + 1 < args.count,
                let look = Self(rawValue: args[index + 1])
            {
                return look
            }
        #endif
        return .layered
    }()

    var depth: CGFloat { self == .layered ? Honeycomb.depth : 5 }
    var start: CGFloat { self == .layered ? -104 : self == .classic ? -172 : -146 }
    var rise: CGFloat { self == .classic ? 112 : 100 }

    func middle(_ day: Weekday) -> CGPoint {
        var point = Honeycomb.middle(day)
        if self != .layered { point.y = CGFloat(Honeycomb.row(day) - 1) * rise }
        return point
    }

    func size(flat: Bool) -> CGSize {
        if self == .layered {
            return CGSize(width: 316, height: flat ? 300 - depth : 300)
        }
        let height: CGFloat = self == .classic ? 336 : 328
        return CGSize(width: 316, height: height + 12 + (flat ? 0 : depth + (self == .tray ? 38 : 0)))
    }
}

/// Both grids have the same neighbors. In the square grid the two top edges are
/// halves of one straight side, each meeting a different piece in the row above.
struct PuzzleCut {
    /// Room for the left cut without squeezing the largest text or the loose icon.
    let inset: CGFloat
    let outline: Path
    let top: Path
    let hollow: Path

    static let week: [Weekday: Self] = Dictionary(
        uniqueKeysWithValues: Weekday.allCases.map { ($0, Self($0, square: WeekLook.current == .classic)) })

    private init(_ day: Weekday, square: Bool) {
        let half = Honeycomb.half
        let peak: CGFloat = square ? 56 : 64
        let shoulder: CGFloat = square ? 56 : 36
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
                    Self.knob(&path, from: from, to: to, edge: edge, square: square)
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
        hollow = cut.subtracting(cut.strokedPath(StrokeStyle(lineWidth: 10, lineJoin: .round)))
    }

    private static func knob(
        _ path: inout Path, from: CGPoint, to: CGPoint, edge: Int, square: Bool
    ) {
        let length = hypot(to.x - from.x, to.y - from.y)
        let x = (to.x - from.x) / length
        let y = (to.y - from.y) / length
        let side = edge == 1 || edge == 4
        // A diagonal socket sits toward its own point, clear of the type.
        let center = side || square ? length / 2 : (edge == 0 || edge == 5 ? length - 17 : 17)
        let radius: CGFloat = side ? 12 : square ? 9.5 : 10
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

struct PuzzleTarget: Shape {
    let day: Weekday

    func path(in rect: CGRect) -> Path {
        guard let cut = PuzzleCut.week[day] else { return Path() }
        return cut.outline.applying(
            CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: 1, y: 1 / Honeycomb.tilt))
    }
}
