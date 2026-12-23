import SwiftUI

/// Where the cells go. Every number of days has its own finished shape.
enum Honeycomb {
    /// From the middle of a cell to a corner. All drawing uses this size and is scaled at the end.
    static let radius: CGFloat = 56
    /// From one cell to the next in a row, and from one row to the next.
    static let step = CGSize(width: radius * 3.0.squareRoot(), height: radius * 1.5)

    /// The middle of each day's cell around 0, 0. The days read like text, row by row.
    static func places(_ count: Int) -> [CGPoint] {
        let steps: [(CGFloat, CGFloat)] =
            switch count {
            case ..<1: []
            case 1: [(0, 0)]
            case 2: [(-0.5, 0), (0.5, 0)]
            case 3: [(0, -0.5), (-0.5, 0.5), (0.5, 0.5)]
            case 4: [(0, -1), (-0.5, 0), (0.5, 0), (0, 1)]
            case 5: [(-0.5, -0.5), (0.5, -0.5), (-1, 0.5), (0, 0.5), (1, 0.5)]
            case 6: [(0, -1), (-0.5, 0), (0.5, 0), (-1, 1), (0, 1), (1, 1)]
            default: [(-0.5, -1), (0.5, -1), (-1, 0), (0, 0), (1, 0), (-0.5, 1), (0.5, 1)]
            }
        return steps.map { CGPoint(x: $0 * step.width, y: $1 * step.height) }
    }

    /// The corners of a cell, clockwise from the top.
    static func corners(_ center: CGPoint, radius: CGFloat = radius, tilt: CGFloat = 1) -> [CGPoint] {
        (0..<6).map { i in
            let angle = (Double(i) * 60 - 90) * .pi / 180
            return CGPoint(
                x: center.x + radius * CGFloat(cos(angle)),
                y: center.y + radius * tilt * CGFloat(sin(angle)))
        }
    }

    static func outline(_ corners: [CGPoint]) -> Path {
        Path { path in
            path.addLines(corners)
            path.closeSubpath()
        }
    }
}

/// How cells are seen.
struct Pose: Hashable, Sendable {
    /// 1 is straight from above.
    var tilt: CGFloat
    /// How much of the side of a cell shows, and of the base under it.
    var thickness: CGFloat
    var lip: CGFloat

    static let week = Pose(tilt: 0.92, thickness: 17, lip: 28)
    /// A little lower, so that a piece can hang over its place.
    static let today = Pose(tilt: 0.8, thickness: 17, lip: 28)
}

/// The measures of a week of `count` cells, before scaling. 0, 0 is the middle of the tops.
struct BoardFrame {
    /// The middle of each cell's top as it is seen, so rows are closer together with less tilt.
    let places: [CGPoint]
    let bounds: CGRect
    /// The lowest corner of the tops.
    let front: CGFloat

    /// How far the base sticks out around the cells.
    static let margin: CGFloat = 8.5

    init(count: Int, pose: Pose) {
        places = Honeycomb.places(count).map { CGPoint(x: $0.x, y: $0.y * pose.tilt) }
        let corners = places.flatMap { Honeycomb.corners($0, tilt: pose.tilt) }
        let side = (corners.map(\.x).max() ?? 0) + Self.margin
        front = corners.map(\.y).max() ?? 0
        let bottom = front + pose.thickness + pose.lip + Self.margin * pose.tilt
        bounds = CGRect(x: -side, y: -front - 1, width: 2 * side, height: front + bottom + 2)
    }
}
