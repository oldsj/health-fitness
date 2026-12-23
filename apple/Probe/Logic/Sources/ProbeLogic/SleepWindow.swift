import Foundation

/// The longest stretch of sleep in a list of asleep segments. A gap of more than two hours
/// starts a new stretch. Good enough for counting: the real night rules come in step 8.
public func sleepWindow(asleep segments: [DateInterval]) -> DateInterval? {
    var stretches: [DateInterval] = []
    for segment in segments.sorted(by: { $0.start < $1.start }) {
        if let last = stretches.last, segment.start.timeIntervalSince(last.end) <= 2 * 3600 {
            stretches[stretches.count - 1].end = max(last.end, segment.end)
        } else {
            stretches.append(segment)
        }
    }
    return stretches.max { $0.duration < $1.duration }
}
