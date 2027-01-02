import AVFoundation

/// Measures the bar in a video filmed from the side. See docs/measuring.md.
///
/// It reads the file where it is, writes nothing and logs nothing. Each frame is gone as soon as its edges are found.
public enum BarVideo {
    /// The power cleans in a video.
    ///
    /// Throws a `BarError` with a plain reason if there is no number, or a `CancellationError` if the task was canceled.
    /// `progress` goes from 0 to 1, and isn't called on the main actor.
    public static func cleans(
        in video: AVAsset, setup: BarSetup = BarSetup(),
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> BarCleans {
        try await measure(video, setup, progress) { try $0.cleans() }
    }

    /// The reps in a video of a lift that starts at the top and is lowered first, such as a squat or a bench press.
    /// Otherwise the same as `cleans`.
    public static func lowered(
        in video: AVAsset, setup: BarSetup = BarSetup(),
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> BarLoweredSet {
        try await measure(video, setup, progress) { try $0.lowered() }
    }

    @concurrent
    private static func measure<Answer: Sendable>(
        _ video: AVAsset, _ setup: BarSetup, _ progress: @Sendable (Double) -> Void,
        _ answer: @Sendable (BarClip) throws -> Answer
    ) async throws -> Answer {
        do {
            let clip = try await read(video, setup, progress)
            return try answer(clip)
        } catch let error where error is BarError || error is CancellationError {
            throw error
        } catch {
            try Task.checkCancellation()
            #if os(iOS)
                // iOS takes the decoder away from an app that isn't in front.
                if (error as? AVError)?.code == .operationInterrupted { throw BarError.interrupted }
            #endif
            throw BarError.unreadable
        }
    }

    @concurrent
    private static func read(
        _ video: AVAsset, _ setup: BarSetup, _ progress: @Sendable (Double) -> Void
    ) async throws -> BarClip {
        guard let track = try await video.loadTracks(withMediaType: .video).first else {
            throw BarError.unreadable
        }
        let (size, transform, segments) = try await track.load(
            .naturalSize, .preferredTransform, .segments)
        let clip = try BarClip(setup: setup, turns: quarterTurns(transform))

        // A clip that plays a part of itself slower or faster. Its times aren't those of the camera.
        if segments.contains(where: { !$0.isEmpty && !$0.timeMapping.keepsTime }) {
            throw BarError.stretched
        }
        // Most clips that can't be used are refused here, before a frame is decoded.
        var times: [Double] = []
        try await samples(of: track, in: video, as: nil) { time, _ in times.append(time) }
        try checkBarTimes(times: times.sorted())

        // Finding the plate takes longer than decoding, so a few frames are looked at side by side.
        let most = min(max(ProcessInfo.processInfo.activeProcessorCount - 1, 1), 6)
        try await withThrowingTaskGroup(of: Void.self) { group in
            var (running, done) = (0, 0)
            try await samples(of: track, in: video, as: pixels(size)) { time, content in
                guard case .pixelBuffer(let image) = content else { throw BarError.unreadable }
                if running == most {
                    try await group.next()
                    running -= 1
                    done += 1
                    if done % 24 == 0 { progress(min(Double(done) / Double(times.count), 1)) }
                }
                group.addTask { try clip.add(image, time: time) }
                running += 1
            }
            try await group.waitForAll()
        }
        progress(1)
        return clip
    }

    /// Calls `use` with each sample and its time: as it is stored, or decoded with `settings` and in the order in which
    /// the frames were captured.
    private static func samples(
        of track: AVAssetTrack, in video: AVAsset, as settings: [String: any Sendable]?,
        use: (Double, CMSampleBuffer.DynamicContent) async throws -> Void
    ) async throws {
        let reader = try AVAssetReader(asset: video)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        let samples = reader.outputProvider(for: output)
        try reader.start()
        defer { reader.cancelReading() }
        while let sample = try await samples.next() {
            try Task.checkCancellation()
            if case .markerOnly = sample.content { continue }
            try await use(sample.outputPresentationTimeStamp.seconds, sample.content)
        }
        try Task.checkCancellation()
    }

    /// The decoder makes the frames smaller too, which is much faster than doing it afterward.
    private static func pixels(_ size: CGSize) -> [String: any Sendable] {
        var settings: [String: any Sendable] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            // A plate in an HDR video would look pale without this.
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        let scale = 960 / max(size.width, size.height)
        if scale < 1 {
            settings[kCVPixelBufferWidthKey as String] = Int((size.width * scale).rounded())
            settings[kCVPixelBufferHeightKey as String] = Int((size.height * scale).rounded())
        }
        return settings
    }

    /// The phone saves what its sensor sees, and beside it how to turn that. The Rust core turns the edges it finds, not
    /// the frames.
    private static func quarterTurns(_ transform: CGAffineTransform) throws -> UInt8 {
        guard transform.a * transform.d - transform.b * transform.c > 0 else { throw BarError.mirrored }
        let turns = Int((atan2(transform.b, transform.a) / (.pi / 2)).rounded())
        return UInt8((turns + 4) % 4)
    }
}

extension BarVideo {
    /// What one frame of the camera shows before a set: whether the plate is found, or what is in the way. Nothing of it
    /// is kept. `nil` for a picture that it can't read.
    public static func sight(in image: CVPixelBuffer) -> BarSight? {
        guard CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess
        else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        func plane(_ index: Int) -> (data: Data, row: UInt32)? {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(image, index) else { return nil }
            let row = CVPixelBufferGetBytesPerRowOfPlane(image, index)
            let count = row * CVPixelBufferGetHeightOfPlane(image, index)
            return (Data(bytesNoCopy: base, count: count, deallocator: .none), UInt32(row))
        }
        guard let bright = plane(0), let color = plane(1) else { return nil }
        return try? barSight(
            bright: bright.data, brightRow: bright.row, color: color.data, colorRow: color.row,
            width: UInt32(CVPixelBufferGetWidth(image)), height: UInt32(CVPixelBufferGetHeight(image)))
    }
}

extension BarError {
    static let unreadable = Self.NoNumber(reason: "Could not read the video.")
    static let stretched = Self.NoNumber(
        reason: "The video was slowed down or sped up. Use the unedited original.")
    static let mirrored = Self.NoNumber(reason: "The video is mirrored. Film with the camera on the back.")
    static let interrupted = Self.NoNumber(reason: "Measuring stopped. Keep the app open until it is done.")

    /// Why there is no number, for the user.
    public var reason: String {
        switch self {
        case .NoNumber(let reason): reason
        }
    }
}

extension CMTimeMapping {
    fileprivate var keepsTime: Bool {
        abs(source.duration.seconds - target.duration.seconds) <= 0.002 * source.duration.seconds
    }
}

extension BarClip {
    /// Lends the frame's memory to Rust for this call. Nothing is copied.
    fileprivate func add(_ image: CVReadOnlyPixelBuffer, time: Double) throws {
        try image.accessUnsafeRawPlaneBytes { planes in
            guard planes.count == 1, let (plane, bytes) = planes.first, let base = bytes.baseAddress else {
                throw BarError.unreadable
            }
            try add(
                pixels: Data(
                    bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: bytes.count,
                    deallocator: .none),
                width: UInt32(plane.size.width), height: UInt32(plane.size.height),
                bytesPerRow: UInt32(plane.bytesPerRow), time: time)
        }
    }
}
