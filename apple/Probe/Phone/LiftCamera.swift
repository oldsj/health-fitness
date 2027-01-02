import AVFoundation
import LiftFilm
import UIKit

/// Only the preview layer on the main actor shares the session. All changes
/// to its inputs, outputs, format and running state belong to LiftCamera.
final class LiftPreview: @unchecked Sendable {
    fileprivate let session = AVCaptureSession()

    @MainActor func attach(to layer: AVCaptureVideoPreviewLayer) {
        layer.session = session
        layer.videoGravity = .resizeAspect
        if let connection = layer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
            if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
        }
    }
}

actor LiftCamera {
    enum Problem: Error { case unavailable, rateUnavailable }

    private let require240: Bool

    /// Looks at the picture now and then until the recording starts, if somebody wants to know what it shows.
    private let looker: LiftLooker?

    init(require240: Bool, look: LiftLook? = nil) {
        self.require240 = require240
        looker = look.map(LiftLooker.init)
    }

    nonisolated var hints: AsyncStream<LiftHint>? { looker?.hints }

    nonisolated let preview = LiftPreview()
    private var session: AVCaptureSession { preview.session }
    private let output = AVCaptureMovieFileOutput()
    /// Kept here because the output doesn't promise to hold on to it.
    private var delegate: MovieDelegate?

    func run() throws -> Double {
        if session.inputs.isEmpty {
            try configure()
        }
        lookAround(true)
        if !session.isRunning { session.startRunning() }
        guard session.isRunning, let input = session.inputs.first as? AVCaptureDeviceInput else {
            throw Problem.unavailable
        }
        let size = input.device.activeFormat.formatDescription.dimensions
        return Double(size.height) / Double(size.width)
    }

    private func configure() throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        else { throw Problem.unavailable }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { throw Problem.unavailable }
        session.addInput(input)
        do {
            guard session.canAddOutput(output) else { throw Problem.unavailable }
            session.addOutput(output)
            try setRate(device)
            guard let video = output.connection(with: .video), video.isVideoRotationAngleSupported(90)
            else { throw Problem.unavailable }
            video.videoRotationAngle = 90
            if video.isVideoStabilizationSupported { video.preferredVideoStabilizationMode = .off }
            addLooker()
        } catch {
            if !session.outputs.isEmpty { session.removeOutput(output) }
            session.removeInput(input)
            throw error
        }
    }

    /// Only an extra: where it doesn't fit beside the recording, there is none.
    private func addLooker() {
        guard let looker, session.canAddOutput(looker.output) else { return }
        session.addOutput(looker.output)
        // As it comes, because turning each frame into another format would be a lot of work at 240 a second.
        let format = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        if looker.output.availableVideoPixelFormatTypes.contains(format), session.hardwareCost <= 1 {
            looker.output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        } else {
            session.removeOutput(looker.output)
        }
    }

    /// Off before a recording starts, so that nothing takes time from its frames.
    func lookAround(_ isOn: Bool) {
        guard let connection = looker?.output.connection(with: .video), connection.isEnabled != isOn
        else { return }
        connection.isEnabled = isOn
    }

    private func setRate(_ device: AVCaptureDevice) throws {
        // Only the test app may fall back to another rate.
        var best: (AVCaptureDevice.Format, CMTime)?
        var score = (preferred: 0, rate: 0.0, hd: 0, pixels: Int32(0))
        for format in device.formats {
            let size = format.formatDescription.dimensions
            let hd = size.width == 1920 && size.height == 1080
            for range in format.videoSupportedFrameRateRanges {
                let supports240 = range.minFrameRate <= 240 && range.maxFrameRate >= 240
                if require240 && !supports240 { continue }
                let preferred = hd && supports240
                let rank = (preferred ? 1 : 0, range.maxFrameRate, hd ? 1 : 0, size.width * size.height)
                if rank > score {
                    score = rank
                    let exact = preferred || require240
                    best = (format, exact ? CMTime(value: 1, timescale: 240) : range.minFrameDuration)
                }
            }
        }
        guard let (format, duration) = best else { throw Problem.rateUnavailable }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }

    func record() throws -> AsyncStream<MovieEvent> {
        guard session.isRunning, !session.isInterrupted, !output.isRecording else {
            throw Problem.unavailable
        }
        lookAround(false)
        let url = try LiftClips().newMovie()
        let (events, continuation) = AsyncStream.makeStream(of: MovieEvent.self)
        let delegate = MovieDelegate(continuation)
        self.delegate = delegate
        // A forgotten recording ends by itself, as a normal clip.
        output.maxRecordedDuration = CMTime(value: require240 ? 120 : 300, timescale: 1)
        output.startRecording(to: url, recordingDelegate: delegate)
        return events
    }

    func stopRecording() {
        if output.isRecording { output.stopRecording() }
    }

    func close() {
        stopRecording()
        if session.isRunning { session.stopRunning() }
    }

    /// Count encoded frames, including any gaps in elapsed video time.
    /// A requested or nominal frame rate can hide dropped frames.
    func frameRate(_ url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw Problem.unavailable
        }
        let duration = try await track.load(.timeRange).duration.seconds
        guard duration.isFinite, duration > 0 else { throw Problem.unavailable }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else { throw Problem.unavailable }
        let provider = reader.outputProvider(for: output)
        try reader.start()
        var count = 0
        while let buffer = try await provider.next() {
            count += buffer.sampleCount
        }
        guard count > 0, reader.status == .completed else { throw Problem.unavailable }
        return Double(count) / duration
    }
}

/// What the picture shows before a set, in words.
struct LiftHint: Equatable, Sendable {
    let text: String
    let isGood: Bool
}

/// Called on a queue of its own, and keeps nothing of the picture.
typealias LiftLook = @Sendable (CVPixelBuffer) -> LiftHint?

/// Two frames a second are enough to stand a phone up by.
private final class LiftLooker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let output = AVCaptureVideoDataOutput()
    let hints: AsyncStream<LiftHint>
    private let found: AsyncStream<LiftHint>.Continuation
    private let look: LiftLook
    /// Only used on the queue.
    private var last = CMTime.negativeInfinity

    init(_ look: @escaping LiftLook) {
        self.look = look
        (hints, found) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        super.init()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: DispatchQueue(label: "look", qos: .utility))
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        let time = sample.presentationTimeStamp
        guard !last.isNumeric || (time - last).seconds >= 0.5, let image = sample.imageBuffer else { return }
        last = time
        if let hint = look(image) { found.yield(hint) }
    }
}

enum MovieEvent: Sendable {
    case started
    case finished(URL)
    case failed
}

private final class MovieDelegate: NSObject, AVCaptureFileOutputRecordingDelegate {
    let events: AsyncStream<MovieEvent>.Continuation

    init(_ events: AsyncStream<MovieEvent>.Continuation) {
        self.events = events
    }

    func fileOutput(
        _ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
        from connections: [AVCaptureConnection]
    ) {
        events.yield(.started)
    }

    func fileOutput(
        _ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection],
        error: Error?
    ) {
        defer { events.finish() }
        let completed = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool
        guard error == nil || completed == true else {
            try? FileManager.default.removeItem(at: url)
            events.yield(.failed)
            return
        }
        if case .terminated = events.yield(.finished(url)) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
