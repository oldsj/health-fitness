import CoreGraphics
import Testing

@testable import Design

/// Every number of days is one connected shape without overlaps, in the order of the days.
@Test(arguments: 1...7) func cellsFitTogetherInDayOrder(count: Int) {
    let places = Honeycomb.places(count)
    /// Between two cells that share a side.
    let step = Honeycomb.step.width
    func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    #expect(places.count == count)
    for (index, place) in places.enumerated() {
        #expect(places[(index + 1)...].allSatisfy { distance(place, $0) > step - 0.01 })
    }
    var reached = [places[0]]
    while let next = places.first(where: { place in
        !reached.contains(place) && reached.contains { distance($0, place) < step + 0.01 }
    }) {
        reached.append(next)
    }
    #expect(reached.count == count)
    // Row by row, like text.
    #expect(places == places.sorted { ($0.y, $0.x) < ($1.y, $1.x) })
}
