import SwiftUI

extension Animation {
    /// The piece has its own easing. The neighbors get the last fifth of a second.
    public static let pieceDrop = Animation.linear(duration: 0.9)
}

/// All distances are in the same coordinates as the cuts. No camera motion.
struct Snap {
    static let click: CGFloat = 0.78
    let offset: CGPoint
    let angle: Angle
    let give: CGFloat
    let isIn: Bool

    init(_ day: Weekday, at time: CGFloat) {
        // The six outer days slide toward the table. Thursday needs the free corner
        // above Wednesday, clear of Monday's name and the hole in the middle.
        let start: CGPoint =
            switch day {
            case .monday: CGPoint(x: -52, y: -21)
            case .tuesday: CGPoint(x: 52, y: -21)
            case .wednesday: CGPoint(x: -43, y: -30)
            case .thursday: CGPoint(x: -155, y: -113)
            case .friday: CGPoint(x: 43, y: -30)
            case .saturday: CGPoint(x: -52, y: 21)
            case .sunday: CGPoint(x: 52, y: 21)
            }
        isIn = time >= Self.click
        let travel = min(1, time / Self.click)
        let left = 1 - travel * travel * (3 - 2 * travel)
        offset = CGPoint(x: start.x * left, y: start.y * left - 10 * sin(.pi * travel))
        angle = .degrees((start.x < 0 ? -9 : 9) * left)
        give = isIn ? 2.5 * sin(.pi * (time - Self.click) / (1 - Self.click)) : 0
    }
}

/// The week stays interactive while its one loose piece lands.
struct LandingBoard: View, Animatable {
    let board: Board
    var time: CGFloat

    nonisolated var animatableData: CGFloat {
        get { time }
        set { time = newValue }
    }

    var body: some View {
        var frame = board
        frame.drop = time
        return
            frame
            .transaction { $0.animation = nil }
            .sensoryFeedback(.impact, trigger: time >= Snap.click) { _, landed in landed }
    }
}
