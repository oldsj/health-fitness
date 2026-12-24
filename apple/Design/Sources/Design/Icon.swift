import SwiftUI

/// The pictures of the week, drawn for this app. Never SF Symbols, which mean other things.
public enum Icon: String, Hashable, Sendable, CaseIterable {
    case lift, easyRun, hardRun, longRun, ride, walk, rest
    case food, sleep

    public init(_ kind: PieceKind) {
        switch kind {
        case .lift: self = .lift
        case .easyRun: self = .easyRun
        case .hardRun: self = .hardRun
        case .longRun: self = .longRun
        case .ride: self = .ride
        case .walk: self = .walk
        case .rest: self = .rest
        }
    }
}

/// An icon as one solid shape. It keeps its proportions in any frame.
public struct IconShape: Shape {
    public let icon: Icon
    public init(_ icon: Icon) { self.icon = icon }
    public init(_ kind: PieceKind) { icon = Icon(kind) }

    public func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let scale = side / Drawing.grid
        return (Drawing.all[icon] ?? Path()).applying(
            CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2)
                .scaledBy(x: scale, y: scale))
    }

    public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        let size = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 24, height: 24))
        let side = min(size.width, size.height)
        return CGSize(width: side, height: side)
    }
}

/// The Objects icons of the mock-ups' icons.js, on their grid of 32. The path data and the
/// transforms are the same, so a new drawing can be pasted from a mock-up.
enum Drawing {
    static let grid: CGFloat = 32

    /// Each one is a single outline without overlaps, so it can be filled, faded or stroked.
    static let all: [Icon: Path] = Dictionary(
        uniqueKeysWithValues: Icon.allCases.map { ($0, draw($0)) })

    private static func draw(_ icon: Icon) -> Path {
        switch icon {
        case .lift:
            join(
                line("M3 16H29", 4), line("M8 8V24M24 8V24", 4.6), line("M3 12V20M29 12V20", 3.5)
            ).applying(turned(-34, x: 16, y: 16))
        case .easyRun:
            shoe
        case .hardRun:
            join(
                line("M2 10H8M3 16H6M2 22H5", 2.9),
                shoe.applying(
                    .init(scaleX: 0.71, y: 0.9)
                        .concatenating(turned(15, x: 12, y: 16))
                        .concatenating(.init(translationX: 10, y: 2))))
        case .ride:
            join(
                ring(7, 22, 5.1), ring(25, 22, 5.1),
                line("M7 22 12 12H20L15 22H7L12 12 10 8M7 8H13M25 22 20 6H25", 2.6))
        case .walk:
            join(
                foot.applying(turned(-10, x: 5, y: 12).concatenating(.init(translationX: 3, y: -1))),
                foot.applying(turned(10, x: 5, y: 12).concatenating(.init(translationX: 18, y: 6))))
        case .food:
            join(
                line("M4 4V12Q4 17 9 17T14 12V4M9 4V28", 2.65),
                fill("M26 3Q19 6 19 18L24 19V28Q26 31 28 28V5Q28 2 26 3Z"))
        // The owner saw the next three in docs/mockups/snap and hasn't confirmed them. Each stands by
        // itself, so another drawing can be pasted in from a mock-up's icons.js.
        case .longRun:
            join(
                shoe.applying(CGAffineTransform(translationX: 1, y: -4).scaledBy(x: 0.93, y: 0.87)),
                fill("M12 20H15L12 30H3ZM18 20H21L30 30H21Z"))
        case .rest:
            join(
                fill("M2 6Q5 2 8 6L15 16H27Q31 16 30 21H10Z"),
                line("M14 19L9 27M21 19L25 27M9 12H19", 3))
        case .sleep:
            join(
                fill("M23 3C9 3 9 23 25 22L29 21C26 29 15 33 7 26C-2 18 4 1 17 2Z"),
                fill("M23 5L25 10 30 12 25 14 23 19 21 14 16 12 21 10Z"))
        }
    }

    private static let shoe = join(
        fill(
            "M2 20V11Q2 8 5 9L9 12Q12 13 14 8L16 7 22 14 28 16Q31 17 30 20L23 21H12L8 20Z"
                + "M17 11L14 14 16 16 19 13ZM21 15 18 18 20 19 23 16Z"),
        line("M3 24H10L13 25H22L29 23", 2.7))
    private static let foot = fill(
        "M1 10Q-1 3 5 2Q11 2 10 9L8 16H2Z M2 19H8V21Q8 25 5 25T2 21Z")

    static func line(_ data: String, _ width: CGFloat) -> Path {
        read(data).strokedPath(StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
    /// Shapes inside a shape are holes.
    static func fill(_ data: String) -> Path {
        Path(read(data).cgPath.normalized(using: .evenOdd))
    }
    static func ring(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ width: CGFloat = 2.65) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
            .strokedPath(StrokeStyle(lineWidth: width))
    }
    static func join(_ parts: Path...) -> Path {
        parts.dropFirst().reduce(parts[0]) { $0.union($1) }
    }
    static func turned(_ degrees: CGFloat, x: CGFloat, y: CGFloat) -> CGAffineTransform {
        CGAffineTransform(translationX: x, y: y).rotated(by: degrees * .pi / 180)
            .translatedBy(x: -x, y: -y)
    }

    private static func read(_ data: String) -> Path {
        guard let path = readPath(data) else {
            assertionFailure("Can't read the path \(data)")
            return Path()
        }
        return path
    }
}
