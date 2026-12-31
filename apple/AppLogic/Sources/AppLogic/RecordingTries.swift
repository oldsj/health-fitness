/// Whether the recording of a lift that isn't running may be started again.
///
/// The watch has one session at a time for all of its apps, and nobody can ask whether another app has it: ours would
/// just end that workout. So it starts by itself only where the user can't have started one somewhere else.
public struct RecordingTries: Equatable, Sendable {
    public enum Failure: String, Sendable {
        /// The user doesn't let the app save workouts.
        case refused
        /// The watch was locked, or the app wasn't in front.
        case tooEarly
        case other
        /// It ran, and the system ended it, most likely for a workout of another app.
        case ended
    }

    /// When to try.
    public enum Moment: Sendable {
        /// The user logged a set.
        case set
        /// The app came back to the front.
        case front
        /// The user tapped "Try again".
        case asked
    }

    /// `nil` while nothing went wrong. A recording that ended in a long break didn't.
    public private(set) var failure: Failure?
    private var hasLeft = false

    public init() {}

    public mutating func failed(_ failure: Failure) { (self.failure, hasLeft) = (failure, false) }

    /// The app is in the background, so the user may start another one's workout.
    public mutating func left() { hasLeft = true }

    /// - Parameter isRefused: The user doesn't let the app save workouts, as of now.
    public func mayTry(_ moment: Moment, isRefused: Bool) -> Bool {
        guard !isRefused, failure != .ended else { return false }
        return switch moment {
        case .asked: true
        // They may have been in Settings for it, or have unlocked the watch.
        case .front: failure == .refused || failure == .tooEarly
        case .set: failure == nil || failure == .refused || failure == .tooEarly || !hasLeft
        }
    }
}
