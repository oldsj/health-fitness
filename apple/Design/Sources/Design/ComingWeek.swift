import SwiftUI

/// A week that comes together: the pieces fly in one after the other, Monday first, and snap into place.
///
/// It only shows. Set `isIn` inside `withAnimation(.weekSnap)`. With Reduce Motion set it without an animation, and
/// the finished week is there at once. The last frame is the same as `WeekView`. VoiceOver needs a sentence from
/// the screen around it.
public struct ComingWeek: View {
    let week: WeekPiece
    let isIn: Bool
    let isSmall: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize

    /// - Parameter isSmall: Only the tops with their icons, for a week in a row of a list.
    public init(_ week: WeekPiece, isIn: Bool, isSmall: Bool = false) {
        (self.week, self.isIn, self.isSmall) = (week, isIn, isSmall)
    }

    public var body: some View {
        ComingBoard(
            board: Board(
                week: week, look: Look(scheme, contrast), text: CellFace.TextScale(textSize),
                hasWords: !isSmall, isFlat: isSmall),
            time: isIn ? 1 : 0
        )
        .accessibilityHidden(true)
    }
}

extension Animation {
    /// All seven pieces. Each has its own speed, so this one is even.
    public static let weekSnap = Animation.linear(duration: Arrival.duration)
}

private struct ComingBoard: View, Animatable {
    var board: Board
    /// From 0, when nothing is there, to 1.
    var time: CGFloat

    nonisolated var animatableData: CGFloat {
        get { time }
        set { time = newValue }
    }

    var body: some View {
        var board = board
        board.arrival = time
        return board
    }
}

/// Where a piece is while its week comes together: fast at first, then pulled in, with a small dip as it lands.
/// The numbers are those of docs/mockups/opening/opening.css, in seconds and in the units of `Honeycomb`.
struct Arrival {
    /// From its place.
    var offset = CGPoint.zero
    var opacity: CGFloat = 1

    private static let piece = 0.32
    private static let step = 0.052
    static let duration = piece + 6 * step

    /// - Parameter time: Of the whole week, from 0 to 1.
    init(_ day: Weekday, at time: CGFloat) {
        guard time < 1 else { return }
        let part = (time * Self.duration - Self.step * Double(day.rawValue - 1)) / Self.piece
        let (near, down, still) = (
            Self.eased(part, 0, 0.52), Self.eased(part, 0.52, 0.77), Self.eased(part, 0.77, 1)
        )
        let left = mix(mix(1, 0.18, near), 0, down)
        let place = WeekLook.current.middle(day)
        offset = CGPoint(x: place.x * 0.35 * left, y: (place.y * 0.4 - 20) * left + 2 * (down - still))
        opacity = near
    }

    private static func eased(_ time: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
        let part = min(1, max(0, (time - from) / (to - from)))
        return part * part * (3 - 2 * part)
    }
}
