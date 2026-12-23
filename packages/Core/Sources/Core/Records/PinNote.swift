/// What is said once about a pinned card. A pin never changes the plan.
public enum PinNote: Hashable, Sendable {
    /// "It goes up by itself each time you make your sets." With the only workout it is in,
    /// if there are others it could be in too.
    case goesUpByItself(onlyIn: String?)
    /// "Your weekly quality run is what helps most."
    case qualityRunHelps
    /// "One quality run a week would help. Change your week?"
    case addQualityRun
    /// The only way to a build-up.
    case addAsRace
    /// "Leg lifts help. Nothing is planned for it."
    case legLiftsHelp

    /// `nil` for a lift that isn't in any workout.
    public init?(
        _ subject: RecordSubject, workouts: [LiftWorkout], hasQualityRun: Bool, hasDate: Bool = false
    ) {
        switch subject {
        case .lift(let exerciseID):
            let homes = workouts.filter { $0.slots.contains { $0.exerciseID == exerciseID } }
            guard let first = homes.first else { return nil }
            self = .goesUpByItself(onlyIn: homes.count == 1 && workouts.count > 1 ? first.id : nil)
        case .run(let distance):
            if hasDate || distance == .half || distance == .marathon {
                self = .addAsRace
            } else {
                self = hasQualityRun ? .qualityRunHelps : .addQualityRun
            }
        case .jump: self = .legLiftsHelp
        }
    }
}
