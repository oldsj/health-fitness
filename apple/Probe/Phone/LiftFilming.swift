import AVFoundation
import CoreMotion
import Photos
import ProbeLogic
import SwiftUI

@MainActor @Observable
final class LiftFilming {
    enum Phase: Equatable {
        case waiting, ready
        case countdown(Int)
        case starting, recording, finishing, result
    }

    let camera = LiftCamera()
    private let sensors = CMMotionManager()
    private var countdown: Task<Void, Never>?
    private var visible = false
    private var current: LiftAngles?
    private(set) var level: LiftLevel?
    private(set) var phase = Phase.waiting
    private(set) var aspect = 9.0 / 16
    private(set) var cameraMissing = false
    private(set) var motionMissing = false
    private(set) var motionGap = false
    private(set) var movement: LiftMovement?
    private(set) var rate: Double?
    private(set) var movie: URL?
    private(set) var saving = false
    private(set) var message: String?

    func open() async {
        visible = true
        guard phase == .waiting else { return }
        cameraMissing = false
        #if targetEnvironment(simulator)
            phase = .ready
        #else
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled, visible else { return }
            do {
                guard allowed else { throw LiftCamera.Problem.unavailable }
                aspect = try await camera.run()
                guard !Task.isCancelled, visible else { return }
                phase = .ready
            } catch {
                cameraMissing = true
            }
        #endif
    }

    func watchLevel() async {
        motionMissing = false
        #if targetEnvironment(simulator)
            var tick = 0.0
        #else
            guard sensors.isDeviceMotionAvailable else {
                loseMotion()
                return
            }
            sensors.deviceMotionUpdateInterval = 1.0 / 30
            sensors.startDeviceMotionUpdates()
            defer { sensors.stopDeviceMotionUpdates() }
            var last: TimeInterval?
            var missed = 0
        #endif
        while !Task.isCancelled {
            #if targetEnvironment(simulator)
                let lean = 0.045 * cos(tick)
                let tilt = 0.11 * sin(tick * 0.6)
                sample(LiftAngles(x: lean, y: -1, z: tilt))
                tick += 0.012
            #else
                if let motion = sensors.deviceMotion, motion.timestamp != last {
                    last = motion.timestamp
                    missed = 0
                    let g = motion.gravity
                    sample(LiftAngles(x: g.x, y: g.y, z: g.z))
                } else {
                    missed += 1
                    if missed == 30 { loseMotion() }
                }
            #endif
            try? await Task.sleep(for: .milliseconds(33))
        }
    }

    private func loseMotion() {
        if phase == .recording { motionGap = true }
        motionMissing = true
        level = nil
        current = nil
    }

    private func sample(_ angles: LiftAngles) {
        if motionMissing { motionMissing = false }
        current = angles
        if phase == .recording { movement?.measure(angles) }
        if var display = level {
            display.update(angles)
            level = display
        } else {
            level = LiftLevel(angles)
        }
    }

    func close(leaving: Bool) {
        visible = !leaving
        cancelCountdown()
        if phase == .ready { phase = .waiting }
        if phase == .recording { stop() }
        current = nil
        level = nil
        Task { await camera.close() }
        if leaving && !saving { deleteMovie() }
    }

    func cancelCountdown() {
        countdown?.cancel()
        countdown = nil
        if case .countdown = phase { phase = .ready }
    }

    func record() {
        guard phase == .ready else { return }
        message = nil
        phase = .countdown(5)
        let start = ContinuousClock.now
        countdown = Task {
            for seconds in (1...5).reversed() {
                guard !Task.isCancelled else { return }
                phase = .countdown(seconds)
                do {
                    try await Task.sleep(until: start + .seconds(6 - seconds), clock: .continuous)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            countdown = nil
            await begin()
        }
    }

    private func began() {
        movement = current.map(LiftMovement.init)
        motionGap = current == nil
        phase = .recording
    }

    private func begin() async {
        #if targetEnvironment(simulator)
            began()
        #else
            phase = .starting
            do {
                let events = try await camera.record()
                for await event in events {
                    switch event {
                    case .started:
                        began()
                    case .finished(let url):
                        phase = .finishing
                        await camera.close()
                        guard visible else {
                            try? FileManager.default.removeItem(at: url)
                            return
                        }
                        rate = try? await camera.frameRate(url)
                        movie = url
                        if !visible { deleteMovie() }
                        phase = .result
                    case .failed:
                        throw LiftCamera.Problem.unavailable
                    }
                }
            } catch {
                message = "Couldn’t record the video. Try again."
                // The session may have stopped too, so open it again.
                phase = .waiting
            }
        #endif
    }

    func stop() {
        guard phase == .recording else { return }
        #if targetEnvironment(simulator)
            phase = .result
        #else
            phase = .finishing
            Task { await camera.stopRecording() }
        #endif
    }

    func deleteMovie() {
        guard let movie else { return }
        do {
            try FileManager.default.removeItem(at: movie)
            self.movie = nil
            message = "Video deleted."
        } catch {
            message = "Couldn’t delete the video. Try again."
        }
    }

    func save() async {
        guard let movie, !saving else { return }
        saving = true
        defer {
            saving = false
            if !visible { deleteMovie() }
        }
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else {
            message = "Allow adding to Photos in Settings to save this video."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: movie, options: nil)
            }
            deleteMovie()
            if self.movie == nil { message = "Saved to Photos." }
        } catch {
            message = "Couldn’t save to Photos. Try again or delete the video."
        }
    }

    func again() {
        message = nil
        movement = nil
        motionGap = false
        rate = nil
        phase = .waiting
    }
}
