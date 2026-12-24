import Core
import Store

/// An exercise that the app knows. It becomes one of the user's own once it is in a workout, and can be
/// changed then.
public struct KnownExercise: Hashable, Sendable, Identifiable {
    /// The same on every device, so that two of them never make two squats.
    public let id: RecordID
    public let saved: SavedExercise
    /// Other words to find it by.
    public let words: String
    public let target: RepTarget
    fileprivate let swaps: [Int]

    public var name: String { saved.name }

    /// The number is part of saved data: never change one, and never use one again.
    fileprivate init(
        _ number: Int, _ name: String, _ equipment: LiftEquipment, _ main: Set<Muscle>,
        helpers: Set<Muscle> = [], high: [BodyArea], low: [BodyArea] = [], swaps: [Int] = [],
        _ target: RepTarget, oneSided: Bool = false, words: String = ""
    ) {
        id = Self.id(number)
        var areas = Dictionary(uniqueKeysWithValues: low.map { ($0, AreaLoad.low) })
        for area in high { areas[area] = .high }
        saved = SavedExercise(
            name: name,
            LiftExercise(
                id: "", equipment: equipment, mainMuscles: main, helperMuscles: helpers, areas: areas,
                substitutes: swaps.map {
                    .init(exerciseID: Self.id($0).text, trackID: Self.swapTrack(Self.id($0)).text)
                }, oneSided: oneSided))
        self.words = words
        self.target = target
        self.swaps = swaps
    }

    private static func id(_ number: Int, _ group: String = "8000") -> RecordID {
        let digits = String(number)
        return RecordID(
            "11f7ca7a-0000-4000-\(group)-" + String(repeating: "0", count: 12 - digits.count) + digits)!
    }

    /// The weight of an exercise while it stands in for another one. All that it stands in for share it.
    fileprivate static func swapTrack(_ exercise: RecordID) -> RecordID {
        let number = Int(exercise.text.suffix(12))
        guard let number, id(number) == exercise else { return .new() }
        return id(number, "8001")
    }

