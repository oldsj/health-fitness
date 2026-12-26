import Core
import Store

// The exercises that a doctor or physio said to skip.

/// One of the user's exercises, to choose for a visit.
public struct ExerciseToSkip: Hashable, Sendable, Identifiable {
    /// What the visit keeps. The rules look for this ID, and a name would rule out nothing.
    public let id: String
    public let name: String
}

extension Lifting {
    /// What the user can choose from, by name.
    public var exercisesToSkip: [ExerciseToSkip] {
        exercises.map { ExerciseToSkip(id: $0.key.text, name: $0.value.name) }.sorted { $0.name < $1.name }
    }

    /// The names of the exercises that a visit has ruled out.
    public func skipped(_ avoid: some Sequence<String>) -> [String] {
        avoid.filter { RecordID($0) != nil }.map(name).sorted()
    }

    /// What was typed for a visit before there was a list. It rules out nothing, and a guess at the exercise
    /// could be the wrong one, so the user has to pick it.
    public func typed(_ avoid: some Sequence<String>) -> [String] {
        avoid.filter { RecordID($0) == nil }.sorted()
    }
}
