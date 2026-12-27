import Core
import Foundation

/// A run as its parts, in order and with the repeats written out. Made once, at Start.
public struct RunScript: Hashable, Codable, Sendable {
    public typealias Length = RunDetails.Length
    public typealias Target = RunDetails.Step.Target

    /// The run's own ID. Its workout in Health and its record have the same one.
    public var id: UUID
    /// The pick that it came from.
    public var pickID: UUID?
    /// "Easy run".
    public var title: String
    public var kind: WorkoutKind
    /// How hard its hard parts should feel, from 1 to 10. `nil` if the plan doesn't say.
    public var effort: Int?
    public var unit: DistanceUnit
    public var isIndoor: Bool
    /// The furthest today's limits let it go. `nil` is unknown, and then nothing can be added.
    public var mostKm: Double?
    /// For an easy run without parts: stay under this many beats a minute. Parts have their own.
    public var maxHeartRate: Int?
    public var parts: [Part]

    public init(
        id: UUID = UUID(), pickID: UUID? = nil, title: String, kind: WorkoutKind = .easy, effort: Int? = nil,
        unit: DistanceUnit, isIndoor: Bool = false, mostKm: Double? = nil,
        maxHeartRate: Int? = nil, parts: [Part]
    ) {
        self.id = id
        self.pickID = pickID
        self.title = title
        self.kind = kind
        self.effort = effort
        self.unit = unit
        self.isIndoor = isIndoor
        self.mostKm = mostKm
        self.maxHeartRate = maxHeartRate
        self.parts = parts
    }

    public struct Part: Hashable, Codable, Sendable {
        public enum Role: String, Hashable, Codable, Sendable {
            case warmUp = "warm_up"
            /// The main part of an easy or long run, and the running in a run with walking breaks.
            case run
            case hard
            /// Fast and relaxed.
            case quick
            case recovery
            case walk
            case coolDown = "cool_down"

            /// The parts that repeats are about.
            public var isFast: Bool { self == .hard || self == .quick }
        }

        public var role: Role
        public var length: Length
        public var target: Target?
        /// "3 of 5". 1 of 1 for a part that isn't repeated.
        public var number: Int
        public var of: Int
        /// The user asked for one more during the run.
        public var isAdded = false

        public init(_ role: Role, _ length: Length, target: Target? = nil, number: Int = 1, of: Int = 1) {
            self.role = role
            self.length = length
            self.target = target
            self.number = number
            self.of = of
        }

        /// Stay under this many beats a minute.
        public var maxHeartRate: Int? {
            if case .heartRate(let most) = target { most } else { nil }
        }
    }
}

// The one place where the plan's own words become parts.
extension RunScript {
    /// `nil` if the workout isn't a run with something to do.
    ///
    /// - Parameter isIndoor: On a treadmill nothing measures distance well. So its parts by distance become
    ///   parts by time, at the user's own pace, and nothing asks for a pace: hard parts go by feel.
    public init?(
        _ workout: Workout, id: UUID = UUID(), pickID: UUID? = nil, unit: DistanceUnit, isIndoor: Bool = false
    ) {
        guard workout.kind.isRun, let run = workout.run else { return nil }
        let secondsPerKm = workout.minutes.flatMap { run.km > 0 ? Double($0) * 60 / run.km : nil }
        var parts: [Part] = []
        for (index, block) in run.blocks.enumerated() {
            for number in 1...max(1, block.repeats) {
                for step in block.steps {
                    let isAlone = block.repeats == 1 && block.steps.count == 1
                    let role = Part.Role(
                        step, isFirst: isAlone && index == 0, isLast: isAlone && index == run.blocks.count - 1
                    )
                    var length = step.length
                    if isIndoor, case .km(let km) = length, let secondsPerKm {
                        length = .seconds(Int((km * secondsPerKm).rounded()))
                    }
                    // Picks from before there were targets have one limit for the whole workout.
                    let limit = role.isFast || role == .walk ? nil : workout.maxHeartRate
                    var target = step.target ?? limit.map { .heartRate(atMost: $0) }
                    if isIndoor, case .pace = target { target = .feel }
                    parts.append(
                        Part(role, length, target: target, number: number, of: max(1, block.repeats)))
                }
            }
        }
        guard !parts.isEmpty || workout.isFree else { return nil }
        self.init(
            id: id, pickID: pickID, title: workout.title, kind: workout.kind,
            effort: workout.isFree ? nil : run.effort, unit: unit,
            isIndoor: isIndoor, mostKm: run.mostKm, parts: parts)
    }
}

extension RunScript.Part.Role {
    /// Picks from before there were roles say only `easy`. The first and the last of those, on their own,
    /// are the warm-up and the cool-down.
    fileprivate init(_ step: RunDetails.Step, isFirst: Bool, isLast: Bool) {
        self =
            switch (step.role, step.kind) {
            case (.warmUp, _): .warmUp
            case (.recovery, _): .recovery
            case (.coolDown, _): .coolDown
            case (.quick, _): .quick
            case (nil, .run): .run
            case (nil, .hard): .hard
            case (nil, .walk): .walk
            case (nil, .easy): isFirst ? .warmUp : isLast ? .coolDown : .recovery
            }
    }
}
