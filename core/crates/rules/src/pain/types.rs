/// Where it hurts. Exercises name the areas they load with the same words.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Debug)]
pub enum BodyArea {
    Foot,
    BackOfHeel,
    Ankle,
    Shin,
    Calf,
    Knee,
    FrontOfThigh,
    BackOfThigh,
    Hip,
    Groin,
    Buttock,
    LowerBack,
    UpperBack,
    Shoulder,
    Elbow,
    Wrist,
}

impl BodyArea {
    /// An issue in the arm or shoulder only affects lifts.
    pub fn affects_running(self) -> bool {
        !matches!(self, BodyArea::Shoulder | BodyArea::Elbow | BodyArea::Wrist)
    }

    /// The four bone questions are asked here, at opening and in every check-in.
    pub fn is_bone_area(self) -> bool {
        matches!(
            self,
            BodyArea::Shin | BodyArea::Foot | BodyArea::Hip | BodyArea::Groin
        )
    }

    /// "Not sure" gets the careful joint limits.
    pub(super) fn tissue(self, answer: TissueAnswer) -> Tissue {
        use {BodyArea::*, TissueAnswer::*};
        match (self, answer) {
            (BackOfHeel, _) => Tissue::Tendon,
            (FrontOfThigh | BackOfThigh | Calf, _) => Tissue::Muscle,
            (Shin, Yes) => Tissue::BoneEdge,
            (Shin, Fleshy) | (Groin, Yes) => Tissue::Muscle,
            (Foot | Knee | Hip, Yes) => Tissue::Tendon,
            _ => Tissue::Joint,
        }
    }
}

/// Which limits an issue follows. Not a diagnosis.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Tissue {
    Tendon,
    Joint,
    Muscle,
    BoneEdge,
    /// Suspected, or healing after a visit.
    BoneStress,
}

/// The one question that picks the limits when no bone question was answered with yes.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum TissueAnswer {
    Yes,
    No,
    /// Shin only: it isn't along the bone, it's in the fleshy part.
    Fleshy,
    NotSure,
}

/// Everything "Any of these?" can report, and the four bone questions. Most serious first, which is
/// the order to name them in.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum PainSign {
    // Stop, wherever it is.
    CantBearWeight,
    LimpWalking,
    GaveWay,
    Numbness,
    Pop,
    BigSwelling,
    /// One calf painful and swollen, warm or red. Possibly a clot: "get this checked today".
    ClotSigns,
    /// Pain of 7 or more. The rules add it to every number that high, so a lower answer from the
    /// other device doesn't hide it. Whoever merges check-ins before that has to save this report
    /// beside the number, with the number's time.
    SeverePain,

    // The bone questions.
    OneSpotOnBone,
    PainAtRest,
    /// Outside the bone areas it means `worse`, not `stop`.
    WalkingHurts,
    SharpHop,

    // Worse.
    LimpRunning,
    Swelling,
    /// A dull spread ache when hopping.
    DullHop,
}

impl PainSign {
    /// The state it leads to: `stop` or `worse`.
    pub fn leads_to(self, area: BodyArea) -> PainState {
        match self {
            PainSign::LimpRunning | PainSign::Swelling | PainSign::DullHop => PainState::Worse,
            PainSign::WalkingHurts if !area.is_bone_area() => PainState::Worse,
            _ => PainState::Stop,
        }
    }

    pub(super) fn suspects_bone(self, area: BodyArea) -> bool {
        match self {
            PainSign::OneSpotOnBone | PainSign::PainAtRest | PainSign::SharpHop => true,
            PainSign::WalkingHurts => area.is_bone_area(),
            _ => false,
        }
    }

    /// Whether a visit that looked at it keeps it quiet for a while. The most serious ones mean
    /// `stop` every time they are reported.
    pub fn can_be_quiet(self) -> bool {
        self > PainSign::SeverePain
    }

    pub(super) fn hurts_walking(self) -> bool {
        matches!(
            self,
            PainSign::CantBearWeight | PainSign::LimpWalking | PainSign::WalkingHurts
        )
    }

    pub(super) fn is_swelling(self) -> bool {
        matches!(
            self,
            PainSign::Swelling | PainSign::BigSwelling | PainSign::ClotSigns
        )
    }

    /// Of the signs that lead to `worse`, the one that names the cause when an issue is opened with
    /// more than one. Swift goes by the alphabet there.
    pub(super) fn opening_order(self) -> i64 {
        match self {
            PainSign::DullHop => 0,
            PainSign::LimpRunning => 1,
            PainSign::Swelling => 2,
            PainSign::WalkingHurts => 3,
            _ => 4,
        }
    }
}

/// From mildest to most serious.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum PainState {
    Resolved,
    Managed,
    Watch,
    Worse,
    Stop,
}

/// The rule behind a state.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum PainCause {
    // Stop, and worse for the milder signs
    Sign(PainSign),
    ToldNotToRun,
    WorseTooLong,
    NotImproving,
    // Worse
    /// The user said so when opening it.
    GettingWorse,
    OverLimitNotSettled,
    OverLimitTwice,
    MorningOverLimit,
    AverageUp,
    SuddenStrain,
    PainOnHealingBone,
    /// Waiting for 2 settled mornings in a row.
    NotYetSettled,
    // Watch
    New,
    /// `worse` just ended.
    Settled,
    ClearedByVisit,
    TooLittleToTell,
    NotWithinLimits,
    // Managed
    AlreadyHad,
    WithinLimits,
    // Resolved
    Calm,
}
