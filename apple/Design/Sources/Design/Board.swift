import SwiftUI

/// The picture behind `WeekView` and `TodayPlace`: the seven cells, or today's place seen close up,
/// or anything in between while a piece snaps in. It doesn't move by itself.
struct Board: View {
    /// A piece that isn't in yet.
    struct Loose {
        var day: DayPiece
        /// From its place, in the units of `Honeycomb`.
        var offset: CGPoint
    }

    var week: WeekPiece
    var look: Look
    var text: CellFace.TextScale
    var onTap: ((DayPiece) -> Void)?

    /// 0 is the week, 1 is only today's place, close up.
    var closeUp: CGFloat = 0
    /// The day that `closeUp`, `loose` and `give` are about.
    var center = Weekday.thursday
    var loose: Loose?
    /// How far the neighbors of `center` move aside.
    var give: CGFloat = 0
    /// Without them it is a picture of a week, and nobody's own.
    var hasWords = true
    /// Only the tops, for a small picture.
    var isFlat = false
    /// While the week comes together: from 0, when no piece is there, to 1.
    var arrival: CGFloat = 1

    private let style = WeekLook.current
    private var tray: Bool { style == .tray && !isFlat }
    private var size: CGSize {
        var size = style.size(flat: isFlat)
        if style != .layered {
            size.height = mix(size.height, style == .classic ? 312 : 270, closeUp)
        }
        return size
    }
    /// A loose piece may hang over the edge.
    private static let overhang: CGFloat = 50

