import SwiftUI

/// The same table on Today and Plan, including room for a piece outside any edge.
struct Board: View {
    var week: WeekPiece
    var look: Look
    var text: CellFace.TextScale
    var onTap: ((DayPiece) -> Void)?
    var hasWords = true
    var isFlat = false
    /// The opening brings in all seven pieces. Saving moves just today's.
    var arrival: CGFloat = 1
    var drop: CGFloat = 0

    private var size: CGSize {
        #if DEBUG
            if week.days.first?.preview != nil { return CGSize(width: 318, height: 350) }
        #endif
        if isFlat && week.today == nil { return CGSize(width: 308, height: 340) }
        return CGSize(width: 410, height: 390)
    }

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / size.width
            let origin = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let today = week.today?.weekday
            let snap = today.map { Snap($0, at: drop) }
            ZStack(alignment: .topLeading) {
                if let today, snap?.isIn == false {
                    gap(today, scale: scale, origin: origin)
                }
                // Every side is below every face, even where the knobs cross rows.
                Canvas { context, _ in
                    context.translateBy(x: origin.x, y: origin.y)
                    context.scaleBy(x: scale, y: scale)
                    for top in isFlat ? [true] : [false, true] {
                        for day in week.days {
                            if day.weekday == today && snap?.isIn == false { continue }
                            let at = position(day.weekday, today, snap)
                            var cell = context
                            cell.opacity = Arrival(day.weekday, at: arrival).opacity
                            cell.translateBy(x: at.x, y: at.y)
                            paint(day, top: top, in: cell)
                        }
                    }
                }
                .shadow(color: .black.opacity(isFlat ? 0 : 0.17), radius: 5 * scale, y: 5 * scale)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                ForEach(week.days) { day in
                    let loose = day.weekday == today && snap?.isIn == false
                    let at = position(day.weekday, today, snap)
                    let shown = day.state == .today && !loose ? day.done : day
                    button(shown) {
                        CellFace(
                            day: shown, tone: Palette.tone(shown, look), showsTicks: !week.isOver,
                            text: text, hasWords: hasWords, isFlat: isFlat
                        )
                        .background {
                            if loose { loosePiece(day) }
                        }
                    }
                    .rotationEffect(loose ? snap?.angle ?? .zero : .zero)
                    .scaleEffect(scale)
                    .position(x: origin.x + at.x * scale, y: origin.y + at.y * scale)
                    .opacity(Arrival(day.weekday, at: arrival).opacity)
                    .zIndex(loose ? 1 : 0)
                    .accessibilitySortPriority(-Double(day.weekday.rawValue))
                }
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .frame(maxWidth: 400)
    }

    /// In the middle, the six neighbors cut out the whole opening. On the perimeter a
    /// broken line continues the missing outside edge. There is no face under the piece.
    @ViewBuilder private func gap(_ day: Weekday, scale: CGFloat, origin: CGPoint) -> some View {
        let at = Honeycomb.middle(day)
        let cut = PuzzleTarget(day: day)
        cut.stroke(
            style: StrokeStyle(
                lineWidth: look.hasMoreContrast || isFlat ? 3 : 1.6, lineCap: .round, dash: [4, 5])
        )
        .foregroundStyle(.quietText.opacity(day == .thursday ? 0 : 0.7))
        .frame(width: 2 * Honeycomb.half, height: 128)
        .contentShape(cut)
        .onTapGesture { if let today = week.today { onTap?(today) } }
        .allowsHitTesting(onTap != nil)
        .accessibilityHidden(true)
        .scaleEffect(scale)
        .position(x: origin.x + at.x * scale, y: origin.y + at.y * scale)
        .opacity(Arrival(day, at: arrival).opacity)
    }

