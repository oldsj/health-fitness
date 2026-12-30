import SwiftUI

/// The week: seven pieces that fit together.
public struct WeekView: View {
    let week: WeekPiece
    let onTap: ((DayPiece) -> Void)?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize

    /// With `onTap` each day is a button. Show its `PieceView` then, because in the week the
    /// front rows hide what is under the back ones.
    public init(_ week: WeekPiece, onTap: ((DayPiece) -> Void)? = nil) {
        self.week = week
        self.onTap = onTap
    }

    public var body: some View {
        Board(week: week, look: Look(scheme, contrast), text: CellFace.TextScale(textSize), onTap: onTap)
            .frame(maxWidth: WeekLook.current == .layered ? nil : .infinity)
            .accessibilityElement(children: .contain)
    }
}

/// A week with only its icons and one piece about to go in, for a page that is about no week in particular.
public struct WeekCover: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// The week that the examples use.
    private static let week = WeekPiece(
        days: zip(Weekday.allCases, [.lift, .easyRun, .rest, .hardRun, .lift, .rest, .longRun]).map {
            DayPiece($0, $1, state: $0 == .tuesday ? .today : .done)
        })
    /// Where the piece hangs in the middle of `Snap`.
    private static let piece = Board.Loose(
        day: DayPiece(.tuesday, .easyRun, state: .done), offset: CGPoint(x: 24, y: -43))

    public init() {}

    public var body: some View {
        Board(
            week: Self.week, look: Look(scheme, contrast), text: .normal(1), center: .tuesday,
            loose: Self.piece, hasWords: false
        )
        // It hangs over the edge.
        .padding(.top, 38)
        .accessibilityHidden(true)
    }
}

/// One whole piece, larger than in the week.
public struct PieceView: View {
    let day: DayPiece

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ day: DayPiece) { self.day = day }

    public var body: some View {
        let look = Look(scheme, contrast)
        // Today's own piece has its color, wherever it is.
        let piece = day.state == .today ? day.done : day
        let style = WeekLook.current
        let size = style == .layered ? CGSize(width: 122, height: 152) : CGSize(width: 154, height: 164)
        Canvas { context, frame in
            let scale = frame.width / size.width
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: size.width / 2, y: (size.height - style.depth) / 2)
            context.drawPiece(piece, look: look)
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .shadow(color: .black.opacity(0.16), radius: 6, y: 6)
        .accessibilityElement()
        .accessibilityLabel(day.spoken)
    }
}

/// Names the two layers that every piece stands on.
public struct LayerKey: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init() {}

    public var body: some View {
        if WeekLook.current == .layered {
            ViewThatFits {
                HStack(spacing: 22) { names }
                VStack(alignment: .leading, spacing: 12) { names }
            }
        }
    }

    @ViewBuilder private var names: some View {
        name(.sleep, "Sleep")
        name(.food, "Food")
    }

    private func name(_ icon: Icon, _ text: String) -> some View {
        let tone = Palette.layer(icon, Look(scheme, contrast))
        return HStack(spacing: 8) {
            IconShape(icon).fill(tone.ink.color).padding(5).frame(width: 30, height: 30)
                .background(tone.face.color, in: .rect(cornerRadius: 8))
                .accessibilityHidden(true)
            Text(text).font(.subheadline.weight(.medium)).foregroundStyle(.mainText)
        }
    }
}

extension DayPiece {
    var done: DayPiece {
        var day = self
        day.state = .done
        return day
    }
}

extension GraphicsContext {
    /// A whole loose piece with its icon, around the middle of its top.
    func drawPiece(_ day: DayPiece, look: Look) {
        let tone = Palette.tone(day, look)
        drawBody(day.weekday, tint: tone.face, signs: .both, look: look)
        drawTop(day.weekday, face: tone.face, look: look)
        guard day.state != .skipped else { return }
        let size: CGFloat = 40
        let inset = WeekLook.current == .layered ? 0 : PuzzleCut.week[day.weekday]?.inset ?? 0
        let icon = IconShape(day.kind).path(
            in: CGRect(x: inset - size / 2, y: -size / 2, width: size, height: size))
        let flat = CGAffineTransform(scaleX: 1, y: Honeycomb.tilt)
        let isLight = tone.ink.contrast(with: RGB(0)) > 7
        fill(
            icon.applying(flat.translatedBy(x: 0, y: 1.8)),
            with: .color((isLight ? Color.black : .white).opacity(0.33)))
        fill(icon.applying(flat), with: .color(tone.ink.color))
    }
}
