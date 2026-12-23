import SwiftUI

/// Reads the path data of an SVG, so that a drawing can come from a mock-up as it is.
/// Only absolute commands, which is all the mock-ups use: M L H V C Q T Z.
/// Returns nil for anything else.
func readPath(_ data: String) -> Path? {
    var path = Path()
    var scan = Substring(data)
    var command: Character?
    var at = CGPoint.zero
    /// The last control point of a Q or T, which a T mirrors.
    var bend: CGPoint?

    func skipSpace() { scan = scan.drop { $0 == " " || $0 == "," || $0.isNewline } }
    func number() -> CGFloat? {
        skipSpace()
        var text = ""
        while let c = scan.first {
            let isSign = c == "-" && text.isEmpty
            let isPoint = c == "." && !text.contains(".")
            guard isSign || isPoint || ("0"..."9").contains(c) else { break }
            text.append(c)
            scan.removeFirst()
        }
        return Double(text).map { CGFloat($0) }
    }
    func point() -> CGPoint? {
        guard let x = number(), let y = number() else { return nil }
        return CGPoint(x: x, y: y)
    }

    while true {
        skipSpace()
        guard let next = scan.first else { return path }
        if next.isLetter {
            command = next
            scan.removeFirst()
        }
        var newBend: CGPoint?
        switch command {
        case "M":
            guard let p = point() else { return nil }
            path.move(to: p)
            at = p
            command = "L"
        case "L":
            guard let p = point() else { return nil }
            path.addLine(to: p)
            at = p
        case "H":
            guard let x = number() else { return nil }
            at.x = x
            path.addLine(to: at)
        case "V":
            guard let y = number() else { return nil }
            at.y = y
            path.addLine(to: at)
        case "C":
            guard let a = point(), let b = point(), let p = point() else { return nil }
            path.addCurve(to: p, control1: a, control2: b)
            at = p
        case "Q", "T":
            let mirrored = bend.map { CGPoint(x: 2 * at.x - $0.x, y: 2 * at.y - $0.y) } ?? at
            guard let control = command == "Q" ? point() : mirrored, let p = point() else { return nil }
            path.addQuadCurve(to: p, control: control)
            newBend = control
            at = p
        case "Z":
            path.closeSubpath()
            at = path.currentPoint ?? at
            command = nil
        default:
            return nil
        }
        bend = newBend
    }
}
