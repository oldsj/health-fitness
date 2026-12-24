// Draws the icon of the main app: the honeycomb week seen from above, on dark blue.
//   swift tools/apple/icon.swift apple/App/Assets.xcassets/AppIcon.appiconset/icon.png
// No transparency and no text in the file, because App Store Connect refuses the first and the
// personal-data check the second.
import CoreGraphics
import Foundation
import ImageIO

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32) -> CGColor {
    CGColor(
        colorSpace: space,
        components: [
            CGFloat(hex >> 16 & 0xFF) / 255, CGFloat(hex >> 8 & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, 1,
        ])!
}

let context = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(color(0x14304F))
context.fill(CGRect(x: 0, y: 0, width: size, height: size))

// Rows of 2, 3 and 2, as in Honeycomb.swift, with the colors of Palette.swift. It all fits in the
// circle that the watch cuts out.
let radius: CGFloat = 150
let half = radius * 3.0.squareRoot() / 2
let cells: [(column: CGFloat, row: CGFloat, color: UInt32)] = [
    (-1, 1, 0xFFCA46), (1, 1, 0x60D6AD),
    (-2, 0, 0xBBA4FF), (0, 0, 0xFFFFFF), (2, 0, 0xFFCA46),
    (-1, -1, 0x50CED4), (1, -1, 0x80B9FF),
]
for cell in cells {
    let middle = CGPoint(
        x: CGFloat(size) / 2 + cell.column * half, y: CGFloat(size) / 2 + cell.row * 1.5 * radius)
    // A little smaller than its place, and the line around it rounds the corners.
    let drawn = radius - 26
    let path = CGMutablePath()
    path.addLines(
        between: (0..<6).map { corner in
            let angle = CGFloat.pi / 6 + CGFloat(corner) * .pi / 3
            return CGPoint(x: middle.x + drawn * cos(angle), y: middle.y + drawn * sin(angle))
        })
    path.closeSubpath()
    context.addPath(path)
    context.setFillColor(color(cell.color))
    context.setStrokeColor(color(cell.color))
    context.setLineWidth(28)
    context.setLineJoin(.round)
    context.drawPath(using: .fillStroke)
}

// ImageIO adds an eXIf part with the size, so keep only the parts that draw the picture.
let file = NSMutableData()
let output = CGImageDestinationCreateWithData(file, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(output, context.makeImage()!, nil)
guard CGImageDestinationFinalize(output) else { fatalError("The icon can't be written") }
let png = file as Data
var clean = png.prefix(8)
var at = 8
while at < png.count {
    let length = png[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
    let part = String(decoding: png[at + 4..<at + 8], as: UTF8.self)
    if ["IHDR", "sRGB", "IDAT", "IEND"].contains(part) { clean += png[at..<at + 12 + length] }
    at += 12 + length
}
try clean.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
