import Foundation

/// Where it hurts. Exercises name the areas they load with the same words.
public enum BodyArea: String, Hashable, Codable, Sendable, CaseIterable, CodingKeyRepresentable, Comparable {
    case foot
    case backOfHeel = "back_of_heel"
    case ankle, shin, calf, knee
    case frontOfThigh = "front_of_thigh"
    case backOfThigh = "back_of_thigh"
    case hip, groin, buttock
    case lowerBack = "lower_back"
    case upperBack = "upper_back"
    case shoulder, elbow, wrist

    public static func < (a: BodyArea, b: BodyArea) -> Bool { a.rawValue < b.rawValue }

    /// An issue in the arm or shoulder only affects lifts.
    public var affectsRunning: Bool {
        switch self {
        case .shoulder, .elbow, .wrist: false
        default: true
        }
    }

    /// The four bone questions are asked here, at opening and in every check-in.
    public var isBoneArea: Bool {
        switch self {
        case .shin, .foot, .hip, .groin: true
        default: false
        }
    }
}

/// Which limits an issue follows. Not a diagnosis.
public enum Tissue: String, Hashable, Codable, Sendable, CaseIterable {
    case tendon, joint, muscle
    case boneEdge = "bone_edge"
    /// Suspected, or healing after a visit.
    case boneStress = "bone_stress"
}

/// The one question that picks the limits when no bone question was answered with yes.
public enum TissueAnswer: String, Hashable, Codable, Sendable {
    case yes, no
    /// Shin only: it isn't along the bone, it's in the fleshy part.
    case fleshy
    case notSure = "not_sure"
}

extension BodyArea {
    /// "Not sure" gets the careful joint limits.
    func tissue(for answer: TissueAnswer) -> Tissue {
        switch (self, answer) {
        case (.backOfHeel, _): .tendon
        case (.frontOfThigh, _), (.backOfThigh, _), (.calf, _): .muscle
        case (.shin, .yes): .boneEdge
        case (.shin, .fleshy), (.groin, .yes): .muscle
        case (.foot, .yes), (.knee, .yes), (.hip, .yes): .tendon
        default: .joint
        }
    }
}

/// Everything "Any of these?" can report, and the four bone questions.
public enum PainSign: String, Hashable, Codable, Sendable, CaseIterable, CodingKeyRepresentable, Comparable {
    // Stop, wherever it is.
    case cantBearWeight = "cant_bear_weight"
    case limpWalking = "limp_walking"
    case gaveWay = "gave_way"
    case numbness
    case pop
    case bigSwelling = "big_swelling"
    /// One calf painful and swollen, warm or red. Possibly a clot: "get this checked today".
    case clotSigns = "clot_signs"
    /// Pain of 7 or more. `Core` adds it to every number that high, so a lower answer from the
    /// other device doesn't hide it. Whoever merges check-ins before `Core` sees them has to save
    /// this report beside the number, with the number's time.
    case severePain = "severe_pain"

    // The bone questions.
    case oneSpotOnBone = "one_spot_on_bone"
    case painAtRest = "pain_at_rest"
    /// The third bone question. Outside the bone areas it means `worse`, not `stop`.
    case walkingHurts = "walking_hurts"
    case sharpHop = "sharp_hop"

    // Worse.
    case limpRunning = "limp_running"
    case swelling
    /// A dull spread ache when hopping.
    case dullHop = "dull_hop"

    public static func < (a: PainSign, b: PainSign) -> Bool { a.rawValue < b.rawValue }

    /// The state it leads to: `stop` or `worse`.
    public func leads(to area: BodyArea) -> PainState {
        switch self {
        case .limpRunning, .swelling, .dullHop: .worse
        case .walkingHurts: area.isBoneArea ? .stop : .worse
        default: .stop
        }
    }

    func suspectsBone(in area: BodyArea) -> Bool {
        switch self {
        case .oneSpotOnBone, .painAtRest, .sharpHop: true
        case .walkingHurts: area.isBoneArea
        default: false
        }
    }

    /// Whether a visit that looked at it keeps it quiet for a while. The most serious ones
    /// mean `stop` every time they are reported.
    public var canBeQuiet: Bool {
        switch self {
        case .cantBearWeight, .limpWalking, .gaveWay, .numbness, .pop, .bigSwelling, .clotSigns, .severePain:
            false
        case .oneSpotOnBone, .painAtRest, .walkingHurts, .sharpHop, .limpRunning, .swelling, .dullHop:
            true
        }
    }

    var hurtsWalking: Bool { [.cantBearWeight, .limpWalking, .walkingHurts].contains(self) }
    var isSwelling: Bool { [.swelling, .bigSwelling, .clotSigns].contains(self) }
}

/// From mildest to most serious.
public enum PainState: String, Hashable, Codable, Sendable, CaseIterable, Comparable {
    case resolved, managed, watch, worse, stop

    public static func < (a: PainState, b: PainState) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// The rule behind a state.
public enum PainCause: Hashable, Codable, Sendable {
    // stop, and worse for the milder signs
    case sign(PainSign)
    case toldNotToRun
    case worseTooLong
    case notImproving
    // worse
    /// The user said so when opening it.
    case gettingWorse
    case overLimitNotSettled
    case overLimitTwice
    case morningOverLimit
    case averageUp
    case suddenStrain
    case painOnHealingBone
    /// Waiting for 2 settled mornings in a row.
    case notYetSettled
    // watch
    case new
    /// `worse` just ended.
    case settled
    case clearedByVisit
    case tooLittleToTell
    case notWithinLimits
    // managed
    case alreadyHad
    case withinLimits
    // resolved
    case calm
}
