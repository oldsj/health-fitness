import Core
import Store

// The exercises that a doctor or physio said to skip.

/// One of the user's exercises, to choose for a visit.
public struct ExerciseToSkip: Hashable, Sendable, Identifiable {
    /// What the visit keeps. The rules look for this ID, and a name would rule out nothing.
    public let id: String
    /// With what it is done with, if another one has the same name.
    public let name: String
}

extension Lifting {
    /// What the user can choose from, by name.
    public var exercisesToSkip: [ExerciseToSkip] {
        let same = Dictionary(grouping: exercises.values) { $0.name.lowercased() }
        return exercises.map { id, exercise in
            let isAlone = same[exercise.name.lowercased()]?.count == 1
            let equipment = exercise.rules.equipment.words
            return ExerciseToSkip(
                id: id.text, name: isAlone ? exercise.name : "\(exercise.name) (\(equipment))")
        }.sorted { $0.name < $1.name }
    }

    /// The names of the exercises that a visit has ruled out.
    public func skipped(_ avoid: some Sequence<String>) -> [String] {
        let names = Dictionary(uniqueKeysWithValues: exercisesToSkip.map { ($0.id, $0.name) })
        return avoid.filter { RecordID($0) != nil }.map { names[$0] ?? name($0) }.sorted()
    }

    /// What was typed for a visit before there was a list. It rules out nothing, and a guess at the exercise
    /// could be the wrong one, so the user has to pick it.
    public func typed(_ avoid: some Sequence<String>) -> [String] {
        avoid.filter { RecordID($0) == nil }.sorted()
    }
}

extension LiftEquipment {
    fileprivate var words: String {
        switch self {
        case .barbell: "barbell"
        case .dumbbells: "dumbbells"
        case .machine: "machine or cable"
        case .added: "body weight"
        }
    }
}