    var body: some View {
        GeometryReader { proxy in
            let place = style.middle(center)
            // Close up, the middle is between the place and the piece that hangs over it.
            let middle = CGPoint(
                x: place.x * closeUp,
                y: mix(
                    isFlat ? 0 : (tray ? 13 : style.depth / 2), place.y + (Snap.start.y + style.depth) / 2,
                    closeUp)
            )
            let scale = proxy.size.width / size.width * mix(1, style == .layered ? 1.2 : 0.9, closeUp)
            let origin = CGPoint(
                x: proxy.size.width / 2 - middle.x * scale, y: proxy.size.height / 2 - middle.y * scale)

            ZStack(alignment: .topLeading) {
                canvas(origin, scale) { draw($0) }
                    .shadow(color: .black.opacity(0.17), radius: 5 * scale, y: 5 * scale)
                ForEach(week.days) { day in
                    let isPlace = loose != nil && day.weekday == center
                    let face = CellFace(
                        day: day, tone: Palette.tone(day, look), showsTicks: !week.isOver, text: text,
                        detail: isPlace || !hasWords ? 0 : 1
                    )
                    .opacity(isPlace ? closeUp : opacity(day.weekday))
                    position(button(day, face), at: middleOf(day.weekday), origin, scale)
                        .accessibilitySortPriority(-Double(day.weekday.rawValue))
                }
                if let loose {
                    let at = CGPoint(x: place.x + loose.offset.x, y: place.y + loose.offset.y)
                    let tone = Palette.tone(loose.day, look)
                    canvas(origin, scale) { context in
                        var context = context
                        context.translateBy(x: at.x, y: at.y)
                        context.drawBody(center, tint: tone.face, signs: .both, look: look)
                        context.drawTop(center, face: tone.face, look: look)
                    }
                    .shadow(color: .black.opacity(0.22), radius: 5 * scale, y: 6 * scale)
                    position(
                        CellFace(
                            day: loose.day, tone: tone, showsTicks: false, text: text,
                            detail: hasWords ? 1 - closeUp : 0),
                        at: at, origin, scale)
                }
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .frame(maxWidth: style == .layered ? 400 : style == .tray ? 320 : 346)
    }

    @ViewBuilder private func button(_ day: DayPiece, _ face: some View) -> some View {
        if let onTap {
            Button {
                onTap(day)
            } label: {
                if style == .layered {
                    face.contentShape(Cell())
                } else {
                    face.contentShape(PuzzleTarget(day: day.weekday))
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows this day's piece")
        } else {
            face
        }
    }

    private func position(
        _ view: some View, at point: CGPoint, _ origin: CGPoint, _ scale: CGFloat
    ) -> some View {
        view.scaleEffect(x: scale, y: scale * Honeycomb.tilt)
            .position(x: origin.x + point.x * scale, y: origin.y + point.y * scale)
    }

    private func canvas(
        _ origin: CGPoint, _ scale: CGFloat, _ draw: @escaping (GraphicsContext) -> Void
    ) -> some View {
        let overhang = Self.overhang * scale
        return Canvas { context, _ in
            var context = context
            context.translateBy(x: origin.x + overhang, y: origin.y + overhang)
            context.scaleBy(x: scale, y: scale)
            draw(context)
        }
        .padding(-overhang)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func opacity(_ day: Weekday) -> CGFloat {
        (day == center ? 1 : 1 - closeUp) * Arrival(day, at: arrival).opacity
    }

    /// The neighbors move straight away from the middle day, and back.
    private func middleOf(_ day: Weekday) -> CGPoint {
        var at = style.middle(day)
        let coming = Arrival(day, at: arrival).offset
        at.x += coming.x
        at.y += coming.y
        guard give != 0, Honeycomb.neighbors(center).contains(day) else { return at }
        let from = style.middle(center)
        let step = give / (2 * Honeycomb.half)
        return CGPoint(x: at.x + (at.x - from.x) * step, y: at.y + (at.y - from.y) * step)
    }

    /// From back to front, so that a row covers the sides of the one behind it. In a row all
    /// tops come last, because a tab lies over the side of its neighbor.
    private func draw(_ context: GraphicsContext) {
        if tray && closeUp < 1 {
            var tray = context
            tray.opacity = (1 - closeUp) * Arrival(.monday, at: arrival).opacity
            tray.drawLayer { $0.weekTray(look: look) }
        }
        // In a puzzle the heads cross rows, so all seven sides go underneath.
        let rows =
            style == .layered
            ? (0..<3).map { row in
                week.days.filter { Honeycomb.row($0.weekday) == row }
            } : [week.days]
        for days in rows {
            for isTop in isFlat ? [true] : [false, true] {
                for day in days {
                    let opacity = opacity(day.weekday)
                    guard opacity > 0 else { continue }
                    var context = context
                    let at = middleOf(day.weekday)
                    context.translateBy(x: at.x, y: at.y)
                    context.opacity = opacity
                    if opacity < 1 {
                        // As one layer, or the parts would show through each other.
                        context.drawLayer { draw(day, isTop: isTop, $0) }
                    } else {
                        draw(day, isTop: isTop, context)
                    }
                }
            }
        }
    }

    private func draw(_ day: DayPiece, isTop: Bool, _ context: GraphicsContext) {
        let face = Palette.tone(day, look).face
        let isOpen = day.state == .today
        let kind = Palette.tone(day.kind).face
        if !isTop {
            let signs: GraphicsContext.Signs =
                switch day.weekday {
                // Close up, the piece above the place has them.
                case center where closeUp > 0.5: .none
                case .saturday: .sleep
                case .sunday: .food
                default: .none
                }
            context.drawBody(day.weekday, tint: isOpen ? kind : face, signs: signs, look: look)
        } else if isOpen {
            context.drawOpenTop(day.weekday, ring: kind, bottom: face, look: look)
        } else {
            context.drawTop(day.weekday, face: face, look: look)
        }
    }
}

func mix(_ a: CGFloat, _ b: CGFloat, _ share: CGFloat) -> CGFloat { a + (b - a) * share }

/// What is on the top of a cell: the day, the icon and the minutes.
struct CellFace: View {
    enum TextScale: Hashable {
        case normal(CGFloat)
        case largest

        /// The cells can't grow, so their text grows only a little. At the accessibility sizes a
        /// cell shows less, larger, and the screen lists the days below.
        init(_ size: DynamicTypeSize) {
            switch size {
            case ...DynamicTypeSize.large: self = .normal(1)
            case .xLarge: self = .normal(1.05)
            case .xxLarge: self = .normal(1.1)
            case .xxxLarge: self = .normal(1.14)
            default: self = .largest
            }
        }
    }

    let day: DayPiece
    let tone: Tone
    let showsTicks: Bool
    let text: TextScale
    /// 0 shows only a larger icon, for today's place close up.
    var detail: CGFloat = 1

    var body: some View {
        ZStack {
            if day.state != .skipped {
                CutIcon(icon: Icon(day.kind), ink: tone.ink)
                    .frame(width: iconWidth, height: iconWidth)
                    .offset(y: mix(day.state == .today && !puzzle ? 16 : 0, iconY, detail))
            }
            if detail > 0 { words.opacity(detail) }
        }
        .offset(x: puzzle ? PuzzleCut.week[day.weekday]?.inset ?? 0 : 0)
        .frame(width: 2 * Honeycomb.half, height: 2 * Honeycomb.radius)
        .foregroundStyle(tone.ink.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.spoken)
    }

    /// The cuts for the tabs are at the middle of the left edges, so the words keep to the middle.
    @ViewBuilder private var words: some View {
        HStack(spacing: dayFont * 0.22) {
            if showsTicks, day.state == .done, day.kind != .rest {
                Mark.tick.frame(width: dayFont * 0.76, height: dayFont * 0.76)
            }
            Text(day.state == .today ? "Today" : day.weekday.short)
                .font(.system(size: dayFont, weight: day.state == .today ? .bold : .semibold))
            if puzzle, text != .largest, day.insteadOf != nil {
                Mark.swap.frame(width: 11, height: 11)
            }
        }
        .fixedSize()
        .offset(x: puzzle ? 0 : isOpen ? 2 : 1, y: day.state == .skipped ? 0 : dayY)
        if let shownAmount {
            Text(shownAmount)
                .font(.system(size: 12.5 * factor, weight: .semibold).monospacedDigit())
                .fixedSize()
                .offset(x: puzzle ? 0 : isOpen ? 2 : 1, y: puzzle ? 24 : isOpen ? 24.5 : 26)
        }
        // With the largest text the day needs the whole width, and the list says it in words.
        if !puzzle, text != .largest, day.insteadOf != nil {
            Mark.swap.frame(width: 11, height: 11).offset(x: 32, y: -16)
        }
    }

    private var puzzle: Bool { WeekLook.current != .layered }
    private var factor: CGFloat {
        if case .normal(let factor) = text { factor } else { 1.45 }
    }
    private var shownAmount: String? {
        text == .largest || day.state == .skipped ? nil : day.amount
    }
    /// Today's ring takes some of the room.
    private var isOpen: Bool { day.state == .today }
    private var dayFont: CGFloat { (isOpen ? 12.8 : 13.5) * factor }
    private var dayY: CGFloat {
        if puzzle { return text == .largest ? -18 : -24 }
        return (text == .largest ? -20 : shownAmount == nil ? -23 : -26) + (isOpen ? 2.5 : 0)
    }
    private var iconWidth: CGFloat { mix(puzzle ? 38 : 46, iconSize, detail) }
    private var iconY: CGFloat {
        if text == .largest { return puzzle ? 10 : 14 }
        return shownAmount == nil ? 9 : isOpen && !puzzle ? 1 : 0
    }
    private var iconSize: CGFloat {
        if puzzle && shownAmount != nil { return factor > 1 ? 28 : 30 }
        return text == .largest ? 42 : shownAmount == nil ? 38 : isOpen ? 30 : 33
    }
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
