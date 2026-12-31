import AVFoundation
import BarVideo
import Testing

/// Draws a clean, saves it as a phone would, lying on its side at 240 frames a second, and measures it through Rust.
@Test func aDrawnCleanComesBackWithItsNumbers() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "clean-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: file) }
    try await draw(to: file)

    let answer = try await BarVideo.cleans(in: AVURLAsset(url: file), setup: BarSetup(lean: 0))
    #expect(abs(answer.rate - 240) < 0.5)
    #expect(answer.reps.count == 1)
    let rep = try #require(answer.reps.first)
    // Drawn 1100 from the top and in the middle of a picture that is 720 wide.
    #expect(abs(answer.plate.x - 0.5) < 0.005)
    #expect(abs(answer.plate.y - 1100 / 720) < 0.005)
    #expect(abs(answer.plate.radius - 0.2) < 0.005)
    #expect(abs(rep.peak.speed - 2.5) < 0.05)
    #expect(abs(rep.top.height - (Drawn.radius + 1.2)) < 0.01)
    #expect(abs(rep.caught.height - (Drawn.radius + 1.08)) < 0.01)
    #expect(abs(rep.lifterRight.nearKnees - 0.05) < 0.01)
    #expect(abs(rep.lifterLeft.nearKnees + 0.025) < 0.01)
    let drawn = stride(from: 0, through: 1.6, by: 0.001).map(Drawn.place)
    for point in rep.path {
        let off = drawn.map { hypot($0.x - point.right, $0.y + Drawn.radius - point.height) }.min()
        #expect(try #require(off) < 0.01)
    }

    // The same clip in slow motion, still at 120 frames a second. No number, but a reason.
    let slow = AVMutableComposition()
    let whole = try await CMTimeRange(start: .zero, duration: AVURLAsset(url: file).load(.duration))
    try await slow.insertTimeRange(whole, of: AVURLAsset(url: file), at: .zero)
    slow.scaleTimeRange(whole, toDuration: CMTimeMultiply(whole.duration, multiplier: 2))
    let refused = await #expect(throws: BarError.self) { try await BarVideo.cleans(in: slow) }
    #expect(refused?.reason.contains("original") == true)
}

/// Meters and seconds, from where the plate rests on the floor.
private enum Drawn {
    static let radius = 0.225

    static func place(_ time: Double) -> (x: Double, y: Double) {
        let pull = min(max((time - 0.15) / 0.9, 0), 1)
        let sink = min(max((time - 1.05) / 0.3, 0), 1)
        // The fastest is 1.875 × 1.2 m ÷ 0.9 s, in the middle.
        let rise = pull * pull * pull * (10 - 15 * pull + 6 * pull * pull)
        return (0.05 * sin(.pi * min(rise / 0.55, 1)), 1.2 * rise - 0.12 * (1 - cos(.pi * sink)) / 2)
    }
}

private func draw(to file: URL) async throws {
    let (width, height, scale) = (1280, 720, 640.0)
    let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
    let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
    // A quarter turn to the right makes it stand upright.
    input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0)
    let frames = writer.inputPixelBufferReceiver(
        for: input,
        pixelBufferAttributes: CVPixelBufferCreationAttributes(
            pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
            size: CVImageSize(width: width, height: height)))
    try writer.start()
    writer.startSession(atSourceTime: .zero)
    let pool = try #require(frames.pixelBufferPool)
    for frame in 0..<390 {
        let (x, y) = Drawn.place(Double(frame) / 240)
        var pixels = try pool.makeMutablePixelBuffer()
        pixels.accessUnsafeMutableRawPlaneBytes { planes in
            let plane = planes[0]
            let canvas = CGContext(
                data: plane.bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: plane.properties.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue)
            guard let canvas else { return }
            canvas.setFillColor(red: 0.55, green: 0.55, blue: 0.55, alpha: 1)
            canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
            // Up in the picture is to the left as it is stored, and right is up.
            let middle = CGPoint(x: 1100 - y * scale, y: 360 + x * scale)
            canvas.setFillColor(red: 0.85, green: 0.45, blue: 0.05, alpha: 1)
            let size = 2 * Drawn.radius * scale
            canvas.fillEllipse(
                in: CGRect(x: middle.x - size / 2, y: middle.y - size / 2, width: size, height: size))
        }
        try await frames.append(
            CVReadOnlyPixelBuffer(pixels), with: CMTime(value: CMTimeValue(frame), timescale: 240))
    }
    frames.finish()
    await writer.finishWriting()
}
