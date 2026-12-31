import Core

/// How the plates of a gym look, and which kind goes on first. It is the value of an `Answer`: a version of the app or
/// the server from before there were colors refuses a gym over a field it doesn't know, and every lift with a copy of
/// it, but passes on an answer to a question it doesn't know. The latest one about a gym counts.
struct PlateLooks {
    let gym: RecordID
    private let unit: WeightUnit
    private let order: [Gym.Plate.Kind]?
    /// All of them, also those that nobody described, to tell apart two of one weight.
    private let plates: [Gym.Plate]

    init(of gear: Gym, _ gym: RecordID) throws {
        self.gym = gym
        unit = gear.unit
        order = gear.plateOrder
        plates = gear.plates
        try require(plates.allSatisfy { Self.diameters.contains($0.diameter ?? 1) }, "diameter")
        try require(order.map(Self.isWhole) ?? true, "order")
    }

    /// A word that this version doesn't know, such as a new color, is left out.
    init?(json: JSON) {
        guard case .object(let fields) = json, let gym = fields["gym"].flatMap(RecordID.init(json:)),
            let unit = fields["unit"].flatMap(WeightUnit.init(json:)),
            case .array(let plates)? = fields["plates"]
        else { return nil }
        self.gym = gym
        self.unit = unit
        order = fields["order"].flatMap([Gym.Plate.Kind].init(json:)).flatMap { Self.isWhole($0) ? $0 : nil }
        self.plates = plates.compactMap { plate in
            guard case .object(let fields) = plate, let weight = fields["weight"].flatMap(Int.init(json:)),
                let pairs = fields["pairs"].flatMap(Int.init(json:))
            else { return nil }
            return Gym.Plate(
                weight, pairs: pairs, fields["color"].flatMap(Gym.Plate.Color.init(json:)),
                fields["kind"].flatMap(Gym.Plate.Kind.init(json:)),
                diameter: fields["diameter_mm"].flatMap(Int.init(json:)).flatMap {
                    Self.diameters.contains($0) ? $0 : nil
                })
        }
    }

    var json: JSON {
        .fields([
            "gym": gym.json, "unit": unit.json, "order": order?.json,
            "plates": .array(
                plates.map {
                    .fields([
                        "weight": $0.weight.json, "pairs": $0.pairs.json, "color": $0.color?.json,
                        "kind": $0.kind?.json, "diameter_mm": $0.diameter?.json,
                    ])
                }),
        ])
    }

    private static let diameters = 1...1_000

    private static func isWhole(_ order: [Gym.Plate.Kind]) -> Bool {
        order.count == Gym.Plate.Kind.allCases.count && Set(order).count == order.count
    }

    /// The gym with these looks. Its plates may be older than the looks, as in a lift, or newer, from an older app.
    func on(_ gear: Gym) -> Gym {
        var gear = gear.withoutLooks
        gear.plateOrder = order
        guard unit == gear.unit else { return gear }
        for (weight, places) in Dictionary(grouping: gear.plates.indices, by: { gear.plates[$0].weight }) {
            var looks = plates.filter { $0.weight == weight }
            var open = places
            // If one of two alike is gone, the pairs say which one is left, unless both had as many.
            for place in places {
                let pairs = gear.plates[place].pairs
                let same = looks.indices.filter { looks[$0].pairs == pairs }
                let isSure = same.count == 1 && places.filter { gear.plates[$0].pairs == pairs }.count == 1
                guard let first = same.first, isSure || looks.count == open.count else { continue }
                gear.plates[place].look(like: looks.remove(at: first))
                open.removeAll { $0 == place }
            }
            // Only the number of pairs has changed.
            guard looks.count == open.count else { continue }
            for (place, look) in zip(open, looks) { gear.plates[place].look(like: look) }
        }
        return gear
    }
}

extension Gym.Plate.Color: FieldValue {}
extension Gym.Plate.Kind: FieldValue {}

extension Gym.Plate {
    fileprivate mutating func look(like other: Gym.Plate) {
        (color, kind, diameter) = (other.color, other.kind, other.diameter)
    }
}

extension Gym {
    fileprivate var withoutLooks: Gym {
        var gym = self
        gym.plateOrder = nil
        gym.plates = plates.map { Plate($0.weight, pairs: $0.pairs) }
        return gym
    }
}

extension Reader {
    /// A gym with the looks of its plates. `find` and `all` leave them out.
    public func gym(_ id: RecordID) throws -> Saved<SavedGym>? {
        guard let gym = try find(SavedGym.self, id) else { return nil }
        var body = gym.body
        body.gear = try withLooks(body.gear, of: id)
        return gym.with(body)
    }

    /// `gear` can also be the copy in a lift.
    func withLooks(_ gear: Gym, of gym: RecordID) throws -> Gym {
        try plateLooks().last { $0.looks.gym == gym }?.looks.on(gear) ?? gear
    }

    /// Oldest first.
    fileprivate func plateLooks() throws -> [(looks: PlateLooks, at: Moment)] {
        try fetch(Answer.self, where: "question = ?", [Answer.plateLooks])
            .sorted { Saved.isLater($1, $0) }
            .compactMap { answer in PlateLooks(json: answer.body.value).map { ($0, answer.editedAt) } }
    }
}

extension Writer {
    /// Saves a gym, and how its plates look if that has changed. `save` alone would leave the looks as they were.
    ///
    /// - Parameter day: The user's local day.
    public func saveGym(_ gym: SavedGym, id: RecordID = .new(), on day: Day) throws {
        try save(gym, id: id)
        guard try reader.withLooks(gym.gear.withoutLooks, of: id) != gym.gear else { return }
        try put(
            Answer(day: day, question: Answer.plateLooks, value: PlateLooks(of: gym.gear, id).json),
            id: .new(),
            laterThan: reader.plateLooks().map(\.at))
    }
}
