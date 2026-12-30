import SwiftUI

/// Today on the phone: one open place with the icon that fits, and its piece above it.
///
/// It only shows. When the workout is saved, set `isIn` inside `withAnimation(.pieceDrop)`. With a
/// `week` the other days appear around the place, the piece is pulled in, and its neighbors give a
/// little. The last frame is the same as `WeekView` with today done, so swap to that without a
/// transition. Without a `week` the piece goes into the one place. With Reduce Motion it fades.
///
/// It plays the one short haptic when the piece clicks in.
public struct TodayPlace: View {
    let day: DayPiece
    let isIn: Bool
    let week: WeekPiece?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(day: DayPiece, isIn: Bool, week: WeekPiece? = nil) {
        self.day = day
        self.isIn = isIn
        self.week = week
    }

    public var body: some View {
        SnapView(
            day: day, week: week, look: Look(scheme, contrast), text: CellFace.TextScale(textSize),
            fades: reduceMotion, time: isIn ? 1 : 0
        )
        .accessibilityElement()
        .accessibilityLabel(day.spoken)
    }
}

extension Animation {
    /// The whole snap. The parts of it have their own speeds, so this one is even.
    public static let pieceDrop = Animation.linear(duration: 0.95)
}

struct SnapView: View, Animatable {
    let day: DayPiece
    let week: WeekPiece?
    let look: Look
    let text: CellFace.TextScale
    let fades: Bool
    /// From 0, when the workout is saved, to 1.
    var time: CGFloat

    nonisolated var animatableData: CGFloat {
        get { time }
        set { time = newValue }
    }

    var body: some View {
        let snap = Snap(time, side: Honeycomb.side(day.weekday), hasWeek: week != nil)
        ZStack {
            if fades {
                // One after the other, or both would show through each other.
                board(Snap(0, side: 0, hasWeek: false)).opacity(1 - 2.5 * time)
                board(Snap(1, side: 0, hasWeek: week != nil)).opacity(2 * time - 0.7)
            } else {
                board(snap)
            }
        }
        .sensoryFeedback(.impact, trigger: snap.isIn) { _, isIn in isIn }
    }

    private func board(_ snap: Snap) -> some View {
        let others = week?.days ?? []
        let today = snap.isIn ? day.done : day
        return Board(
            week: WeekPiece(days: [today] + others), look: look, text: text, closeUp: snap.closeUp,
            center: day.weekday,
            loose: snap.isIn ? nil : Board.Loose(day: day.done, offset: snap.offset), give: snap.give)
    }
}

/// Where everything is at one moment of the snap. The pull and the give are those of
/// docs/mockups/snap/snap.js.
struct Snap {
    /// 1 is only today's place, 0 is the week.
    var closeUp: CGFloat
    var offset: CGPoint
    var isIn: Bool
    var give: CGFloat

    /// Where the piece hangs until the workout is saved.
    static let start = CGPoint(x: 0, y: WeekLook.current.start)
    /// When it clicks in, as a share of the whole time.
    static let click: CGFloat = 0.8

    init(_ time: CGFloat, side: CGFloat, hasWeek: Bool) {
        let opening = hasWeek ? Self.part(time, 0, 0.5) : 0
        let opened = opening * opening * (3 - 2 * opening)
        closeUp = 1 - opened
        // In the week it hangs lower and to the outside, so that it hides less.
        let hanging = CGPoint(x: mix(0, 24 * side, opened), y: mix(Self.start.y, -43, opened))
        let distance = hypot(hanging.x, hanging.y)
        let left = Self.left(Self.part(time, 0.35, Self.click), distance: distance)
        offset = CGPoint(x: hanging.x * left, y: hanging.y * left)
        isIn = time >= Self.click
        give = hasWeek ? 2.3 * sin(Self.part(time, Self.click, 1) * .pi) : 0
    }

    /// How far it still has to go: gently at first, then pulled in over the last few points.
    static func left(_ time: CGFloat, distance: CGFloat) -> CGFloat {
        let pull = min(1, 10 / max(distance, 1))
        let pause = 0.72 * (1 - pull)
        if time < pause { return pull + (1 - pull) * pow(1 - time / pause, 2) }
        return pull * (1 - pow((time - pause) / (1 - pause), 2))
    }

    private static func part(_ time: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
        min(1, max(0, (time - from) / (to - from)))
    }
}
