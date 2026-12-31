#if DEBUG
    import AVFoundation
    import BarVideo
    import Design
    import Photos
    import ProbeLogic

    // `Design` has one too, and the package's name is also its main type, so it can't be written in front.
    import struct BarVideo.BarPoint

    /// What a video gave. With a `LoggedBarSet` it is all that saving a set needs.
    struct BarReading: Sendable {
        let shape: BarSet.Shape
        let reps: [BarSet.Rep]
        /// Frames a second.
        let rate: Double
        /// Degrees, looking up. From the phone's sensors, or worked out from the plate.
        let tilt: Double
        /// Degrees, positive if an upright slopes to the right in the picture. `nil` for a video from Photos.
        let lean: Double?
        /// The phone was bumped while it filmed, or nobody knows.
        let mayHaveMoved: Bool
        /// Only to look at now, and never saved.
        let still: BarStill?

        /// What makes this one rougher than others.
        var notes: [String] {
            var notes: [String] = []
            if lean == nil {
                notes.append(
                    "Nothing says how far the phone leaned in this video, so the sideways movement is rougher."
                )
            }
            if mayHaveMoved { notes.append("The phone may have moved while it filmed.") }
            if rate < 200 {
                notes.append(
                    "This video has \(Int(rate.rounded())) frames per second. At 240, the fastest moment is clearer."
                )
            }
            return notes
        }
    }

    /// One frame of the video, upright, and the plate's circle in it as parts of its width.
    struct BarStill: Sendable {
        /// Meters, of a full-size plate.
        static let plateRadius = 0.225

        let image: CGImage
        let x: Double
        let y: Double
        let radius: Double

        fileprivate init?(_ plate: BarPlate, in video: AVAsset) async {
            let frames = AVAssetImageGenerator(asset: video)
            frames.appliesPreferredTrackTransform = true
            frames.requestedTimeToleranceBefore = .zero
            frames.requestedTimeToleranceAfter = .zero
            frames.maximumSize = CGSize(width: 1200, height: 1200)
            let time = CMTime(seconds: plate.time, preferredTimescale: 240_000)
            guard let image = try? await frames.image(at: time).image else { return nil }
            self.image = image
            (x, y, radius) = (plate.x, plate.y, plate.radius)
        }
    }

    enum BarSource {
        /// A recording of ours, which is deleted however the reading ends.
        case recorded(URL?, LiftMovement?, gap: Bool)
        /// A video in Photos, which stays as it is. Without its ID it can't be found there.
        case photo(String?)
    }

    enum BarProgress: Sendable {
        case getting(Double)
        case measuring(Double)
    }

    /// Why there is no number, in words for the user.
    struct NoBarReading: Error {
        let reason: String
        var opensSettings = false
    }

    extension BarReading {
        /// Throws `NoBarReading` with a reason to show, or a `CancellationError`.
        static func read(
            _ source: BarSource, as shape: BarSet.Shape,
            progress: @escaping @Sendable (BarProgress) -> Void
        ) async throws -> BarReading {
            switch source {
            case .recorded(nil, _, _):
                throw NoBarReading(reason: "There is no recording. Film the set again.")
            case .recorded(let movie?, let movement, let gap):
                return try await LiftClips.using(movie) {
                    // A phone that leans to the right sees everything lean to the left.
                    try await read(
                        AVURLAsset(url: movie), as: shape, lean: movement.map { -$0.start.lean },
                        tilt: movement?.start.tilt, mayHaveMoved: gap || movement?.rough != false,
                        progress: progress)
                }
            case .photo(let id):
                let video = try await original(id) { progress(.getting($0)) }
                return try await read(
                    video, as: shape, lean: nil, tilt: nil, mayHaveMoved: false, progress: progress)
            }
        }

        private static func read(
            _ video: AVAsset, as shape: BarSet.Shape, lean: Double?, tilt: Double?, mayHaveMoved: Bool,
            progress: @escaping @Sendable (BarProgress) -> Void
        ) async throws -> BarReading {
            let setup = BarSetup(lean: lean, tilt: tilt)
            let measuring: @Sendable (Double) -> Void = { progress(.measuring($0)) }
            do {
                let (reps, rate, worked, plate): ([BarSet.Rep], Double, Double, BarPlate)
                switch shape {
                case .clean:
                    let answer = try await BarVideo.cleans(in: video, setup: setup, progress: measuring)
                    (reps, rate) = (answer.reps.map(BarSet.Rep.init), answer.rate)
                    (worked, plate) = (answer.tilt, answer.plate)
                case .loweredFirst:
                    let answer = try await BarVideo.lowered(in: video, setup: setup, progress: measuring)
                    (reps, rate) = (answer.reps.map(BarSet.Rep.init), answer.rate)
                    (worked, plate) = (answer.tilt, answer.plate)
                }
                let still = await BarStill(plate, in: video)
                return BarReading(
                    shape: shape, reps: reps, rate: rate, tilt: worked, lean: lean,
                    mayHaveMoved: mayHaveMoved,
                    still: still)
            } catch let error as BarError {
                throw NoBarReading(reason: error.reason)
            }
        }

        /// The video as the camera saved it. Photos hands out slow motion with its times stretched unless it is asked for
        /// the original, and only an app that may read the video can ask. Nothing is copied.
        private static func original(
            _ id: String?, progress: @escaping @Sendable (Double) -> Void
        ) async throws -> AVAsset {
            let access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            try Task.checkCancellation()
            guard access == .authorized || access == .limited else {
                throw NoBarReading(
                    reason:
                        "Training needs access to this video in Photos to read its real speed. Allow it in Settings, for all videos or only the ones you choose. Or film the set here.",
                    opensSettings: true)
            }
            guard let id,
                let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
            else {
                guard access == .limited else {
                    throw NoBarReading(reason: "This video isn’t in your photo library. Pick another one.")
                }
                throw NoBarReading(
                    reason:
                        "This video isn’t one of those that Training may read. Add it under Photos in Settings, then pick it again.",
                    opensSettings: true)
            }
            for try await step in request(asset) {
                switch step {
                case .progress(let part): progress(part)
                case .video(let video): return video
                }
            }
            try Task.checkCancellation()
            throw NoBarReading(reason: "Couldn’t get this video from Photos. Try again.")
        }

        /// Unchecked, because Photos makes the video for this request and only its one reader ever has it.
        private enum Step: @unchecked Sendable {
            case progress(Double)
            case video(AVAsset)
        }

        /// Ends the request if the task is canceled.
        private static func request(_ asset: PHAsset) -> AsyncThrowingStream<Step, any Error> {
            AsyncThrowingStream { steps in
                let options = PHVideoRequestOptions()
                options.version = .original
                options.deliveryMode = .highQualityFormat
                // It may be in iCloud only. Photos gets it, and keeps it for itself.
                options.isNetworkAccessAllowed = true
                options.progressHandler = { @Sendable part, _, _, _ in steps.yield(.progress(part)) }
                let id = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) {
                    @Sendable video, _, _ in
                    if let video {
                        steps.yield(.video(video))
                        steps.finish()
                    } else {
                        steps.finish(
                            throwing: NoBarReading(
                                reason:
                                    "Couldn’t get this video from Photos. If it is in iCloud, check your connection and try again."
                            ))
                    }
                }
                steps.onTermination = { reason in
                    if case .cancelled = reason { PHImageManager.default().cancelImageRequest(id) }
                }
            }
        }
    }

    extension BarSet.Rep {
        fileprivate init(_ rep: BarClean) {
            self.init(
                path: rep.path.map(\.drawn), peak: rep.peak.speed, average: rep.averageSpeed,
                top: rep.top.height,
                low: rep.caught.height, interrupted: rep.interrupted)
        }

        /// Heights are from where the rep began, so the bottom is below zero.
        fileprivate init(_ rep: BarLowered) {
            let path = rep.path.map(\.drawn)
            self.init(
                path: path, peak: rep.peak.speed, average: rep.averageSpeed, top: 0,
                low: path.map(\.height).min() ?? 0, interrupted: rep.interrupted, down: rep.down, up: rep.up)
        }
    }

    extension BarPoint {
        fileprivate var drawn: Design.BarPoint {
            Design.BarPoint(time: time, right: right, height: height, speed: speed)
        }
    }
#endif
