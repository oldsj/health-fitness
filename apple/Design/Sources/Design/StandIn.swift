import CoreText
import SwiftUI

/// TEMPORARY. Long run, mobility, rest and sleep are still being drawn, in
/// docs/mockups/foundation/. Until then each is its own name in a dashed frame, so nobody
/// takes it for the finished icon. To swap one, draw it in `Drawing.draw` from its path data.
/// When all four are there, delete this file.
enum StandIn {
    static func drawing(_ icon: Icon) -> Path {
        let word =
            switch icon {
            case .longRun: "Long"
            case .mobility: "Mob"
            case .sleep: "Sleep"
            default: "Rest"
            }
        let frame = Path(
            roundedRect: CGRect(x: 1, y: 6, width: 30, height: 20), cornerRadius: 5, style: .continuous
        ).strokedPath(StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [2.6, 3.4]))
        return Drawing.join(frame, letters(word, width: 24, height: 13, centerX: 16, centerY: 16))
    }

    private static func letters(
        _ word: String, width: CGFloat, height: CGFloat, centerX: CGFloat, centerY: CGFloat
    ) -> Path {
        let font =
            CTFontCreateUIFontForLanguage(.emphasizedSystem, 12, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, 12, nil)
        let text = NSAttributedString(
            string: word, attributes: [.init(kCTFontAttributeName as String): font])
        var path = Path()
        for run in CTLineGetGlyphRuns(CTLineCreateWithAttributedString(text)) as? [CTRun] ?? [] {
            for i in 0..<CTRunGetGlyphCount(run) {
                var glyph = CGGlyph()
                var origin = CGPoint.zero
                CTRunGetGlyphs(run, CFRange(location: i, length: 1), &glyph)
                CTRunGetPositions(run, CFRange(location: i, length: 1), &origin)
                // Letters are drawn upward, everything else here downward.
                let place = CGAffineTransform(translationX: origin.x, y: 0).scaledBy(x: 1, y: -1)
                if let outline = CTFontCreatePathForGlyph(font, glyph, nil) {
                    path.addPath(Path(outline), transform: place)
                }
            }
        }
        let box = path.boundingRect
        guard box.width > 0 else { return path }
        let scale = min(width / box.width, height / box.height)
        return path.applying(
            CGAffineTransform(translationX: centerX, y: centerY).scaledBy(x: scale, y: scale)
                .translatedBy(x: -box.midX, y: -box.midY))
    }
}
