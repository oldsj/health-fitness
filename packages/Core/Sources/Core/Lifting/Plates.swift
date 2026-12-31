// What plates look like, and which ones go on the bar. None of it changes a weight.

extension Gym.Plate {
    /// A short list and not any color there is, so that light, dark and the watch can each draw it their own way.
    public enum Color: String, Hashable, Codable, Sendable, CaseIterable {
        case red, blue, yellow, green, white, black, gray, orange, pink, purple

        /// Its place on the color wheel in degrees, for finding it on a video. White, black and gray have none.
        public var hue: Int? {
            switch self {
            case .red: 0
            case .orange: 30
            case .yellow: 50
            case .green: 140
            case .blue: 220
            case .purple: 280
            case .pink: 330
            case .white, .black, .gray: nil
            }
        }
    }

    public enum Kind: String, Hashable, Codable, Sendable, CaseIterable {
        case bumper, iron
        /// Change plates and fractional ones.
        case small
    }

    public var hasLook: Bool { color != nil || kind != nil || diameter != nil }
}

/// One plate on one side of the bar.
public struct PlateOnBar: Hashable, Sendable {
    /// Thousandths of the gym's unit.
    public let weight: Int
    public let color: Gym.Plate.Color?
    public let kind: Gym.Plate.Kind?
    /// Millimeters.
    public let diameter: Int?
}

extension Gym {
    /// The plates for one side of the bar in the order they go on, heaviest first. `nil` if they can't make this
    /// weight.
    ///
    /// The fewest there can be. Of two ways with as many plates, the one with more of the kinds that come first in
    /// `plateOrder`, and then the one with the heavier plates. Of one weight, colored plates go before the others.
    public func platesOnSide(for weight: Weight, exerciseID: String) -> [PlateOnBar]? {
        let onBar = weight.milli - (otherBars[exerciseID] ?? bar)
        guard weight.unit == unit, onBar >= 0, onBar % 2 == 0 else { return nil }
        let side = onBar / 2
        let order = plateOrder ?? Plate.Kind.allCases
        let sizes = plates.enumerated().filter { $0.element.weight > 0 && $0.element.pairs > 0 }
            .map { place, plate in
                // One with a color and no kind goes with the bumpers.
                let kind = plate.kind ?? (plate.color?.hue == nil ? nil : .bumper)
                let rank = kind.flatMap(order.firstIndex) ?? order.count
                return (plate: plate, rank: rank, last: plate.color?.hue == nil ? 1 : 0, place: place)
            }
            .sorted {
                ($1.plate.weight, $0.rank, $0.last, $0.place) < ($0.plate.weight, $1.rank, $1.last, $1.place)
            }
        // What the plates from each place on can make together, as far as it matters.
        var most = [0]
        for size in sizes.reversed() {
            let all = min(size.plate.pairs, side / size.plate.weight + 1) * size.plate.weight
            most.append(min(side, most[most.count - 1] + all))
        }
        most.reverse()

        struct Way {
            var plates = 0
            var ranks = 0
            /// How many of the size it starts at.
            var ofFirst = 0
        }
        struct Rest: Hashable {
            let left: Int
            let index: Int
        }
        var known: [Rest: Way?] = [:]
        func best(_ left: Int, from index: Int) -> Way? {
            if left == 0 { return Way() }
            guard left <= most[index] else { return nil }
            if let way = known[Rest(left: left, index: index)] { return way }
            let size = sizes[index]
            var result: Way?
            for count in stride(from: min(size.plate.pairs, left / size.plate.weight), through: 0, by: -1) {
                guard let rest = best(left - count * size.plate.weight, from: index + 1) else { continue }
                let way = Way(
                    plates: count + rest.plates, ranks: count * size.rank + rest.ranks, ofFirst: count)
                if result.map({ (way.plates, way.ranks) < ($0.plates, $0.ranks) }) ?? true { result = way }
            }
            known[Rest(left: left, index: index)] = .some(result)
            return result
        }

        var (left, index, result) = (side, 0, [PlateOnBar]())
        while left > 0 {
            guard let way = best(left, from: index) else { return nil }
            let plate = sizes[index].plate
            let one = PlateOnBar(
                weight: plate.weight, color: plate.color, kind: plate.kind, diameter: plate.diameter)
            result += Array(repeating: one, count: way.ofFirst)
            left -= way.ofFirst * plate.weight
            index += 1
        }
        return result
    }

    /// The same as weights only.
    public func platesPerSide(for weight: Weight, exerciseID: String) -> [Int]? {
        platesOnSide(for: weight, exerciseID: exerciseID)?.map(\.weight)
    }
}

// MARK: On a video

/// What is known of the plate that a video of the bar is measured with.
public enum PlateOnVideo: Hashable, Sendable {
    /// `diameter` in millimeters, or `nil` if nobody said it: then the usual 450 is the best guess. `hue` in
    /// degrees, or `nil` if it has none or it isn't known.
    case plate(diameter: Int?, hue: Int?)
    /// The bar is empty, or its largest plate is smaller than full size and nobody said how wide it is. Any height
    /// or speed would be wrong.
    case noNumbers
}

extension Gym {
    /// The largest plate on the bar at this weight, if it was loaded as `platesOnSide` says.
    public func plateOnVideo(for weight: Weight, exerciseID: String) -> PlateOnVideo {
        guard let side = platesOnSide(for: weight, exerciseID: exerciseID) else {
            return .plate(diameter: nil, hue: nil)
        }
        guard !side.isEmpty else { return .noNumbers }
        func width(_ plate: PlateOnBar) -> Int? {
            let mass = Weight(milli: plate.weight, unit: unit).mass
            let isFullSize =
                switch plate.kind {
                case .bumper: mass >= Weight.lb(10).mass
                case .iron: mass >= Weight.kg(20).mass
                case .small, nil: false
                }
            return plate.diameter ?? (isFullSize ? 450 : nil)
        }
        let widest = side.compactMap(width).max() ?? 0
        let ofWidest = side.first { width($0) == widest }?.weight ?? 0
        // A heavier one that nobody measured can be wider.
        if widest < 440, let open = side.first(where: { width($0) == nil && $0.weight > ofWidest }) {
            guard open.kind == nil else { return .noNumbers }
            let isOneColor = side.allSatisfy { $0.color == open.color }
            return .plate(diameter: nil, hue: isOneColor ? open.color?.hue : nil)
        }
        // Of plates about as wide, the camera sees the one that went on last.
        let seen = side.last { (width($0) ?? 0) >= widest - 10 }
        return .plate(diameter: widest, hue: seen?.color?.hue)
    }
}
