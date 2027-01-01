import SwiftUI

/// The week: seven pieces that fit together.
public struct WeekView: View {
    let week: WeekPiece
    let onTap: ((DayPiece) -> Void)?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize

    let isLanding: Bool

    public init(_ week: WeekPiece, isLanding: Bool = false, onTap: ((DayPiece) -> Void)? = nil) {
        self.week = week
        self.isLanding = isLanding
        self.onTap = onTap
    }

    public var body: some View {
        LandingBoard(
            board: Board(
                week: week, look: Look(scheme, contrast), text: CellFace.TextScale(textSize), onTap: onTap),
            time: isLanding ? 1 : 0
        )
        .frame(maxWidth: .infinity)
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

    public init() {}

    public var body: some View {
        Board(week: Self.week, look: Look(scheme, contrast), text: .normal(1), hasWords: false)
            .accessibilityHidden(true)
    }
}

/// One whole piece, larger than in the week.
public struct PieceView: View {
    let day: DayPiece

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    #if DEBUG
        @Environment(\.dynamicTypeSize) private var textSize
    #endif

    public init(_ day: DayPiece) { self.day = day }

    public var body: some View {
        let look = Look(scheme, contrast)
        let size = CGSize(width: 154, height: 164)
        Canvas { context, frame in
            let scale = frame.width / size.width
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: size.width / 2, y: (size.height - Honeycomb.depth) / 2)
            context.drawPiece(day, look: look)
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .shadow(color: .black.opacity(0.16), radius: 6, y: 6)
        #if DEBUG
            .overlay {
                if day.preview != nil {
                    GeometryReader { proxy in
                        CellFace(
                            day: day, tone: Palette.tone(day, look), showsTicks: false,
                            text: .init(textSize), hasWords: true, isFlat: false
                        )
                        .scaleEffect(proxy.size.width / size.width)
                        .position(x: proxy.size.width / 2, y: proxy.size.height * 0.48)
                    }
                }
            }
        #endif
        .accessibilityElement()
        .accessibilityLabel(day.spoken)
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
        #if DEBUG
            if day.preview?.isOpen == true {
                drawOpenDay(day.weekday, look: look)
                return
            }
        #endif
        puzzleSide(day.weekday, tint: tone.face)
        puzzleTop(day.weekday, tint: tone.face, look: look)
        #if DEBUG
            if day.preview != nil { return }
        #endif
        guard day.state != .skipped else { return }
        let size: CGFloat = 40
        let inset = PuzzleCut.week[day.weekday]?.inset ?? 0
        let icon = IconShape(day.kind).path(
            in: CGRect(x: inset - size / 2, y: -size / 2, width: size, height: size))
        let isLight = tone.ink.contrast(with: RGB(0)) > 7
        fill(
            icon.offsetBy(dx: 0, dy: 1.8),
            with: .color((isLight ? Color.black : .white).opacity(0.33)))
        fill(icon, with: .color(tone.ink.color))
    }
}
