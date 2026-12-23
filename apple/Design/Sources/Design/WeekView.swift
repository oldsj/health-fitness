import SwiftUI

/// The week: one cell for each planned day, on the base. As wide as it may be, but a week of two
/// days doesn't get cells twice the size of a week of seven.
public struct WeekView: View {
    let week: WeekPiece

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize

    public init(_ week: WeekPiece) { self.week = week }

    private var pose: Pose { .week }

    public var body: some View {
        if !week.days.isEmpty {
            let frame = BoardFrame(count: week.days.count, pose: pose)
            let size = frame.bounds.size
            GeometryReader { proxy in
                cells(frame, scale: proxy.size.width / size.width)
            }
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .frame(maxWidth: size.width * min(1.35, 345 / size.height))
            .accessibilityElement(children: .contain)
        }
    }

    private func cells(_ frame: BoardFrame, scale: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            WeekBase(frame: frame, pose: pose, scale: scale)
            Canvas { context, _ in
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -frame.bounds.minX, y: -frame.bounds.minY)
                draw(context, frame)
            }
            .shadow(color: .black.opacity(0.16), radius: 4 * scale, y: 4 * scale)
            .accessibilityHidden(true)
            ForEach(Array(zip(week.days.indices, week.days)), id: \.1.id) { index, day in
                let place = frame.places[index]
                CellFace(
                    day: day, tone: Palette.tone(day, look), showsTicks: !week.isOver, textScale: textScale
                )
                .scaleEffect(x: scale, y: scale * pose.tilt)
                .position(
                    x: (place.x - frame.bounds.minX) * scale, y: (place.y - frame.bounds.minY) * scale
                )
                .accessibilitySortPriority(Double(week.days.count - index))
            }
        }
    }

    private var look: Look { Look(scheme, contrast) }

    /// The cells can't grow, so their text grows only a little. At the accessibility sizes a
    /// cell shows less, larger, and the screen lists the days below.
    private var textScale: CellFace.TextScale {
        switch textSize {
        case ...DynamicTypeSize.large: .normal(1)
        case .xLarge: .normal(1.06)
        case .xxLarge: .normal(1.12)
        case .xxxLarge: .normal(1.18)
        default: .largest
        }
    }

    private func draw(_ context: GraphicsContext, _ frame: BoardFrame) {
        // From back to front, so that a cell covers the side of the one behind it.
        let order = frame.places.indices.sorted { frame.places[$0].y < frame.places[$1].y }
        for index in order {
            let day = week.days[index]
            let center = frame.places[index]
            let face = Palette.tone(day, look).face
            if day.state == .today {
                context.drawOpenPlace(
                    at: center, tilt: pose.tilt, thickness: pose.thickness,
                    ring: Palette.tone(day.kind).face, bottom: face, look: look)
            } else {
                context.drawPrism(
                    at: center, tilt: pose.tilt, thickness: pose.thickness, face: face, look: look)
            }
        }
    }
}

/// What is cut into the top of a cell: the day, the icon and the minutes.
struct CellFace: View {
    enum TextScale: Hashable {
        case normal(CGFloat)
        case largest
    }

    let day: DayPiece
    let tone: Tone
    let showsTicks: Bool
    let textScale: TextScale

    var body: some View {
        ZStack {
            if day.state != .skipped {
                CutIcon(icon: Icon(day.kind), ink: tone.ink)
                    .frame(width: iconSize, height: iconSize)
                    .offset(y: iconY)
            }
            Text(day.state == .today ? "Today" : day.weekday.short)
                .font(.system(size: dayFont, weight: day.state == .today ? .bold : .semibold))
                .overlay(alignment: .leading) {
                    if showsTicks, day.state == .done, day.kind != .rest {
                        Mark.tick.frame(width: dayFont * 0.8, height: dayFont * 0.8)
                            .offset(x: -dayFont * 1.05)
                    }
                }
                .fixedSize()
                .offset(y: day.state == .skipped ? 0 : dayY)
            if let minutes = shownMinutes {
                Text("\(minutes) min")
                    .font(.system(size: 13 * factor, weight: .semibold).monospacedDigit())
                    .fixedSize()
                    .offset(y: 28.5)
            }
            // With the largest text the day needs the whole width, and the list says it in words.
            if textScale != .largest { cornerMark.offset(x: 33, y: -17) }
        }
        .frame(width: Honeycomb.step.width, height: 2 * Honeycomb.radius)
        .foregroundStyle(tone.ink.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.spoken)
    }

    /// The upper right has room for one mark. If a day ever shows why it changed, that mark takes
    /// the place of the two arrows. One larger than 14 by 14 would sit over the edge.
    @ViewBuilder private var cornerMark: some View {
        if day.insteadOf != nil { Mark.swap.frame(width: 12, height: 12) }
    }

    private var factor: CGFloat {
        if case .normal(let factor) = textScale { factor } else { 1.5 }
    }
    private var shownMinutes: Int? {
        textScale == .largest || day.state == .skipped ? nil : day.minutes
    }
    private var dayFont: CGFloat { 14 * factor }
    /// The top of an open place has a shadow, so the text there is a little lower.
    private var dayY: CGFloat {
        textScale == .largest ? -22 : (shownMinutes == nil ? -24 : -28) + (day.state == .today ? 2 : 0)
    }
    private var iconY: CGFloat { textScale == .largest ? 14 : shownMinutes == nil ? 9 : 0 }
    private var iconSize: CGFloat { textScale == .largest ? 44 : shownMinutes == nil ? 40 : 35 }
}

/// An icon that looks cut into the piece: a thin light edge under the ink.
struct CutIcon: View {
    let icon: Icon
    let ink: RGB

    var body: some View {
        let isLight = ink.contrast(with: RGB(0)) > 7
        IconShape(icon)
            .fill(ink.color)
            .background {
                GeometryReader { proxy in
                    IconShape(icon)
                        .fill((isLight ? Color.black : .white).opacity(0.33))
                        .offset(y: proxy.size.height * 0.045)
                }
            }
    }
}

/// The two small marks beside the day.
enum Mark {
    static var tick: some View {
        stroked("M3 9L7 13 14 4")
    }
    /// Two arrows: this day has another kind of workout than first planned.
    static var swap: some View {
        stroked("M2 5H14L11 2M14 11H2L5 14")
    }
    private static func stroked(_ data: String) -> some View {
        MarkShape(data: data).stroke(style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
    }
    private struct MarkShape: Shape {
        let data: String
        func path(in rect: CGRect) -> Path {
            (readPath(data) ?? Path()).applying(.init(scaleX: rect.width / 16, y: rect.height / 16))
        }
    }
}