    /// Legs first, then pushing, pulling and the middle.
    public static let all: [KnownExercise] = [
        // Legs
        .init(
            1, "Squat", .barbell, [.quads, .glutes], helpers: [.hamstrings, .core],
            high: [.knee, .hip, .frontOfThigh, .buttock],
            low: [.lowerBack, .groin, .backOfThigh, .ankle], swaps: [4, 12, 11], .init(5)),
        .init(
            2, "Front squat", .barbell, [.quads, .glutes], helpers: [.core],
            high: [.knee, .hip, .frontOfThigh, .buttock],
            low: [.lowerBack, .upperBack, .groin, .ankle, .wrist, .shoulder], swaps: [4, 12, 11], .init(5)),
        .init(
            3, "Deadlift", .barbell, [.hamstrings, .glutes, .back], helpers: [.quads, .core],
            high: [.lowerBack, .hip, .backOfThigh, .buttock],
            low: [.knee, .frontOfThigh, .upperBack, .groin, .elbow, .wrist], swaps: [11, 12, 10], .init(5)),
        .init(
            4, "Romanian deadlift", .barbell, [.hamstrings, .glutes], helpers: [.back],
            high: [.lowerBack, .hip, .backOfThigh, .buttock], low: [.upperBack, .groin, .wrist],
            swaps: [12, 11, 10], .init(8), words: "RDL stiff leg"),
        .init(
            5, "Hip thrust", .barbell, [.glutes], helpers: [.hamstrings], high: [.hip, .buttock],
            low: [.knee, .lowerBack, .backOfThigh, .groin], swaps: [12, 11], .init(8, to: 12),
            words: "glute bridge"),
        .init(
            6, "Goblet squat", .dumbbells, [.quads, .glutes], helpers: [.core],
            high: [.knee, .hip, .frontOfThigh], low: [.lowerBack, .groin, .buttock, .ankle],
            swaps: [12, 11], .init(8, to: 12), words: "dumbbell kettlebell"),
        .init(
            7, "Split squat", .dumbbells, [.quads, .glutes], helpers: [.hamstrings],
            high: [.knee, .hip, .frontOfThigh, .buttock], low: [.groin, .ankle, .foot, .backOfThigh],
            swaps: [12, 11], .init(8, to: 12), oneSided: true, words: "bulgarian dumbbell"),
        .init(
            8, "Lunge", .dumbbells, [.quads, .glutes], helpers: [.hamstrings],
            high: [.knee, .hip, .frontOfThigh, .buttock], low: [.groin, .ankle, .foot, .backOfThigh],
            swaps: [12, 11], .init(8, to: 12), oneSided: true, words: "dumbbell walking"),
        .init(
            9, "Dumbbell Romanian deadlift", .dumbbells, [.hamstrings, .glutes], helpers: [.back],
            high: [.lowerBack, .hip, .backOfThigh, .buttock], low: [.upperBack, .groin, .wrist],
            swaps: [12, 11, 10], .init(8, to: 12), words: "RDL"),
        .init(
            10, "Leg press", .machine, [.quads, .glutes], helpers: [.hamstrings],
            high: [.knee, .hip, .frontOfThigh], low: [.lowerBack, .buttock, .groin, .ankle],
            swaps: [12, 11], .init(8, to: 12)),
        .init(
            11, "Leg extension", .machine, [.quads], high: [.knee, .frontOfThigh], swaps: [12],
            .init(10, to: 15)),
        .init(
            12, "Leg curl", .machine, [.hamstrings], high: [.backOfThigh], low: [.knee, .calf],
            swaps: [11], .init(10, to: 15), words: "hamstring"),
        .init(
            13, "Calf raise", .machine, [.calves], high: [.calf, .backOfHeel, .ankle],
            low: [.shin, .foot], .init(10, to: 15)),
        // Push
        .init(
            20, "Bench press", .barbell, [.chest], helpers: [.shoulders, .triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(5)),
        .init(
            21, "Incline bench press", .barbell, [.chest, .shoulders], helpers: [.triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(6, to: 10)),
        .init(
            22, "Overhead press", .barbell, [.shoulders], helpers: [.triceps, .core],
            high: [.shoulder, .elbow], low: [.wrist, .lowerBack, .upperBack], swaps: [28, 27], .init(5),
            words: "military shoulder"),
        .init(
            23, "Dumbbell bench press", .dumbbells, [.chest], helpers: [.shoulders, .triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(8, to: 12)),
        .init(
            24, "Dumbbell shoulder press", .dumbbells, [.shoulders], helpers: [.triceps],
            high: [.shoulder, .elbow], low: [.wrist, .lowerBack, .upperBack], swaps: [28, 27],
            .init(8, to: 12), words: "overhead"),
        .init(
            25, "Chest press machine", .machine, [.chest], helpers: [.shoulders, .triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(8, to: 12)),
        .init(
            26, "Dip", .added, [.chest, .triceps], helpers: [.shoulders], high: [.shoulder, .elbow],
            low: [.wrist], swaps: [28, 27], .init(5, to: 8), words: "assisted weighted bodyweight"),
        .init(
            27, "Lateral raise", .dumbbells, [.shoulders], high: [.shoulder], swaps: [28],
            .init(10, to: 15), words: "side"),
        .init(
            28, "Triceps pushdown", .machine, [.triceps], high: [.elbow], low: [.wrist], swaps: [27],
            .init(10, to: 15), words: "cable"),
        .init(
            29, "Push-up", .added, [.chest], helpers: [.shoulders, .triceps, .core],
            high: [.shoulder, .elbow, .wrist], swaps: [28, 27], .init(8, to: 15), words: "press-up bodyweight"
        ),
        // Pull
        .init(
            40, "Barbell row", .barbell, [.back], helpers: [.biceps, .hamstrings],
            high: [.lowerBack, .upperBack], low: [.shoulder, .elbow, .wrist, .hip, .backOfThigh],
            swaps: [44, 46], .init(5), words: "bent over pendlay"),
        .init(
            41, "Dumbbell row", .dumbbells, [.back], helpers: [.biceps], high: [.upperBack],
            low: [.lowerBack, .shoulder, .elbow, .wrist], swaps: [44, 46], .init(8, to: 12), oneSided: true),
        .init(
            42, "Pull-up", .added, [.back], helpers: [.biceps], high: [.shoulder, .elbow],
            low: [.upperBack, .wrist], swaps: [47, 46], .init(5, to: 8), words: "assisted weighted bodyweight"
        ),
        .init(
            43, "Chin-up", .added, [.back, .biceps], high: [.shoulder, .elbow], low: [.upperBack, .wrist],
            swaps: [47, 46], .init(5, to: 8), words: "assisted weighted bodyweight"),
        .init(
            44, "Lat pulldown", .machine, [.back], helpers: [.biceps], high: [.shoulder, .elbow],
            low: [.upperBack, .wrist], swaps: [47, 46], .init(8, to: 12), words: "cable"),
        .init(
            45, "Seated row", .machine, [.back], helpers: [.biceps], high: [.upperBack],
            low: [.lowerBack, .shoulder, .elbow, .wrist], swaps: [44], .init(8, to: 12), words: "cable"),
        .init(
            46, "Biceps curl", .dumbbells, [.biceps], high: [.elbow], low: [.wrist], .init(8, to: 12),
            words: "dumbbell"),
        .init(
            47, "Face pull", .machine, [.shoulders, .back], high: [.shoulder], low: [.upperBack, .elbow],
            swaps: [46], .init(12, to: 15), words: "cable rear"),
        .init(
            48, "Barbell curl", .barbell, [.biceps], high: [.elbow, .wrist], low: [.lowerBack],
            .init(8, to: 12)),
        // The middle
        .init(
            60, "Plank", .added, [.core], high: [.lowerBack], low: [.shoulder, .elbow],
            .init(30, to: 60, isSeconds: true), words: "hold"),
        .init(
            61, "Hanging knee raise", .added, [.core], high: [.shoulder], low: [.hip, .lowerBack, .elbow],
            swaps: [60], .init(8, to: 12), words: "leg raise abs"),
        .init(
            62, "Back extension", .added, [.glutes, .hamstrings], helpers: [.back],
            high: [.lowerBack, .backOfThigh, .buttock], low: [.hip], swaps: [12, 11], .init(8, to: 12),
            words: "hyperextension"),
    ]

    static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static func number(_ number: Int) -> KnownExercise { byID[id(number)]! }
}

extension LiftExercise.Substitute {
    /// With the weight that this exercise has whenever it stands in for another one.
    public init(_ exercise: RecordID) {
        self.init(exerciseID: exercise.text, trackID: KnownExercise.swapTrack(exercise).text)
    }
}

extension SavedExercise {
    /// One that the user makes up. What it loads is guessed from its muscles, on the careful side, because
    /// a sore spot has to count from the first day. The user can change it.
    public init(name: String, equipment: LiftEquipment, mainMuscles: Set<Muscle>, oneSided: Bool = false) {
        var areas: [BodyArea: AreaLoad] = [:]
        for muscle in mainMuscles {
            for (area, load) in muscle.areas where areas[area] != .high { areas[area] = load }
        }
        let isStanding = !mainMuscles.isDisjoint(with: [.quads, .hamstrings, .glutes, .back, .shoulders])
        if equipment == .barbell, isStanding, areas[.lowerBack] == nil { areas[.lowerBack] = .low }
        self.init(
            name: name,
            LiftExercise(
                id: "", equipment: equipment, mainMuscles: mainMuscles, areas: areas, oneSided: oneSided))
    }

    /// Changes the rules of the exercise and keeps the rest.
    public mutating func change(_ change: (inout LiftExercise) -> Void) {
        var rules = rules
        change(&rules)
        self = SavedExercise(name: name, rules, trackScope: trackScope, note: note, isArchived: isArchived)
    }

    /// Without its ID.
    public var rules: LiftExercise {
        var rules = exercise(Self.anyID)
        rules.id = ""
        return rules
    }

    private static let anyID = RecordID.new()
}

extension Muscle {
    fileprivate var areas: [BodyArea: AreaLoad] {
        switch self {
        case .quads: [.knee: .high, .frontOfThigh: .high, .hip: .high]
        case .hamstrings: [.backOfThigh: .high, .hip: .high, .lowerBack: .high, .knee: .low]
        case .glutes: [.buttock: .high, .hip: .high, .groin: .low, .lowerBack: .low, .knee: .low]
        case .calves: [.calf: .high, .backOfHeel: .high, .ankle: .high, .shin: .low, .foot: .low]
        case .chest, .shoulders: [.shoulder: .high, .elbow: .high, .wrist: .low]
        case .triceps, .biceps: [.elbow: .high, .wrist: .low, .shoulder: .low]
        case .back: [.upperBack: .high, .lowerBack: .low, .shoulder: .high, .elbow: .low]
        case .core: [.lowerBack: .high, .hip: .low]
        }
    }
}
