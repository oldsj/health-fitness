import SwiftUI

/// A color that can be mixed and measured, because sides, edges and inks come from the face.
struct RGB: Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(_ hex: UInt32) {
        red = Double(hex >> 16 & 0xFF) / 255
        green = Double(hex >> 8 & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    func mixed(with other: RGB, _ share: Double) -> RGB {
        var result = self
        result.red += (other.red - red) * share
        result.green += (other.green - green) * share
        result.blue += (other.blue - blue) * share
        return result
    }
    func lighter(_ share: Double) -> RGB { mixed(with: RGB(0xFFFFFF), share) }
    func darker(_ share: Double) -> RGB { mixed(with: RGB(0x0B1925), share) }

    /// As in WCAG 2: 1 is no contrast, 21 is black on white.
    func contrast(with other: RGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
    private var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

/// What a cell is painted with.
struct Tone: Hashable, Sendable {
    var face: RGB
    var ink: RGB
}

/// The settings of the device that change a color.
struct Look: Hashable, Sendable {
    var isDark: Bool
    var hasMoreContrast: Bool

    init(isDark: Bool, hasMoreContrast: Bool = false) {
        self.isDark = isDark
        self.hasMoreContrast = hasMoreContrast
    }
    init(_ scheme: ColorScheme, _ contrast: ColorSchemeContrast) {
        self.init(isDark: scheme == .dark, hasMoreContrast: contrast == .increased)
    }
}

extension PieceKind {
    /// For a button or a line that belongs to this day.
    public var color: Color { Palette.tone(self).face.color }
    /// Text and icons on `color`.
    public var ink: Color { Palette.tone(self).ink.color }

    /// Chart marks sit directly on paper, so they need more contrast than the face of a piece.
    public var chartMark: SurfaceStyle {
        switch self {
        case .lift: .init(light: 0xD9A000, dark: 0xC49300)
        case .easyRun: .init(light: 0x12876A, dark: 0x14A07F)
        case .hardRun: .init(light: 0xD8481F, dark: 0xD8481F)
        case .longRun: .init(light: 0x2F6FD0, dark: 0x4C8AE8)
        default: .quietText
        }
    }
}

enum Palette {
    /// The color of a kind is the same in light and dark. It says what kind of day it is.
    static func tone(_ kind: PieceKind) -> Tone {
        switch kind {
        case .lift: Tone(face: RGB(0xFFCA46), ink: RGB(0x583800))
        case .easyRun: Tone(face: RGB(0x60D6AD), ink: RGB(0x094934))
        case .hardRun: Tone(face: RGB(0xFF895D), ink: RGB(0x722407))
        case .longRun: Tone(face: RGB(0x80B9FF), ink: RGB(0x103C79))
        case .ride: Tone(face: RGB(0x50CED4), ink: RGB(0x06454C))
        case .walk: Tone(face: RGB(0xBBA4FF), ink: RGB(0x40237A))
        case .rest: Tone(face: RGB(0xBBCCE1), ink: RGB(0x293F61))
        }
    }

    static func tone(_ day: DayPiece, _ look: Look) -> Tone {
        var tone: Tone
        switch day.state {
        case .done:
            tone = self.tone(day.kind)
        case .today:
            // The bottom of the open place. The ring around it has the color of the kind.
            let kind = self.tone(day.kind)
            tone =
                look.isDark
                ? Tone(face: RGB(0x171D23), ink: kind.face)
                : Tone(face: kind.face.lighter(0.72), ink: kind.ink)
        case .planned:
            tone =
                look.isDark
                ? Tone(face: RGB(0x394550), ink: RGB(0xD5DFE7))
                : Tone(face: RGB(0xE0E6EB), ink: RGB(0x526271))
        case .skipped:
            tone =
                look.isDark
                ? Tone(face: RGB(0x55636E), ink: RGB(0xF3F6F8))
                : Tone(face: RGB(0xCBD3D8), ink: RGB(0x3C4B55))
        }
        if look.hasMoreContrast {
            let isLightInk = tone.ink.contrast(with: RGB(0)) > tone.face.contrast(with: RGB(0))
            tone.ink = isLightInk ? tone.ink.lighter(0.7) : tone.ink.darker(0.75)
        }
        return tone
    }

    /// Sleep and food, under every cell. The same every day.
    static func layer(_ icon: Icon, _ look: Look) -> Tone {
        var tone =
            switch (icon == .sleep, look.isDark) {
            case (true, false): Tone(face: RGB(0xBAC5E5), ink: RGB(0x2B3D69))
            case (true, true): Tone(face: RGB(0x485680), ink: RGB(0xE3E9FF))
            case (false, false): Tone(face: RGB(0xA8CEC6), ink: RGB(0x184A43))
            case (false, true): Tone(face: RGB(0x305E59), ink: RGB(0xD3FFF5))
            }
        if look.hasMoreContrast { tone.ink = look.isDark ? tone.ink.lighter(0.7) : tone.ink.darker(0.75) }
        return tone
    }
}

/// The colors around the picture. Use them like any other style: `.foregroundStyle(.quietText)`.
public struct SurfaceStyle: ShapeStyle, Hashable, Sendable {
    let light: RGB
    let dark: RGB
    /// With Increase Contrast.
    let strongLight: RGB
    let strongDark: RGB

    init(light: UInt32, dark: UInt32, strongLight: UInt32? = nil, strongDark: UInt32? = nil) {
        self.light = RGB(light)
        self.dark = RGB(dark)
        self.strongLight = RGB(strongLight ?? light)
        self.strongDark = RGB(strongDark ?? dark)
    }

    public func resolve(in environment: EnvironmentValues) -> Color {
        let look = Look(environment.colorScheme, environment.colorSchemeContrast)
        return
            (look.isDark
            ? (look.hasMoreContrast ? strongDark : dark)
            : (look.hasMoreContrast ? strongLight : light)).color
    }
}

extension ShapeStyle where Self == SurfaceStyle {
    /// The background of a screen.
    public static var paper: SurfaceStyle { .init(light: 0xFCFCFA, dark: 0x101316, strongDark: 0) }
    /// Text, and the fill of the main button.
    public static var mainText: SurfaceStyle {
        .init(light: 0x171B20, dark: 0xF6F7FA, strongLight: 0, strongDark: 0xFFFFFF)
    }
    /// Behind a note or a control.
    public static var quietFill: SurfaceStyle { .init(light: 0xF0F2F4, dark: 0x1B2025) }
    /// Only for "stop and see someone" and emergencies.
    public static var stop: SurfaceStyle { .init(light: 0xB3261E, dark: 0xFF8A80) }
    /// Second lines.
    public static var quietText: SurfaceStyle {
        .init(light: 0x555F68, dark: 0xACB8C3, strongLight: 0x2F373E, strongDark: 0xDCE4EB)
    }
}
