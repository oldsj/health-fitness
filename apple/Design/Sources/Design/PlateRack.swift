import SwiftUI

/// A plate seen from the side. Its size cues the weight, not the actual diameter of a bumper.
public struct PlateStamp: Sendable {
    public enum Paint: String, Sendable {
        case red, blue, yellow, green, white, black, gray, orange, pink, purple

        public var face: Color {
            let hex: UInt32 =
                switch self {
                case .red: 0xBC302E
                case .blue: 0x2159B9
                case .yellow: 0xFFCD35
                case .green: 0x137449
                case .white: 0xFAFAFA
                case .black: 0x181B1E
                case .gray: 0x626C77
                case .orange: 0xFF9B45
                case .pink: 0xAF2865
                case .purple: 0x7844AC
                }
            return RGB(hex).color
        }

        public var ink: Color {
            switch self {
            case .yellow, .orange, .white: RGB(0x171B20).color
            default: .white
            }
        }
    }

    public let label: String
    let size: Double
    let paint: Paint?

    public init(_ label: String, size: Double, paint: Paint?) {
        self.label = label
        self.size = min(1, max(0, size))
        self.paint = paint
    }
}

/// One sleeve of the bar. On the watch the flat stamps take the place of a single line of numbers.
public struct PlateRack: View {
    public enum Style { case full, small, line }
    private let plates: [PlateStamp]
    private let style: Style

    public init(_ plates: [PlateStamp], style: Style = .full) {
        self.plates = plates
        self.style = style
    }

    public var body: some View {
        HStack(spacing: style == .full ? 4 : 2) {
            if style != .line {
                metal.frame(width: style == .full ? 10 : 7, height: style == .full ? 31 : 20)
                    .padding(.leading, style == .full ? 15 : 7)
            }
            ForEach(plates.indices, id: \.self) { index in
                stamp(plates[index])
            }
            if style != .line { Color.clear.frame(width: style == .full ? 24 : 11, height: 1) }
        }
        .background {
            if style != .line { metal.frame(height: style == .full ? 14 : 8) }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(plates.map(\.label).joined(separator: " plus ") + " on each side")
    }

    private var metal: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(RGB(0xA9B2BD).color)
            .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(RGB(0x75818C).color) }
    }

    private func stamp(_ plate: PlateStamp) -> some View {
        let full = style == .full
        let height = (full ? 22.0 : 15.0) + (full ? 56.0 : 26.0) * pow(plate.size, 0.30)
        let shape = RoundedRectangle(cornerRadius: full ? 8 : 4)
        let paint = plate.paint ?? .gray
        return Text(plate.label)
            .font((full ? Font.body : .caption2).weight(.heavy).monospacedDigit())
            .tracking(-0.4)
            .foregroundStyle(paint.ink)
            .padding(.horizontal, full ? 5 : 3)
            .padding(.vertical, style == .line ? 0 : 3)
            .frame(
                minWidth: style == .line ? nil : max(full ? 34 : 23, height * 0.61),
                minHeight: style == .line ? nil : height
            )
            .background(paint.face, in: shape)
            .overlay {
                if full {
                    shape.strokeBorder(.white.opacity(0.18), lineWidth: 2).offset(y: 1)
                        .clipShape(shape)
                }
                shape.strokeBorder(.primary.opacity(0.42), lineWidth: 1)
            }
    }
}
