import Foundation

/// How many timed steps of a plan turn up, in order, among the lengths found on the finished
/// workout. `nil` is a step with no set time, which can't be checked this way.
public func timedStepsFound(planned: [TimeInterval?], found: [TimeInterval]) -> (found: Int, of: Int) {
    let timed = planned.compactMap(\.self)
    var next = found.startIndex
    var matches = 0
    for length in timed {
        guard let index = found[next...].firstIndex(where: { abs($0 - length) <= 3 }) else { continue }
        matches += 1
        next = found.index(after: index)
    }
    return (matches, timed.count)
}
