import AppLogic
import CoreMotion
import Foundation
import OSLog
import Store

/// Records how the wrist moves during a lift, for the speed of the bar.
///
/// A lift only ever tells it what goes on, and never waits or asks: everything here happens on a queue of its own, and an
/// error ends up in the log. So nothing of it can hold up or change a set, the lift or its workout in Health.
@MainActor
final class WristMotion {
    /// Sends the files of these sets to the phone.
    var send: ([RecordID]) -> Void = { _ in }

    private let work = MotionWork()
    private var isCutting = false

    /// - Parameter lift: The one to record now. `nil` if there is none, or it isn't to be recorded.
    func record(_ lift: RecordID?, _ wish: MotionWish?) { work.record(lift, deletedAt: wish?.deletedAt) }

    /// Cuts the lifts that are over into sets, and sends those. Not during a lift.
    func cut(_ store: Store, _ file: LocalStateFile) {
        guard !isCutting, let due = try? MotionWork.folder.due(in: store, file, now: .now), !due.isEmpty
        else { return }
        isCutting = true
        work.cut(due) { [weak self] in
            Task { @MainActor in
                self?.isCutting = false
                self?.sendWhatIsLeft()
            }
        }
    }

    /// What hasn't arrived yet. Sending the same one twice does no harm.
    func sendWhatIsLeft() {
        let sets = MotionWork.folder.setsHere()
        if !sets.isEmpty { send(sets) }
    }
}

/// The sensor and the files. All of it is only ever touched on `queue`.
private final class MotionWork: @unchecked Sendable {
    static let folder = MotionFolder(in: DataFolder.url)

    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()
    private let sensor = CMMotionManager()
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "WristMotion", category: "WristMotion")
    private var lift: RecordID?
    private var writer: MotionWriter?
    private var deletedAt: Date?
    /// From the sensor's clock, which stands still while the watch sleeps, to the time of day.
    private var ahead: Double?
    #if DEBUG && targetEnvironment(simulator)
        private var invented: (any DispatchSourceTimer)?
    #endif

    func record(_ lift: RecordID?, deletedAt: Date?) {
        queue.addOperation { [self] in
            if let deletedAt, deletedAt != self.deletedAt {
                stop()
                do {
                    try Self.folder.removeAll(until: deletedAt)
                    self.deletedAt = deletedAt
                } catch { note("delete", error) }
            }
            guard lift != self.lift else { return }
            stop()
            if let lift { start(lift) }
        }
    }

    /// The watch may go to sleep right after the lift, so this asks for a moment more. Without it the next look goes on.
    func cut(_ due: [MotionDue], then: @escaping @Sendable () -> Void) {
        let cut = BlockOperation { [self] in
            for one in due {
                do { try Self.folder.cut(one) } catch { note("cut", error) }
            }
            Self.folder.trim(to: MotionFolder.mostOnWatch)
            then()
        }
        queue.addOperation(cut)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "The motion of a lift") { isExpired in
            if !isExpired { cut.waitUntilFinished() }
        }
    }

    private func start(_ lift: RecordID) {
        #if DEBUG && targetEnvironment(simulator)
            (self.lift, writer) = (lift, MotionWriter(Self.folder, lift))
            invent()
        #else
            guard sensor.isDeviceMotionAvailable else { return }
            (self.lift, writer, ahead) = (lift, MotionWriter(Self.folder, lift), nil)
            sensor.deviceMotionUpdateInterval = 0.01
            sensor.startDeviceMotionUpdates(to: queue) { [weak self] motion, error in
                if let motion { self?.keep(motion) } else if let error { self?.failed("sensor", error) }
            }
        #endif
    }

    private func stop() {
        sensor.stopDeviceMotionUpdates()
        #if DEBUG && targetEnvironment(simulator)
            invented?.cancel()
            invented = nil
        #endif
        do { try writer?.close() } catch { note("close", error) }
        (lift, writer) = (nil, nil)
    }

    private func keep(_ motion: CMDeviceMotion) {
        let now = Date.now.timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime
        // It stays the same from sample to sample, so that their distance is the sensor's own.
        if ahead.map({ abs($0 - now) > 0.25 }) ?? true { ahead = now }
        let (acceleration, gravity) = (motion.userAcceleration, motion.gravity)
        add(
            at: Date(timeIntervalSince1970: motion.timestamp + (ahead ?? now)),
            SIMD3(acceleration.x, acceleration.y, acceleration.z), SIMD3(gravity.x, gravity.y, gravity.z))
    }

    private func add(at date: Date, _ acceleration: SIMD3<Double>, _ gravity: SIMD3<Double>) {
        // Some can come after the end.
        guard let writer else { return }
        do { try writer.add(at: date, acceleration, gravity) } catch { failed("write", error) }
    }

    /// The lift goes on without. The next set tries again.
    private func failed(_ what: String, _ error: any Error) {
        note(what, error)
        stop()
    }

    /// Never anything of the lift.
    private func note(_ what: String, _ error: any Error) {
        let error = error as NSError
        logger.error(
            "\(what, privacy: .public): \(error.domain, privacy: .public) \(error.code, privacy: .public)")
    }

    #if DEBUG && targetEnvironment(simulator)
        /// A simulator has no sensor. An arm that goes up and down, to try what happens to the files.
        private func invent() {
            let timer = DispatchSource.makeTimerSource()
            timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                let now = Date.now
                queue.addOperation { [self] in
                    for index in 0..<10 {
                        let date = now.addingTimeInterval(Double(index) * 0.01 - 0.1)
                        let up = 0.2 * sin(date.timeIntervalSinceReferenceDate * 3)
                        add(at: date, SIMD3(0, 0, up), SIMD3(0, 0, -1))
                    }
                }
            }
            invented = timer
            timer.resume()
        }
    #endif
}
