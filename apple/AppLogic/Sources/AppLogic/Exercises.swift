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
    /// What other apps call it, for a file from one of them.
    let otherNames: [String]
    public let target: RepTarget
    fileprivate let swaps: [Int]

    public var name: String { saved.name }

    /// The number is part of saved data: never change one, and never use one again.
    fileprivate init(
        _ number: Int, _ name: String, _ equipment: LiftEquipment, _ main: Set<Muscle>,
        helpers: Set<Muscle> = [], high: [BodyArea], low: [BodyArea] = [], swaps: [Int] = [],
        _ target: RepTarget, oneSided: Bool = false, isJump: Bool = false, words: String = "",
        also otherNames: [String] = []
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
                }, step: isJump ? Weight(milli: 0, unit: .kg) : nil, oneSided: oneSided))
        self.words = words
        self.otherNames = otherNames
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
            low: [.lowerBack, .groin, .backOfThigh, .ankle], swaps: [4, 12, 11], .init(5),
            also: ["Back squat", "Barbell squat", "Low bar squat", "High bar squat"]),
        .init(
            2, "Front squat", .barbell, [.quads, .glutes], helpers: [.core],
            high: [.knee, .hip, .frontOfThigh, .buttock],
            low: [.lowerBack, .upperBack, .groin, .ankle, .wrist, .shoulder], swaps: [4, 12, 11], .init(5),
            also: ["Barbell front squat"]),
        .init(
            3, "Deadlift", .barbell, [.hamstrings, .glutes, .back], helpers: [.quads, .core],
            high: [.lowerBack, .hip, .backOfThigh, .buttock],
            low: [.knee, .frontOfThigh, .upperBack, .groin, .elbow, .wrist], swaps: [11, 12, 10], .init(5),
            also: ["Conventional deadlift", "Barbell deadlift"]),
        .init(
            4, "Romanian deadlift", .barbell, [.hamstrings, .glutes], helpers: [.back],
            high: [.lowerBack, .hip, .backOfThigh, .buttock], low: [.upperBack, .groin, .wrist],
            swaps: [12, 11, 10], .init(8), words: "RDL stiff leg", also: ["RDL", "Barbell Romanian deadlift"]),
        .init(
            5, "Hip thrust", .barbell, [.glutes], helpers: [.hamstrings], high: [.hip, .buttock],
            low: [.knee, .lowerBack, .backOfThigh, .groin], swaps: [12, 11], .init(8, to: 12),
            words: "glute bridge", also: ["Barbell hip thrust"]),
        .init(
            6, "Goblet squat", .dumbbells, [.quads, .glutes], helpers: [.core],
            high: [.knee, .hip, .frontOfThigh], low: [.lowerBack, .groin, .buttock, .ankle],
            swaps: [12, 11], .init(8, to: 12), words: "dumbbell kettlebell",
            also: ["Dumbbell goblet squat", "Kettlebell goblet squat"]),
        .init(
            7, "Split squat", .dumbbells, [.quads, .glutes], helpers: [.hamstrings],
            high: [.knee, .hip, .frontOfThigh, .buttock], low: [.groin, .ankle, .foot, .backOfThigh],
            swaps: [12, 11], .init(8, to: 12), oneSided: true, words: "bulgarian dumbbell",
            also: ["Bulgarian split squat", "Dumbbell split squat", "Dumbbell Bulgarian split squat"]),
        .init(
            8, "Lunge", .dumbbells, [.quads, .glutes], helpers: [.hamstrings],
            high: [.knee, .hip, .frontOfThigh, .buttock], low: [.groin, .ankle, .foot, .backOfThigh],
            swaps: [12, 11], .init(8, to: 12), oneSided: true, words: "dumbbell walking",
            also: [
                "Dumbbell lunge", "Walking lunge", "Reverse lunge", "Dumbbell walking lunge",
                "Dumbbell reverse lunge",
            ]),
        .init(
            9, "Dumbbell Romanian deadlift", .dumbbells, [.hamstrings, .glutes], helpers: [.back],
            high: [.lowerBack, .hip, .backOfThigh, .buttock], low: [.upperBack, .groin, .wrist],
            swaps: [12, 11, 10], .init(8, to: 12), words: "RDL",
            also: ["Dumbbell RDL", "Dumbbell stiff leg deadlift"]),
        .init(
            10, "Leg press", .machine, [.quads, .glutes], helpers: [.hamstrings],
            high: [.knee, .hip, .frontOfThigh], low: [.lowerBack, .buttock, .groin, .ankle],
            swaps: [12, 11], .init(8, to: 12)),
        .init(
            11, "Leg extension", .machine, [.quads], high: [.knee, .frontOfThigh], swaps: [12],
            .init(10, to: 15), also: ["Machine leg extension"]),
        .init(
            12, "Leg curl", .machine, [.hamstrings], high: [.backOfThigh], low: [.knee, .calf],
            swaps: [11], .init(10, to: 15), words: "hamstring",
            also: ["Lying leg curl", "Seated leg curl", "Hamstring curl"]),
        .init(
            13, "Calf raise", .machine, [.calves], high: [.calf, .backOfHeel, .ankle],
            low: [.shin, .foot], .init(10, to: 15),
            also: ["Standing calf raise", "Seated calf raise", "Machine calf raise"]),
        .init(
            100, "Pause squat", .barbell, [.quads, .glutes], helpers: [.hamstrings, .core],
            high: [.knee, .hip, .frontOfThigh, .buttock], low: [.lowerBack, .groin, .backOfThigh, .ankle],
            swaps: [4, 12, 11], .init(5), also: ["Paused squat", "Pin squat", "Tempo squat"]),
        .init(
            101, "Box squat", .barbell, [.quads, .glutes], helpers: [.hamstrings, .core],
            high: [.knee, .hip, .frontOfThigh, .buttock], low: [.lowerBack, .groin, .backOfThigh, .ankle],
            swaps: [4, 12, 11], .init(5)),
        .init(
            102, "Safety bar squat", .barbell, [.quads, .glutes], helpers: [.hamstrings, .core],
            high: [.knee, .hip, .frontOfThigh, .buttock],
            low: [.lowerBack, .groin, .backOfThigh, .ankle, .upperBack], swaps: [4, 12, 11], .init(5),
            also: ["SSB squat", "Safety squat"]),
        .init(
            103, "Overhead squat", .barbell, [.quads, .glutes], helpers: [.shoulders, .core],
            high: [.knee, .hip, .frontOfThigh, .buttock, .shoulder, .wrist],
            low: [.lowerBack, .groin, .ankle, .elbow], swaps: [12, 11], .init(5)),
        .init(
            104, "Zercher squat", .barbell, [.quads, .glutes], helpers: [.core],
            high: [.knee, .hip, .frontOfThigh, .buttock, .elbow], low: [.lowerBack, .groin, .ankle],
            swaps: [12, 11], .init(5)),
        .init(
            105, "Hack squat", .machine, [.quads, .glutes], high: [.knee, .hip, .frontOfThigh, .buttock],
            low: [.lowerBack, .groin, .ankle], swaps: [12, 11], .init(8, to: 12),
            also: ["Machine hack squat", "Machine squat", "Smith machine squat"]),
        .init(
            106, "Bodyweight squat", .added, [.quads, .glutes], high: [.knee, .hip, .frontOfThigh],
            low: [.groin, .ankle, .buttock], swaps: [12, 11], .init(10, to: 15), also: ["Air squat"]),
        .init(
            107, "Barbell lunge", .barbell, [.quads, .glutes], helpers: [.hamstrings],
            high: [.knee, .hip, .frontOfThigh, .buttock],
            low: [.groin, .ankle, .foot, .backOfThigh, .lowerBack], swaps: [12, 11], .init(8), oneSided: true,
            also: [
                "Barbell split squat", "Barbell Bulgarian split squat", "Barbell walking lunge",
                "Barbell reverse lunge",
            ]),
        .init(
            108, "Step-up", .dumbbells, [.quads, .glutes], helpers: [.hamstrings],
            high: [.knee, .hip, .frontOfThigh, .buttock], low: [.groin, .ankle, .foot, .backOfThigh],
            swaps: [12, 11], .init(8, to: 12), oneSided: true, also: ["Dumbbell step-up", "Box step-up"]),
        .init(
            109, "Pistol squat", .added, [.quads, .glutes], high: [.knee, .hip, .frontOfThigh, .buttock],
            low: [.groin, .ankle, .foot], swaps: [12, 11], .init(5, to: 8), oneSided: true,
            also: ["Single leg squat"]),
        .init(
            110, "Sumo deadlift", .barbell, [.glutes, .hamstrings, .quads, .back], helpers: [.core],
            high: [.lowerBack, .hip, .groin, .buttock, .backOfThigh, .knee],
            low: [.frontOfThigh, .upperBack, .elbow, .wrist], swaps: [11, 12], .init(5),
            also: ["Barbell sumo deadlift"]),
        .init(
            111, "Trap bar deadlift", .barbell, [.quads, .glutes, .hamstrings, .back], helpers: [.core],
            high: [.lowerBack, .hip, .knee, .frontOfThigh, .buttock],
            low: [.backOfThigh, .upperBack, .groin, .elbow, .wrist], swaps: [12, 11], .init(5),
            also: ["Hex bar deadlift"]),
        .init(
            112, "Deficit deadlift", .barbell, [.hamstrings, .glutes, .back], helpers: [.quads, .core],
            high: [.lowerBack, .hip, .backOfThigh, .buttock],
            low: [.knee, .frontOfThigh, .upperBack, .groin, .elbow, .wrist], swaps: [11, 12, 10], .init(5)),
        .init(
            113, "Pause deadlift", .barbell, [.hamstrings, .glutes, .back], helpers: [.quads, .core],
            high: [.lowerBack, .hip, .backOfThigh, .buttock],
            low: [.knee, .frontOfThigh, .upperBack, .groin, .elbow, .wrist], swaps: [11, 12, 10], .init(5),
            also: ["Paused deadlift"]),
        .init(
            114, "Rack pull", .barbell, [.back, .glutes, .hamstrings], helpers: [.core],
            high: [.lowerBack, .upperBack, .hip], low: [.backOfThigh, .buttock, .elbow, .wrist],
            swaps: [11, 12], .init(5), also: ["Block pull"]),
        .init(
            115, "Stiff-leg deadlift", .barbell, [.hamstrings, .glutes], helpers: [.back],
            high: [.lowerBack, .hip, .backOfThigh, .buttock], low: [.upperBack, .groin, .wrist],
            swaps: [12, 11, 10], .init(8), also: ["Stiff legged deadlift", "Straight leg deadlift"]),
        .init(
            116, "Good morning", .barbell, [.hamstrings, .glutes], helpers: [.back],
            high: [.lowerBack, .hip, .backOfThigh], low: [.buttock, .upperBack, .groin], swaps: [12, 11],
            .init(8)),
        .init(
            117, "Dumbbell deadlift", .dumbbells, [.hamstrings, .glutes, .back], helpers: [.quads],
            high: [.lowerBack, .hip, .backOfThigh, .buttock], low: [.knee, .upperBack, .groin, .wrist],
            swaps: [11, 12, 10], .init(8, to: 12)),
        .init(
            118, "Glute bridge", .added, [.glutes], helpers: [.hamstrings], high: [.hip, .buttock],
            low: [.lowerBack, .knee, .backOfThigh], swaps: [12, 11], .init(8, to: 12),
            also: ["Barbell glute bridge", "Weighted glute bridge"]),
        .init(
            119, "Kettlebell swing", .dumbbells, [.hamstrings, .glutes], helpers: [.back, .core],
            high: [.lowerBack, .hip, .backOfThigh, .buttock], low: [.upperBack, .shoulder, .groin, .wrist],
            swaps: [12, 11], .init(10, to: 15), also: ["Dumbbell swing"]),
        .init(
            120, "Glute kickback", .machine, [.glutes], helpers: [.hamstrings], high: [.hip, .buttock],
            low: [.lowerBack, .backOfThigh], swaps: [12, 11], .init(10, to: 15),
            also: ["Cable kickback", "Cable glute kickback", "Cable pull-through"]),
        .init(
            121, "Hip abduction", .machine, [.glutes], high: [.hip, .buttock], swaps: [12, 11],
            .init(10, to: 15), also: ["Hip abductor", "Machine hip abduction"]),
        .init(
            122, "Hip adduction", .machine, [.glutes], high: [.groin, .hip], swaps: [12, 11],
            .init(10, to: 15), also: ["Hip adductor", "Machine hip adduction"]),
        .init(
            123, "Nordic curl", .added, [.hamstrings], high: [.backOfThigh], low: [.knee, .calf], swaps: [11],
            .init(5, to: 8), also: ["Nordic hamstring curl", "Glute ham raise"]),
        .init(
            124, "Barbell calf raise", .barbell, [.calves], high: [.calf, .backOfHeel, .ankle],
            low: [.shin, .foot, .lowerBack], .init(10, to: 15)),
        .init(
            125, "Dumbbell calf raise", .dumbbells, [.calves], high: [.calf, .backOfHeel, .ankle],
            low: [.shin, .foot], .init(10, to: 15), also: []),
        // Fast lifts from the floor or the hang. They load the legs and the back like a heavy deadlift.
        .init(
            130, "Power clean", .barbell, [.quads, .glutes, .hamstrings, .back],
            helpers: [.calves, .shoulders, .core],
            high: [.lowerBack, .knee, .hip, .frontOfThigh, .backOfThigh, .buttock, .wrist],
            low: [.upperBack, .shoulder, .elbow, .ankle, .calf, .groin], swaps: [12, 11], .init(3),
            also: ["Barbell power clean"]),
        .init(
            131, "Hang power clean", .barbell, [.quads, .glutes, .hamstrings, .back],
            helpers: [.calves, .shoulders, .core],
            high: [.lowerBack, .knee, .hip, .frontOfThigh, .backOfThigh, .buttock, .wrist],
            low: [.upperBack, .shoulder, .elbow, .ankle, .calf, .groin], swaps: [12, 11], .init(3),
            also: ["Hang clean", "High hang power clean"]),
        .init(
            132, "Clean", .barbell, [.quads, .glutes, .hamstrings, .back],
            helpers: [.calves, .shoulders, .core],
            high: [.lowerBack, .knee, .hip, .frontOfThigh, .backOfThigh, .buttock, .wrist],
            low: [.upperBack, .shoulder, .elbow, .ankle, .calf, .groin], swaps: [12, 11], .init(3),
            also: ["Squat clean", "Barbell clean"]),
        .init(
            133, "Clean and jerk", .barbell, [.quads, .glutes, .hamstrings, .back, .shoulders],
            helpers: [.calves, .triceps, .core],
            high: [.lowerBack, .knee, .hip, .frontOfThigh, .backOfThigh, .buttock, .wrist, .shoulder],
            low: [.upperBack, .elbow, .ankle, .calf, .groin], swaps: [12, 11], .init(2),
            also: ["Clean & jerk", "Clean jerk"]),
        .init(
            134, "Clean and press", .barbell, [.quads, .glutes, .hamstrings, .back, .shoulders],
            helpers: [.calves, .triceps, .core],
            high: [.lowerBack, .knee, .hip, .frontOfThigh, .backOfThigh, .buttock, .wrist, .shoulder],
            low: [.upperBack, .elbow, .ankle, .calf, .groin], swaps: [12, 11], .init(3),
            also: ["Clean & press", "Clean press", "Power clean and press", "Power clean & press"]),
        .init(
            135, "Snatch", .barbell, [.quads, .glutes, .hamstrings, .back, .shoulders],
            helpers: [.calves, .core],
            high: [.lowerBack, .knee, .hip, .frontOfThigh, .backOfThigh, .buttock, .wrist, .shoulder],
            low: [.upperBack, .elbow, .ankle, .calf, .groin], swaps: [12, 11], .init(2),
            also: ["Squat snatch", "Barbell snatch"]),
        .init(
            136, "Power snatch", .barbell, [.quads, .glutes, .hamstrings, .back, .shoulders],
            helpers: [.calves, .core],
            high: [.lowerBack, .knee, .hip, .frontOfThigh, .backOfThigh, .buttock, .wrist, .shoulder],
            low: [.upperBack, .elbow, .ankle, .calf, .groin], swaps: [12, 11], .init(2),
            also: ["Hang power snatch", "Hang snatch"]),
        .init(
            137, "Clean pull", .barbell, [.quads, .glutes, .hamstrings, .back], helpers: [.calves, .core],
            high: [.lowerBack, .knee, .hip, .frontOfThigh, .backOfThigh, .buttock],
            low: [.upperBack, .ankle, .calf, .groin, .wrist], swaps: [12, 11], .init(3),
            also: ["Snatch pull", "High pull", "Clean high pull"]),
        .init(
            138, "Thruster", .barbell, [.quads, .glutes, .shoulders], helpers: [.triceps, .core],
            high: [.knee, .hip, .frontOfThigh, .buttock, .shoulder],
            low: [.lowerBack, .elbow, .wrist, .ankle, .groin], swaps: [12, 11], .init(8),
            also: ["Barbell thruster"]),
        // Jumps count by their reps. A weight never belongs to one.
        .init(
            140, "Vertical jump", .added, [.quads, .glutes, .calves], helpers: [.hamstrings],
            high: [.knee, .ankle, .backOfHeel, .calf, .shin, .foot, .frontOfThigh, .hip],
            low: [.lowerBack, .buttock, .backOfThigh, .groin], swaps: [12], .init(3), isJump: true,
            also: ["Standing vertical jump", "Countermovement jump"]),
        .init(
            141, "Broad jump", .added, [.quads, .glutes, .calves], helpers: [.hamstrings],
            high: [.knee, .ankle, .backOfHeel, .calf, .shin, .foot, .frontOfThigh, .hip],
            low: [.lowerBack, .buttock, .backOfThigh, .groin], swaps: [12], .init(3), isJump: true,
            also: ["Standing broad jump", "Standing long jump", "Long jump"]),
        .init(
            142, "Box jump", .added, [.quads, .glutes, .calves], helpers: [.hamstrings],
            high: [.knee, .ankle, .backOfHeel, .calf, .shin, .foot, .frontOfThigh, .hip],
            low: [.lowerBack, .buttock, .backOfThigh, .groin], swaps: [12], .init(5), isJump: true,
            also: ["Depth jump", "Tuck jump"]),
        .init(
            143, "Burpee", .added, [.quads, .chest], helpers: [.glutes, .shoulders, .calves, .core],
            high: [.knee, .shoulder, .wrist, .ankle],
            low: [.elbow, .hip, .calf, .shin, .foot, .backOfHeel, .lowerBack], swaps: [12], .init(8, to: 12),
            isJump: true),
        .init(
            144, "Jump squat", .added, [.quads, .glutes, .calves], helpers: [.hamstrings],
            high: [.knee, .ankle, .backOfHeel, .calf, .shin, .foot, .frontOfThigh, .hip],
            low: [.lowerBack, .buttock, .backOfThigh, .groin], swaps: [12], .init(5), also: ["Squat jump"]),
        // Push
        .init(
            20, "Bench press", .barbell, [.chest], helpers: [.shoulders, .triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(5),
            also: ["Barbell bench press", "Flat bench press"]),
        .init(
            21, "Incline bench press", .barbell, [.chest, .shoulders], helpers: [.triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(6, to: 10),
            also: ["Incline press", "Incline barbell bench press"]),
        .init(
            22, "Overhead press", .barbell, [.shoulders], helpers: [.triceps, .core],
            high: [.shoulder, .elbow], low: [.wrist, .lowerBack, .upperBack], swaps: [28, 27], .init(5),
            words: "military shoulder",
            also: [
                "Press", "Barbell overhead press", "Military press", "Standing overhead press",
                "Shoulder press", "Strict press",
            ]),
        .init(
            23, "Dumbbell bench press", .dumbbells, [.chest], helpers: [.shoulders, .triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(8, to: 12),
            also: ["Dumbbell press", "Flat dumbbell bench press"]),
        .init(
            24, "Dumbbell shoulder press", .dumbbells, [.shoulders], helpers: [.triceps],
            high: [.shoulder, .elbow], low: [.wrist, .lowerBack, .upperBack], swaps: [28, 27],
            .init(8, to: 12), words: "overhead",
            also: [
                "Dumbbell overhead press", "Seated dumbbell press", "Seated dumbbell shoulder press",
                "Dumbbell military press",
            ]),
        .init(
            25, "Chest press machine", .machine, [.chest], helpers: [.shoulders, .triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(8, to: 12),
            also: ["Machine chest press", "Chest press", "Machine bench press"]),
        .init(
            26, "Dip", .added, [.chest, .triceps], helpers: [.shoulders], high: [.shoulder, .elbow],
            low: [.wrist], swaps: [28, 27], .init(5, to: 8), words: "assisted weighted bodyweight",
            also: ["Weighted dip", "Assisted dip", "Triceps dip", "Chest dip", "Parallel bar dip"]),
        .init(
            27, "Lateral raise", .dumbbells, [.shoulders], high: [.shoulder], swaps: [28],
            .init(10, to: 15), words: "side",
            also: ["Dumbbell lateral raise", "Side lateral raise", "Side raise"]),
        .init(
            28, "Triceps pushdown", .machine, [.triceps], high: [.elbow], low: [.wrist], swaps: [27],
            .init(10, to: 15), words: "cable",
            also: [
                "Cable triceps pushdown", "Triceps press down", "Rope pushdown", "Triceps rope pushdown",
                "Cable pushdown",
            ]),
        .init(
            29, "Push-up", .added, [.chest], helpers: [.shoulders, .triceps, .core],
            high: [.shoulder, .elbow, .wrist], swaps: [28, 27], .init(8, to: 15),
            words: "press-up bodyweight", also: ["Press-up", "Weighted push-up"]),
        .init(
            150, "Pause bench press", .barbell, [.chest], helpers: [.shoulders, .triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(5),
            also: ["Paused bench press", "Spoto press", "Tempo bench press"]),
        .init(
            151, "Wide grip bench press", .barbell, [.chest], helpers: [.shoulders, .triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(5)),
        .init(
            152, "Close grip bench press", .barbell, [.triceps, .chest], helpers: [.shoulders],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(5),
            also: ["Narrow grip bench press"]),
        .init(
            153, "Decline bench press", .barbell, [.chest], helpers: [.shoulders, .triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(6, to: 10),
            also: ["Decline barbell bench press"]),
        .init(
            154, "Floor press", .barbell, [.chest, .triceps], helpers: [.shoulders],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(5),
            also: ["Barbell floor press", "Board press", "Pin press"]),
        .init(
            155, "Incline dumbbell bench press", .dumbbells, [.chest, .shoulders], helpers: [.triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(8, to: 12),
            also: ["Dumbbell incline bench press", "Incline dumbbell press", "Dumbbell incline press"]),
        .init(
            156, "Decline dumbbell bench press", .dumbbells, [.chest], helpers: [.shoulders, .triceps],
            high: [.shoulder, .elbow], low: [.wrist], swaps: [28, 27], .init(8, to: 12),
            also: ["Decline dumbbell press", "Dumbbell floor press"]),
        .init(
            157, "Push press", .barbell, [.shoulders], helpers: [.triceps, .quads, .glutes, .core],
            high: [.shoulder, .elbow, .knee], low: [.wrist, .lowerBack, .upperBack, .hip, .ankle],
            swaps: [28, 27], .init(5), also: ["Barbell push press"]),
        .init(
            158, "Push jerk", .barbell, [.shoulders], helpers: [.triceps, .quads, .glutes, .core],
            high: [.shoulder, .elbow, .knee], low: [.wrist, .lowerBack, .upperBack, .hip, .ankle, .calf],
            swaps: [28, 27], .init(3), also: ["Jerk", "Split jerk", "Power jerk"]),
        .init(
            159, "Seated overhead press", .barbell, [.shoulders], helpers: [.triceps],
            high: [.shoulder, .elbow], low: [.wrist, .lowerBack, .upperBack], swaps: [28, 27], .init(5),
            also: [
                "Seated barbell press", "Seated barbell overhead press", "Seated press",
                "Behind the neck press", "Seated military press",
            ]),
        .init(
            160, "Arnold press", .dumbbells, [.shoulders], helpers: [.triceps], high: [.shoulder, .elbow],
            low: [.wrist, .upperBack], swaps: [28, 27], .init(8, to: 12), also: ["Dumbbell Arnold press"]),
        .init(
            161, "Machine shoulder press", .machine, [.shoulders], helpers: [.triceps],
            high: [.shoulder, .elbow], low: [.wrist, .upperBack], swaps: [28, 27], .init(8, to: 12),
            also: ["Shoulder press machine", "Machine overhead press"]),
        .init(
            162, "Dumbbell fly", .dumbbells, [.chest], helpers: [.shoulders], high: [.shoulder, .elbow],
            low: [.wrist], swaps: [28, 27], .init(10, to: 15),
            also: ["Dumbbell flye", "Dumbbell flies", "Chest fly", "Incline dumbbell fly", "Fly"]),
        .init(
            163, "Cable fly", .machine, [.chest], helpers: [.shoulders], high: [.shoulder],
            low: [.elbow, .wrist], swaps: [28], .init(10, to: 15),
            also: [
                "Cable crossover", "Pec deck", "Machine fly", "Machine chest fly", "Cable chest fly",
                "Cable flye",
            ]),
        .init(
            164, "Front raise", .dumbbells, [.shoulders], high: [.shoulder], low: [.elbow], swaps: [28],
            .init(10, to: 15), also: ["Dumbbell front raise", "Plate front raise"]),
        .init(
            165, "Cable lateral raise", .machine, [.shoulders], high: [.shoulder], low: [.elbow], swaps: [28],
            .init(10, to: 15), also: ["Machine lateral raise"]),
        .init(
            166, "Skullcrusher", .barbell, [.triceps], high: [.elbow], low: [.wrist, .shoulder], swaps: [27],
            .init(8, to: 12),
            also: [
                "Lying triceps extension", "Skull crusher", "Barbell triceps extension",
                "EZ bar skullcrusher", "French press",
            ]),
        .init(
            167, "Dumbbell triceps extension", .dumbbells, [.triceps], high: [.elbow],
            low: [.wrist, .shoulder], swaps: [27], .init(8, to: 12),
            also: [
                "Overhead triceps extension", "Triceps extension", "Dumbbell overhead triceps extension",
                "Dumbbell skullcrusher",
            ]),
        .init(
            168, "Cable triceps extension", .machine, [.triceps], high: [.elbow], low: [.wrist, .shoulder],
            swaps: [27], .init(8, to: 12),
            also: ["Cable overhead triceps extension", "Machine triceps extension"]),
        .init(
            169, "Triceps kickback", .dumbbells, [.triceps], high: [.elbow], low: [.shoulder, .lowerBack],
            swaps: [27], .init(10, to: 15), also: ["Dumbbell kickback", "Dumbbell triceps kickback"]),
        .init(
            170, "Bench dip", .added, [.triceps], helpers: [.chest, .shoulders], high: [.shoulder, .elbow],
            low: [.wrist], swaps: [28, 27], .init(8, to: 12)),
        .init(
            171, "Handstand push-up", .added, [.shoulders], helpers: [.triceps, .core],
            high: [.shoulder, .elbow, .wrist], low: [.upperBack], swaps: [28, 27], .init(5, to: 8),
            also: ["Pike push-up"]),
        // Pull
        .init(
            40, "Barbell row", .barbell, [.back], helpers: [.biceps, .hamstrings],
            high: [.lowerBack, .upperBack], low: [.shoulder, .elbow, .wrist, .hip, .backOfThigh],
            swaps: [44, 46], .init(5), words: "bent over pendlay",
            also: ["Bent over row", "Barbell bent over row", "Bent over barbell row", "Pendlay row", "Row"]),
        .init(
            41, "Dumbbell row", .dumbbells, [.back], helpers: [.biceps], high: [.upperBack],
            low: [.lowerBack, .shoulder, .elbow, .wrist], swaps: [44, 46], .init(8, to: 12), oneSided: true,
            also: ["One arm dumbbell row", "Single arm dumbbell row", "Bent over dumbbell row"]),
        .init(
            42, "Pull-up", .added, [.back], helpers: [.biceps], high: [.shoulder, .elbow],
            low: [.upperBack, .wrist], swaps: [47, 46], .init(5, to: 8),
            words: "assisted weighted bodyweight",
            also: ["Weighted pull-up", "Assisted pull-up", "Wide grip pull-up"]),
        .init(
            43, "Chin-up", .added, [.back, .biceps], high: [.shoulder, .elbow], low: [.upperBack, .wrist],
            swaps: [47, 46], .init(5, to: 8), words: "assisted weighted bodyweight",
            also: ["Weighted chin-up", "Assisted chin-up"]),
        .init(
            44, "Lat pulldown", .machine, [.back], helpers: [.biceps], high: [.shoulder, .elbow],
            low: [.upperBack, .wrist], swaps: [47, 46], .init(8, to: 12), words: "cable",
            also: [
                "Lat pull-down", "Pulldown", "Cable pulldown", "Wide grip lat pulldown",
                "Close grip lat pulldown",
            ]),
        .init(
            45, "Seated row", .machine, [.back], helpers: [.biceps], high: [.upperBack],
            low: [.lowerBack, .shoulder, .elbow, .wrist], swaps: [44], .init(8, to: 12), words: "cable",
            also: ["Cable row", "Seated cable row", "Machine row", "Low row"]),
        .init(
            46, "Biceps curl", .dumbbells, [.biceps], high: [.elbow], low: [.wrist], .init(8, to: 12),
            words: "dumbbell", also: ["Dumbbell curl", "Dumbbell biceps curl", "Bicep curl"]),
        .init(
            47, "Face pull", .machine, [.shoulders, .back], high: [.shoulder], low: [.upperBack, .elbow],
            swaps: [46], .init(12, to: 15), words: "cable rear", also: ["Cable face pull"]),
        .init(
            48, "Barbell curl", .barbell, [.biceps], high: [.elbow, .wrist], low: [.lowerBack],
            .init(8, to: 12), also: ["Barbell biceps curl", "EZ bar curl", "EZ bar biceps curl"]),
        .init(
            180, "T-bar row", .barbell, [.back], helpers: [.biceps, .hamstrings],
            high: [.lowerBack, .upperBack], low: [.shoulder, .elbow, .wrist, .hip], swaps: [44, 46], .init(8),
            also: ["Landmine row"]),
        .init(
            181, "Inverted row", .added, [.back], helpers: [.biceps, .core], high: [.upperBack],
            low: [.shoulder, .elbow, .wrist, .lowerBack], swaps: [44, 46], .init(8, to: 12),
            also: ["Bodyweight row", "Ring row", "Australian pull-up"]),
        .init(
            182, "Chest supported row", .dumbbells, [.back], helpers: [.biceps], high: [.upperBack],
            low: [.shoulder, .elbow, .wrist], swaps: [44, 46], .init(8, to: 12),
            also: ["Dumbbell chest supported row", "Incline dumbbell row", "Seal row"]),
        .init(
            183, "Neutral grip pull-up", .added, [.back, .biceps], high: [.shoulder, .elbow],
            low: [.upperBack, .wrist], swaps: [47, 46], .init(5, to: 8),
            also: ["Hammer grip pull-up", "Ring pull-up"]),
        .init(
            184, "Shrug", .barbell, [.back], high: [.upperBack],
            low: [.shoulder, .elbow, .wrist, .lowerBack], swaps: [46], .init(8, to: 12),
            also: ["Barbell shrug", "Power shrug"]),
        .init(
            185, "Dumbbell shrug", .dumbbells, [.back], high: [.upperBack], low: [.shoulder, .elbow, .wrist],
            swaps: [46], .init(8, to: 12)),
        .init(
            186, "Upright row", .barbell, [.shoulders, .back], helpers: [.biceps], high: [.shoulder],
            low: [.elbow, .upperBack, .wrist], swaps: [46], .init(8, to: 12),
            also: ["Barbell upright row"]),
        .init(
            187, "Rear delt fly", .dumbbells, [.shoulders, .back], high: [.shoulder],
            low: [.upperBack, .elbow, .lowerBack], swaps: [46], .init(10, to: 15),
            also: [
                "Rear delt raise", "Reverse fly", "Rear lateral raise", "Dumbbell reverse fly",
                "Dumbbell rear delt fly", "Bent over lateral raise", "Rear delt flye",
            ]),
        .init(
            188, "Straight arm pulldown", .machine, [.back], high: [.shoulder], low: [.upperBack, .elbow],
            swaps: [46], .init(10, to: 15), also: ["Cable pullover", "Dumbbell pullover", "Pullover"]),
        .init(
            189, "Hammer curl", .dumbbells, [.biceps], high: [.elbow], low: [.wrist], .init(8, to: 12),
            also: ["Dumbbell hammer curl"]),
        .init(
            190, "Preacher curl", .barbell, [.biceps], high: [.elbow], low: [.wrist], .init(8, to: 12),
            also: ["Barbell preacher curl", "EZ bar preacher curl", "Spider curl"]),
        .init(
            191, "Incline dumbbell curl", .dumbbells, [.biceps], high: [.elbow], low: [.wrist, .shoulder],
            .init(8, to: 12), also: ["Concentration curl", "Dumbbell concentration curl"]),
        .init(
            192, "Cable curl", .machine, [.biceps], high: [.elbow], low: [.wrist], .init(8, to: 12),
            also: ["Cable biceps curl", "Machine curl", "Machine biceps curl", "Cable hammer curl"]),
        .init(
            193, "Reverse curl", .barbell, [.biceps], high: [.elbow, .wrist], .init(8, to: 12),
            also: ["Barbell reverse curl"]),
        .init(
            194, "Wrist curl", .barbell, [.biceps], high: [.wrist], low: [.elbow], .init(10, to: 15),
            also: ["Barbell wrist curl", "Reverse wrist curl"]),
        // The middle
        .init(
            60, "Plank", .added, [.core], high: [.lowerBack], low: [.shoulder, .elbow],
            .init(30, to: 60, isSeconds: true), words: "hold", also: ["Front plank", "Weighted plank"]),
        .init(
            61, "Hanging knee raise", .added, [.core], high: [.shoulder], low: [.hip, .lowerBack, .elbow],
            swaps: [60], .init(8, to: 12), words: "leg raise abs",
            also: ["Hanging leg raise", "Captain's chair knee raise", "Knee raise", "Toes to bar"]),
        .init(
            62, "Back extension", .added, [.glutes, .hamstrings], helpers: [.back],
            high: [.lowerBack, .backOfThigh, .buttock], low: [.hip], swaps: [12, 11], .init(8, to: 12),
            words: "hyperextension",
            also: ["Hyperextension", "Back hyperextension", "Weighted back extension"]),
        .init(
            200, "Side plank", .added, [.core], high: [.lowerBack, .shoulder], low: [.elbow, .hip],
            .init(30, to: 60, isSeconds: true), oneSided: true),
        .init(
            201, "Sit-up", .added, [.core], high: [.lowerBack], low: [.hip], .init(10, to: 15),
            also: ["Weighted sit-up", "Decline sit-up"]),
        .init(
            202, "Crunch", .added, [.core], high: [.lowerBack], .init(10, to: 15),
            also: ["Weighted crunch", "Bicycle crunch", "Reverse crunch", "Decline crunch", "V-up"]),
        .init(
            203, "Cable crunch", .machine, [.core], high: [.lowerBack], low: [.hip], .init(10, to: 15),
            also: ["Kneeling cable crunch", "Machine crunch", "Ab crunch machine"]),
        .init(
            204, "Lying leg raise", .added, [.core], high: [.lowerBack], low: [.hip], .init(10, to: 15),
            also: ["Leg raise", "Lying knee raise", "Flutter kick"]),
        .init(
            205, "Ab wheel rollout", .added, [.core], helpers: [.shoulders], high: [.lowerBack, .shoulder],
            low: [.elbow], .init(8, to: 12), also: ["Ab wheel", "Ab rollout", "Ab roller", "Barbell rollout"]),
        .init(
            206, "Russian twist", .added, [.core], high: [.lowerBack], low: [.hip], .init(10, to: 15),
            also: ["Weighted Russian twist"]),
        .init(
            207, "Pallof press", .machine, [.core], high: [.lowerBack], low: [.shoulder], .init(8, to: 12),
            oneSided: true, also: ["Cable woodchopper", "Wood chop", "Cable wood chop"]),
        .init(
            208, "Farmer's walk", .dumbbells, [.core, .back], helpers: [.glutes],
            high: [.upperBack, .lowerBack], low: [.shoulder, .elbow, .wrist, .knee, .ankle, .foot, .hip],
            swaps: [46], .init(30, to: 60, isSeconds: true),
            also: ["Farmer's carry", "Farmer walk", "Farmer carry"]),
        .init(
            209, "L-sit", .added, [.core], high: [.hip, .shoulder], low: [.elbow, .wrist, .frontOfThigh],
            swaps: [60], .init(10, to: 30, isSeconds: true), also: ["Hollow hold"]),
        .init(
            210, "Reverse hyperextension", .machine, [.glutes, .hamstrings], helpers: [.back],
            high: [.hip, .buttock, .backOfThigh], low: [.lowerBack], swaps: [11], .init(8, to: 12),
            also: ["Reverse hyper"]),
    ]

    static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static func number(_ number: Int) -> KnownExercise { byID[id(number)]! }

    /// The one that a file means by a name: the same words, whatever their order, case, hyphens and a plural.
    static func named(_ text: String) -> RecordID? { byName[text.exerciseKey] ?? byWords[text.exerciseWords] }
    private static let byName = index(\.exerciseKey)
    private static let byWords = index(\.exerciseWords)
    /// A name of its own comes before what other apps call another one.
    private static func index(_ key: (String) -> String) -> [String: RecordID] {
        let names = all.map { ($0.name, $0.id) } + all.flatMap { one in one.otherNames.map { ($0, one.id) } }
        return Dictionary(names.map { (key($0.0), $0.1) }, uniquingKeysWith: { first, _ in first })
    }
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

// MARK: Names from a file

extension String {
    /// Without case, spaces, hyphens and the plural.
    var exerciseKey: String { folded.withoutPlural }
    /// The words in one order, so that "Bench Press (Dumbbell)" is a dumbbell bench press.
    fileprivate var exerciseWords: String {
        split { !$0.isLetter && !$0.isNumber }.map { String($0).exerciseKey }.filter { !$0.isEmpty }.sorted()
            .joined(separator: " ")
    }
    private var withoutPlural: String {
        count > 3 && hasSuffix("s") && !hasSuffix("ss") ? String(dropLast()) : self
    }
}

extension SavedExercise {
    /// One that nobody here knows, under the name it has in a file. What it trains is read from the name where that
    /// is clear. Otherwise it counts as work for the legs, because then no hard run comes too soon after it.
    ///
    /// - Parameter lightest: The lightest weight in the file. `nil` if a set has none: then it counts as one with the
    ///   body, so that no set is lost. So does an assisted one, whose weight is help.
    init(named name: String, lightest: Weight?) {
        let words = Set(name.split { !$0.isLetter }.map { String($0).exerciseKey })
        func has(_ some: String...) -> Bool { !words.isDisjoint(with: some) }
        let equipment: LiftEquipment =
            if let lightest, !has("assisted") {
                if has("dumbbell", "db", "kettlebell", "kb") {
                    .dumbbells
                } else if has("machine", "cable", "smith", "sled") {
                    .machine
                } else {
                    // Lighter than a bar, so it isn't one, and the next time it must not become one.
                    lightest.isLighter(than: .kg(20)) ? .dumbbells : .barbell
                }
            } else {
                .added
            }
        let hasImpact = has(
            "jump", "hop", "bound", "skater", "shuffle", "run", "running", "sprint", "burpee", "tib",
            "tibialis",
            "skip", "skipping", "plyo", "pogo")
        let isLegs =
            hasImpact
            || has(
                "leg", "squat", "lunge", "deadlift", "clean", "snatch", "jerk", "sled", "hip", "glute",
                "calf",
                "calve", "ham", "hamstring", "nordic", "razor", "quad", "step", "thruster", "swing", "carry",
                "carrie", "walk", "bridge", "pistol", "knee", "ankle", "shin", "foot", "thigh", "adductor",
                "abductor", "kick")
        var isUnclear = false
        let muscles: Set<Muscle>
        if isLegs {
            muscles = Self.anyLegs
        } else if has("tricep", "pushdown", "skullcrusher") {
            muscles = [.triceps]
        } else if has("curl", "bicep") {
            muscles = [.biceps]
        } else if has("row", "pulldown", "pullup", "chinup", "chin", "lat", "shrug") {
            muscles = [.back]
        } else if has("bench", "chest", "fly", "flye", "pec", "dip", "pushup") {
            muscles = [.chest]
        } else if has("shoulder", "overhead", "delt", "lateral") {
            muscles = [.shoulders]
        } else if has("plank", "crunch", "situp", "ab", "core") {
            muscles = [.core]
        } else {
            (muscles, isUnclear) = (Self.anyLegs, true)
        }
        self.init(name: name, equipment: equipment, mainMuscles: muscles)
        // The muscles alone say little about these. A sore spot in the arms has to count too.
        if isUnclear
            || has(
                "clean", "snatch", "jerk", "thruster", "press", "overhead", "carry", "carrie", "swing",
                "burpee")
        {
            change { for area in [BodyArea.shoulder, .elbow, .wrist, .upperBack] { $0.areas[area] = .high } }
        }
        if has("wrist", "forearm", "grip") { change { $0.areas[.wrist] = .high } }
        if hasImpact { change { for area in [BodyArea.shin, .foot] { $0.areas[area] = .high } } }
        if has("row"), equipment == .barbell { change { $0.areas[.lowerBack] = .high } }
    }
    private static let anyLegs: Set<Muscle> = [.quads, .hamstrings, .glutes, .calves]

    /// The same exercise done with nothing but the body.
    func withoutWeight(named name: String) -> SavedExercise {
        var rules = rules
        rules.equipment = .added
        let isSaid = name.folded.contains("bodyweight")
        return SavedExercise(name: isSaid ? name : "\(name) (body weight)", rules)
    }
}
