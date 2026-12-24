import SwiftUI

/// Where the seven cells go and how they are cut. From docs/mockups/snap/honeycomb.js, version B,
/// with the same numbers, so the two can be compared.
enum Honeycomb {
    /// From the middle of a cell to a corner. All drawing uses this size and is scaled at the end.
    static let radius: CGFloat = 56
    /// The phone looks at the cells a little from the front. The watch sees them straight from above.
    static let tilt: CGFloat = 0.9
    /// Half the width of a cell, and the distance from one row to the next as it is seen.
    static let half = radius * 3.0.squareRoot() / 2
    static let rise = 1.5 * radius * tilt
    /// Every piece is as thick as every other: the workout, then sleep, then food.
    static let cap: CGFloat = 7
    static let band: CGFloat = 16
    static let depth = cap + 2 * band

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
    static func row(_ day: Weekday) -> Int { spot(day).row }
    /// -1 for the left half, 1 for the right half, 0 for the middle.
    static func side(_ day: Weekday) -> CGFloat { CGFloat(spot(day).column.signum()) }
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

    /// The corners of a cell, clockwise from the top.
    static let corners: [CGPoint] = [
        CGPoint(x: 0, y: -radius), CGPoint(x: half, y: -radius / 2), CGPoint(x: half, y: radius / 2),
        CGPoint(x: 0, y: radius), CGPoint(x: -half, y: radius / 2), CGPoint(x: -half, y: -radius / 2),
    ]

    /// The outline of a day's piece around 0, 0. Each edge that it shares has the same small tab: it
    /// sticks out on the right sides, and is cut into the left sides of the piece beside it. The
    /// outside of the week stays straight. Without a day the cell has no tabs.
    static func outline(_ day: Weekday?, tilt: CGFloat = tilt) -> Path {
        let shared = day.map { neighbors($0).map { $0 != nil } } ?? Array(repeating: false, count: 6)
        return Path { path in
            path.move(to: CGPoint(x: 0, y: -radius * tilt))
            for edge in 0..<6 {
                let (from, to) = (corners[edge], corners[(edge + 1) % 6])
                if shared[edge] {
                    addTab(to: &path, from: from, to: to, outward: edge < 3, tilt: tilt)
                }
                path.addLine(to: CGPoint(x: to.x, y: to.y * tilt))
            }
            path.closeSubpath()
        }
    }

    /// A short tongue with round shoulders in the middle of an edge.
    private static func addTab(
        to path: inout Path, from: CGPoint, to: CGPoint, outward: Bool, tilt: CGFloat
    ) {
        let along = CGPoint(x: (to.x - from.x) / radius, y: (to.y - from.y) / radius)
        let sign: CGFloat = outward ? 1 : -1
        func point(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
            CGPoint(
                x: (from.x + to.x) / 2 + along.x * a + sign * along.y * b,
                y: ((from.y + to.y) / 2 + along.y * a - sign * along.x * b) * tilt)
        }
        path.addLine(to: point(-8, 0))
        path.addQuadCurve(to: point(-6, 2), control: point(-6, 0))
        path.addLine(to: point(-6, 4.5))
        path.addQuadCurve(to: point(-3, 7.5), control: point(-6, 7.5))
        path.addLine(to: point(3, 7.5))
        path.addQuadCurve(to: point(6, 4.5), control: point(6, 7.5))
        path.addLine(to: point(6, 2))
        path.addQuadCurve(to: point(8, 0), control: point(6, 0))
    }

    /// What is left inside today's ring. Around the cuts it is thinner, to leave room for the words.
    static func hollow(_ day: Weekday?, ring: CGFloat, tilt: CGFloat = tilt) -> Path {
        func inside(_ outline: Path, _ ring: CGFloat) -> Path {
            outline.subtracting(outline.strokedPath(StrokeStyle(lineWidth: 2 * ring, lineJoin: .round)))
        }
        return inside(outline(nil, tilt: tilt), ring)
            .intersection(inside(outline(day, tilt: tilt), min(ring, 2.5)))
    }

    /// Made once, because the snap draws them for every frame.
    static let tops = Dictionary(uniqueKeysWithValues: Weekday.allCases.map { ($0, outline($0)) })
    static let hollows = Dictionary(
        uniqueKeysWithValues: Weekday.allCases.map { ($0, hollow($0, ring: 5.5)) })
    static let plainTop = outline(nil)
}