    @ViewBuilder private func button(_ day: DayPiece, @ViewBuilder face: () -> some View) -> some View {
        if let onTap {
            Button {
                onTap(day)
            } label: {
                face().contentShape(PuzzleTarget(day: day.weekday))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows this day's piece")
        } else {
            face()
        }
    }

    private func position(_ day: Weekday, _ today: Weekday?, _ snap: Snap?) -> CGPoint {
        var at = Honeycomb.middle(day)
        let coming = Arrival(day, at: arrival).offset
        at.x += coming.x
        at.y += coming.y
        if let today, let snap {
            if day == today {
                at.x += snap.offset.x
                at.y += snap.offset.y
            } else if snap.give > 0, Honeycomb.neighbors(today).contains(day) {
                let from = Honeycomb.middle(today)
                let step = snap.give / Honeycomb.rise
                at.x += (at.x - from.x) * step
                at.y += (at.y - from.y) * step
            }
        }
        return at
    }

    private func loosePiece(_ day: DayPiece) -> some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            if !isFlat { paint(day, top: false, in: context) }
            paint(day, top: true, in: context)
        }
        .frame(width: 154, height: 150)
        .shadow(color: .black.opacity(isFlat ? 0 : 0.27), radius: 8, y: 9)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func paint(_ day: DayPiece, top: Bool, in context: GraphicsContext) {
        #if DEBUG
            if day.preview?.isOpen == true {
                if !top { context.drawOpenDay(day.weekday, look: look) }
                return
            }
        #endif
        let face = Palette.tone(day, look).face
        if !top {
            context.puzzleSide(day.weekday, tint: face)
        } else if isFlat, let path = PuzzleCut.week[day.weekday]?.top {
            context.fill(path, with: .color(face.color))
        } else {
            context.puzzleTop(day.weekday, tint: face, look: look)
        }
    }
}

#if DEBUG
    extension GraphicsContext {
        func drawOpenDay(_ day: Weekday, look: Look) {
            guard let path = PuzzleCut.week[day]?.outline else { return }
            stroke(
                path, with: .color(.secondary),
                style: StrokeStyle(lineWidth: look.hasMoreContrast ? 3 : 1.6, dash: [4, 5]))
        }
    }
#endif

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
    let hasWords: Bool
    let isFlat: Bool

    private var hasIcon: Bool {
        #if DEBUG
            if day.preview?.isOpen == true { return false }
        #endif
        return day.state != .skipped
    }

    var body: some View {
        ZStack {
            if hasIcon {
                Group {
                    if isFlat {
                        IconShape(day.kind).fill(tone.ink.color)
                    } else {
                        CutIcon(icon: Icon(day.kind), ink: tone.ink)
                    }
                }
                .frame(width: iconSize, height: iconSize)
                .offset(y: !hasWords ? 0 : text == .largest ? 12 : shownAmount == nil ? 9 : 0)
            }
            if hasWords { words }
        }
        .offset(x: PuzzleCut.week[day.weekday]?.inset ?? 0)
        .frame(width: 2 * Honeycomb.half, height: 128)
        .foregroundStyle(tone.ink.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.spoken)
    }

    @ViewBuilder private var words: some View {
        HStack(spacing: 3) {
            if showsTicks, day.state == .done, day.kind != .rest {
                Mark.tick.frame(width: 11, height: 11)
            }
            Text(day.weekday.short)
                .font(.system(size: 15 * factor, weight: day.state == .today ? .bold : .semibold))
            if text != .largest, day.insteadOf != nil, day.state != .skipped {
                Mark.swap.frame(width: 11, height: 11)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(width: 65)
        .offset(y: !hasIcon ? 0 : text == .largest ? -18 : -23)
        if let shownAmount {
            Text(shownAmount)
                .font(.system(size: 14 * factor, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 65)
                .offset(y: 23)
        }
    }

    private var factor: CGFloat {
        if case .normal(let factor) = text { factor } else { 1.38 }
    }
    private var shownAmount: String? {
        text == .largest || day.state == .skipped ? nil : day.amount
    }
    private var iconSize: CGFloat {
        if !hasWords { return isFlat ? 48 : 42 }
        if shownAmount != nil { return factor > 1 ? 26 : 28 }
        return text == .largest ? 38 : 36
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
