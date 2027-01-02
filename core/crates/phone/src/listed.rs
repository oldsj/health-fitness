//! The types of `rules`, listed once more for UniFFI.
//!
//! **Every field is here by its name.** A new one in `rules` doesn't compile here until it is added, and then not in
//! Swift until somebody fills it, so no limit gets lost on the way. What each one means is written in `rules`.
use std::collections::{BTreeMap, BTreeSet, HashMap};

use uniffi::deps::anyhow::anyhow;

// What UniFFI has no type for

pub(crate) type RulesDay = rules::Day;
uniffi::custom_type!(RulesDay, String, {
    remote,
    try_lift: |text| rules::Day::parse(&text).ok_or_else(|| anyhow!("no such day")),
    lower: |day| day.to_string(),
});

/// In seconds from any moment, the same one for all of them.
pub(crate) type RulesMoment = rules::Moment;
uniffi::custom_type!(RulesMoment, f64, {
    remote,
    try_lift: |seconds| rules::Moment::new(seconds).ok_or_else(|| anyhow!("no such time")),
    lower: |moment| moment.seconds(),
});

pub(crate) type RulesCount = usize;
uniffi::custom_type!(RulesCount, i64, {
    remote,
    try_lift: |count| Ok(usize::try_from(count)?),
    lower: |count| i64::try_from(count).unwrap_or(i64::MAX),
});

pub(crate) type RulesDaySet = BTreeSet<rules::Day>;
uniffi::custom_type!(RulesDaySet, Vec<RulesDay>, {
    remote,
    try_lift: |days| Ok(days.into_iter().collect()),
    lower: |days| days.into_iter().collect(),
});

pub(crate) type RulesTextSet = BTreeSet<String>;
uniffi::custom_type!(RulesTextSet, Vec<String>, {
    remote,
    try_lift: |texts| Ok(texts.into_iter().collect()),
    lower: |texts| texts.into_iter().collect(),
});

pub(crate) type RulesSignSet = BTreeSet<rules::pain::PainSign>;
uniffi::custom_type!(RulesSignSet, Vec<RulesPainSign>, {
    remote,
    try_lift: |signs| Ok(signs.into_iter().collect()),
    lower: |signs| signs.into_iter().collect(),
});

/// From the weekday, 1 for Monday.
pub(crate) type RulesFreeDays = BTreeMap<i64, rules::FreeDay>;
uniffi::custom_type!(RulesFreeDays, HashMap<i64, RulesFreeDay>, {
    remote,
    try_lift: |days| Ok(days.into_iter().collect()),
    lower: |days| days.into_iter().collect(),
});

/// The reports of one sign.
#[derive(uniffi::Record)]
pub struct RulesSignReports {
    pub sign: RulesPainSign,
    pub reports: Vec<RulesReport>,
}

pub(crate) type RulesSigns = BTreeMap<rules::pain::PainSign, Vec<rules::Report>>;
uniffi::custom_type!(RulesSigns, Vec<RulesSignReports>, {
    remote,
    try_lift: |signs| Ok(joined(signs.into_iter().map(|it| (it.sign, it.reports)))),
    lower: |signs| signs.into_iter().map(|(sign, reports)| RulesSignReports { sign, reports }).collect(),
});

#[derive(uniffi::Record)]
pub struct RulesEmergencyReports {
    pub sign: RulesEmergencySign,
    pub reports: Vec<RulesReport>,
}

pub(crate) type RulesEmergencies = BTreeMap<rules::EmergencySign, Vec<rules::Report>>;
uniffi::custom_type!(RulesEmergencies, Vec<RulesEmergencyReports>, {
    remote,
    try_lift: |signs| Ok(joined(signs.into_iter().map(|it| (it.sign, it.reports)))),
    lower: |signs| signs.into_iter().map(|(sign, reports)| RulesEmergencyReports { sign, reports }).collect(),
});

/// A sign that is there twice keeps all of its reports.
fn joined<Sign: Ord>(
    signs: impl Iterator<Item = (Sign, Vec<rules::Report>)>,
) -> BTreeMap<Sign, Vec<rules::Report>> {
    let mut all: BTreeMap<Sign, Vec<rules::Report>> = BTreeMap::new();
    for (sign, reports) in signs {
        all.entry(sign).or_default().extend(reports);
    }
    all
}

#[derive(uniffi::Record)]
pub struct RulesFeltAt {
    pub at: RulesMoment,
    pub feel: RulesFeel,
}

pub(crate) type RulesFelt = (rules::Moment, rules::Feel);
uniffi::custom_type!(RulesFelt, RulesFeltAt, {
    remote,
    try_lift: |it| Ok((it.at, it.feel)),
    lower: |it| RulesFeltAt { at: it.0, feel: it.1 },
});

/// Both days are in it.
#[derive(uniffi::Record)]
pub struct RulesDaysBetween {
    pub first: RulesDay,
    pub last: RulesDay,
}

pub(crate) type RulesGap = (rules::Day, rules::Day);
uniffi::custom_type!(RulesGap, RulesDaysBetween, {
    remote,
    try_lift: |it| Ok((it.first, it.last)),
    lower: |it| RulesDaysBetween { first: it.0, last: it.1 },
});

/// How many of each in a week.
#[derive(uniffi::Record)]
pub struct RulesRunMix {
    pub long: i64,
    pub quality: i64,
    pub easy: i64,
}

pub(crate) type RulesRuns = [i64; 3];
uniffi::custom_type!(RulesRuns, RulesRunMix, {
    remote,
    try_lift: |it| Ok([it.long, it.quality, it.easy]),
    lower: |runs| {
        let [long, quality, easy] = runs;
        RulesRunMix { long, quality, easy }
    },
});

// Asked and answered

pub(crate) type RulesAskedDay = rules::AskedDay;
#[uniffi::remote(Record)]
pub struct RulesAskedDay {
    pub day: RulesDay,
    pub workouts: Option<Vec<RulesAskedWorkout>>,
}

pub(crate) type RulesAskedWorkout = rules::AskedWorkout;
#[uniffi::remote(Record)]
pub struct RulesAskedWorkout {
    pub kind: RulesAskedKind,
    pub length: Option<RulesLength>,
    pub steps: Vec<RulesBlock>,
}

pub(crate) type RulesAskedKind = rules::AskedKind;
#[uniffi::remote(Enum)]
pub enum RulesAskedKind {
    Run(RulesRunKind),
    Lift,
    Ride,
    Walk,
}

pub(crate) type RulesWord = rules::Word;
#[uniffi::remote(Enum)]
pub enum RulesWord {
    Fits,
    FitsBut(Vec<RulesWhy>),
    NotPossible(Vec<RulesWhy>),
}

pub(crate) type RulesWhy = rules::Why;
#[uniffi::remote(Enum)]
pub enum RulesWhy {
    Day(RulesRuleId, RulesOutside),
    Week(RulesWeekRule),
    NoDistance,
    TooMany,
    TooLong { minutes: i64 },
    MoreThanUsual { most_km: Option<f64> },
    TooEarly,
    RaceDay,
    RaceWeek,
    CostsRace,
    AlreadyTrained,
    CheckIn,
    NotKnown(RulesUnknown),
}

pub(crate) type RulesUnknown = rules::Unknown;
#[uniffi::remote(Enum)]
pub enum RulesUnknown {
    Plan(RulesDay),
    Sync(RulesDay),
    Distance(RulesDay),
    UsualWeek,
    NearRace,
    Time { minutes: i64 },
    RideTime,
    Illness,
}

pub(crate) type RulesOutside = rules::Outside;
#[uniffi::remote(Enum)]
pub enum RulesOutside {
    AnyRun,
    Kind(RulesRunKind),
    TooFar { most_km: f64 },
    RunsInWeek { most: i64 },
    DayBetweenRuns,
    ShareOfWeek { most_km: f64 },
    WeekGrows { most_km: f64 },
    WalkingBreaks,
    AreBreaksEnough,
    IsShareKept { share: f64 },
    Ride,
    OnlyByChoice,
    Walk,
    Lift,
    OnlyLightLift,
    LiftSparesArea,
}

pub(crate) type RulesWeekRule = rules::WeekRule;
#[uniffi::remote(Enum)]
pub enum RulesWeekRule {
    HardDaysApart,
    FreshLegs,
    LiftsApart,
    NoLiftOnLongRun,
    RestDays,
    FreeDays,
}

pub(crate) type RulesRuleId = rules::RuleId;
#[uniffi::remote(Enum)]
pub enum RulesRuleId {
    Emergency,
    Ill,
    Stop,
    AlreadyTrained,
    GettingWorse,
    AfterRace,
    RestDue,
    RunDown,
    TakeItEasy,
    Spacing,
    PainLimits,
    DistanceCap,
    BackFromBreak,
    RaceWeek,
    Time,
    OldData,
}

pub(crate) type RulesRunKind = rules::RunKind;
#[uniffi::remote(Enum)]
pub enum RulesRunKind {
    Easy,
    Long,
    Quality,
    Race,
}

pub(crate) type RulesBlock = rules::Block;
#[uniffi::remote(Record)]
pub struct RulesBlock {
    pub repeats: i64,
    pub steps: Vec<RulesStep>,
}

pub(crate) type RulesStep = rules::Step;
#[uniffi::remote(Record)]
pub struct RulesStep {
    pub effort: RulesStepEffort,
    pub length: RulesLength,
}

pub(crate) type RulesStepEffort = rules::StepEffort;
#[uniffi::remote(Enum)]
pub enum RulesStepEffort {
    Walk,
    Easy,
    Threshold,
    Hard,
}

pub(crate) type RulesLength = rules::Length;
#[uniffi::remote(Enum)]
pub enum RulesLength {
    Seconds(f64),
    Km(f64),
}

// The week

pub(crate) type RulesWeek = rules::Week;
#[uniffi::remote(Record)]
pub struct RulesWeek {
    pub free_days: RulesFreeDays,
    pub days_off: RulesDaySet,
    pub max_train_days: i64,
    pub lift_rest_days: i64,
    pub race_km: Option<f64>,
    pub paces: RulesPaces,
}

pub(crate) type RulesFreeDay = rules::FreeDay;
#[uniffi::remote(Record)]
pub struct RulesFreeDay {
    pub minutes: Option<i64>,
    pub allows_two: bool,
}

pub(crate) type RulesPaces = rules::Paces;
#[uniffi::remote(Record)]
pub struct RulesPaces {
    pub best: Option<RulesBestResult>,
    pub hard_runs: Vec<RulesHardRun>,
}

pub(crate) type RulesBestResult = rules::BestResult;
#[uniffi::remote(Record)]
pub struct RulesBestResult {
    pub day: RulesDay,
    pub km: f64,
    pub seconds: f64,
}

pub(crate) type RulesHardRun = rules::HardRun;
#[uniffi::remote(Record)]
pub struct RulesHardRun {
    pub day: RulesDay,
    pub result: Option<RulesHardResult>,
}

pub(crate) type RulesHardResult = rules::HardResult;
#[uniffi::remote(Enum)]
pub enum RulesHardResult {
    OnTarget,
    TooHard,
    Between,
}

// What is known

pub(crate) type RulesDayLog = rules::DayLog;
#[uniffi::remote(Record)]
pub struct RulesDayLog {
    pub days: Vec<RulesTrainingDay>,
    pub from: Option<RulesDay>,
    pub through: RulesDay,
    pub stated_longest_km: Option<f64>,
    pub usual_lift_sets: Option<i64>,
    pub has_empty_start: bool,
    pub gap: Option<RulesGap>,
}

pub(crate) type RulesTrainingDay = rules::TrainingDay;
#[uniffi::remote(Record)]
pub struct RulesTrainingDay {
    pub day: RulesDay,
    pub run_km: f64,
    pub longest_run_km: f64,
    pub race_km: f64,
    pub possible_race_km: Option<f64>,
    pub runs: i64,
    pub has_unknown_km: bool,
    pub lifts: i64,
    pub is_training: bool,
    pub is_only_other: bool,
    pub is_only_walk: bool,
    pub has_hard_run: bool,
    pub is_hard_guess: bool,
    pub has_heavy_legs: bool,
    pub quality_runs: i64,
    pub unnamed: Vec<RulesUnnamedRun>,
    pub steady_km: f64,
    pub steady_minutes: f64,
    pub load: Option<f64>,
    pub least_load: Option<f64>,
    pub sessions: RulesTextSet,
}

pub(crate) type RulesUnnamedRun = rules::UnnamedRun;
#[uniffi::remote(Record)]
pub struct RulesUnnamedRun {
    pub km: f64,
    pub is_hard: Option<bool>,
}

pub(crate) type RulesWellbeingDay = rules::WellbeingDay;
#[uniffi::remote(Record)]
pub struct RulesWellbeingDay {
    pub day: RulesDay,
    pub feel: Option<RulesFelt>,
    pub ill: Vec<RulesReport>,
    pub emergencies: RulesEmergencies,
}

pub(crate) type RulesFeel = rules::Feel;
#[uniffi::remote(Enum)]
pub enum RulesFeel {
    Fine,
    Tired,
    Ill,
}

pub(crate) type RulesEmergencySign = rules::EmergencySign;
#[uniffi::remote(Enum)]
pub enum RulesEmergencySign {
    ChestPain,
    Fainted,
    ShortOfBreath,
    ChestFaintOrBreath,
    BackNerves,
    PainWithEffort,
    AlmostFainted,
    RacingHeart,
}

pub(crate) type RulesReport = rules::Report;
#[uniffi::remote(Record)]
pub struct RulesReport {
    pub at: RulesMoment,
    pub device_id: String,
    pub cleared: Option<RulesClearing>,
    pub easy_only_since: Option<RulesDay>,
}

pub(crate) type RulesClearing = rules::Clearing;
#[uniffi::remote(Record)]
pub struct RulesClearing {
    pub reason: RulesCleared,
    pub day: RulesDay,
    pub at: RulesMoment,
}

pub(crate) type RulesCleared = rules::Cleared;
#[uniffi::remote(Enum)]
pub enum RulesCleared {
    Mistake,
    Passed,
    Doctor,
}

pub(crate) type RulesRecovery = rules::Recovery;
#[uniffi::remote(Record)]
pub struct RulesRecovery {
    pub day: RulesDay,
    pub status: RulesRecoveryStatus,
    pub knows_sleep: bool,
    pub cautions: Vec<RulesRecoveryCaution>,
}

pub(crate) type RulesRecoveryStatus = rules::RecoveryStatus;
#[uniffi::remote(Enum)]
pub enum RulesRecoveryStatus {
    Scored(RulesRecoveryScore),
    Waiting,
    Unknown,
}

pub(crate) type RulesRecoveryScore = rules::RecoveryScore;
#[uniffi::remote(Record)]
pub struct RulesRecoveryScore {
    pub band: RulesRecoveryBand,
    pub has_heart: bool,
    pub is_full: bool,
}

pub(crate) type RulesRecoveryBand = rules::RecoveryBand;
#[uniffi::remote(Enum)]
pub enum RulesRecoveryBand {
    Ready,
    Low,
    VeryLow,
}

pub(crate) type RulesRecoveryCaution = rules::RecoveryCaution;
#[uniffi::remote(Enum)]
pub enum RulesRecoveryCaution {
    Low,
    VeryLow,
    VeryLowTwoMornings,
    SleptShort,
    HrvTrendLow,
}

// Sore spots

pub(crate) type RulesPainIssue = rules::pain::PainIssue;
#[uniffi::remote(Record)]
pub struct RulesPainIssue {
    pub id: String,
    pub area: RulesBodyArea,
    pub side: Option<RulesBodySide>,
    pub opened_on: RulesDay,
    pub signs: RulesSigns,
    pub tissue_answer: RulesTissueAnswer,
    pub strained_on: Option<RulesDay>,
    pub already_had: Option<RulesAlreadyHad>,
    pub before: RulesRunningBefore,
    pub is_short_strip: bool,
    pub waits_until_pain_free: bool,
}

pub(crate) type RulesBodySide = rules::pain::BodySide;
#[uniffi::remote(Enum)]
pub enum RulesBodySide {
    Left,
    Right,
}

pub(crate) type RulesAlreadyHad = rules::pain::AlreadyHad;
#[uniffi::remote(Record)]
pub struct RulesAlreadyHad {
    pub since: RulesDay,
    pub trend: RulesTrend,
    pub usual_during: i64,
    pub usual_morning: i64,
}

pub(crate) type RulesTrend = rules::pain::Trend;
#[uniffi::remote(Enum)]
pub enum RulesTrend {
    Better,
    Steady,
    Worse,
}

pub(crate) type RulesRunningBefore = rules::pain::RunningBefore;
#[uniffi::remote(Record)]
pub struct RulesRunningBefore {
    pub usual_week_km: Option<f64>,
    pub known_days_week_km: Option<f64>,
    pub has_run_in_90_days: Option<bool>,
    pub two_week_average_km: Option<f64>,
    pub longest_km: Option<f64>,
    pub run_days_last_week: Option<i64>,
    pub run_days_week_before: Option<i64>,
    pub lift_days_last_week: Option<i64>,
    pub lift_days_week_before: Option<i64>,
}

pub(crate) type RulesPainCheckIn = rules::pain::PainCheckIn;
#[uniffi::remote(Record)]
pub struct RulesPainCheckIn {
    pub issue_id: String,
    pub day: RulesDay,
    pub moment: RulesCheckInMoment,
    pub session: Option<RulesPainSession>,
    pub during: Option<RulesPainLevel>,
    pub this_morning: Option<RulesPainLevel>,
    pub signs_answered: bool,
    pub signs: RulesSigns,
}

pub(crate) type RulesCheckInMoment = rules::pain::CheckInMoment;
#[uniffi::remote(Enum)]
pub enum RulesCheckInMoment {
    Morning,
    AfterSession { id: String },
}

pub(crate) type RulesPainSession = rules::pain::PainSession;
#[uniffi::remote(Record)]
pub struct RulesPainSession {
    pub id: Option<String>,
    pub day: RulesDay,
    pub kind: RulesSessionKind,
}

pub(crate) type RulesSessionKind = rules::pain::SessionKind;
#[uniffi::remote(Enum)]
pub enum RulesSessionKind {
    Lift,
    Ride,
    Run,
}

pub(crate) type RulesPainLevel = rules::pain::PainLevel;
#[uniffi::remote(Record)]
pub struct RulesPainLevel {
    pub at: RulesMoment,
    pub value: i64,
}

pub(crate) type RulesVisit = rules::pain::Visit;
#[uniffi::remote(Record)]
pub struct RulesVisit {
    pub id: String,
    pub issue_id: String,
    pub date: RulesDay,
    pub at: RulesMoment,
    pub seen_by: RulesSeenBy,
    pub pain_that_day: i64,
    pub result: RulesVisitResult,
    pub riding_ok: Option<bool>,
    pub tissue: Option<RulesTissue>,
    pub limits: Option<RulesVisitLimits>,
    pub signs: RulesSignSet,
    pub replaces: Option<String>,
}

pub(crate) type RulesSeenBy = rules::pain::SeenBy;
#[uniffi::remote(Enum)]
pub enum RulesSeenBy {
    Doctor,
    Physio,
    Other,
}

pub(crate) type RulesVisitResult = rules::pain::VisitResult;
#[uniffi::remote(Enum)]
pub enum RulesVisitResult {
    Ok,
    NoRunning { until: Option<RulesDay> },
    Withdrawn,
}

pub(crate) type RulesVisitLimits = rules::pain::VisitLimits;
#[uniffi::remote(Record)]
pub struct RulesVisitLimits {
    pub max_pain: Option<i64>,
    pub longest_run_km: Option<f64>,
    pub runs_per_week: Option<i64>,
    pub no_speed: bool,
    pub no_hills: bool,
    pub avoid_exercises: RulesTextSet,
    pub until: Option<RulesDay>,
}

pub(crate) type RulesBodyArea = rules::pain::BodyArea;
#[uniffi::remote(Enum)]
pub enum RulesBodyArea {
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

pub(crate) type RulesTissue = rules::pain::Tissue;
#[uniffi::remote(Enum)]
pub enum RulesTissue {
    Tendon,
    Joint,
    Muscle,
    BoneEdge,
    BoneStress,
}

pub(crate) type RulesTissueAnswer = rules::pain::TissueAnswer;
#[uniffi::remote(Enum)]
pub enum RulesTissueAnswer {
    Yes,
    No,
    Fleshy,
    NotSure,
}

pub(crate) type RulesPainSign = rules::pain::PainSign;
#[uniffi::remote(Enum)]
pub enum RulesPainSign {
    CantBearWeight,
    LimpWalking,
    GaveWay,
    Numbness,
    Pop,
    BigSwelling,
    ClotSigns,
    SeverePain,
    OneSpotOnBone,
    PainAtRest,
    WalkingHurts,
    SharpHop,
    LimpRunning,
    Swelling,
    DullHop,
}

// The config

pub(crate) type RulesConfig = rules::Config;
#[uniffi::remote(Record)]
pub struct RulesConfig {
    pub pain: RulesPainConfig,
    pub training: RulesTrainingConfig,
    pub caution: RulesCautionConfig,
    pub plan: RulesPlanConfig,
}

pub(crate) type RulesPainConfig = rules::PainConfig;
#[uniffi::remote(Record)]
pub struct RulesPainConfig {
    pub tendon_max: i64,
    pub joint_max: i64,
    pub muscle_max: i64,
    pub bone_edge_max: i64,
    pub ceiling: i64,
    pub severe: i64,
    pub settled_max: i64,
    pub worse_days_to_stop: i64,
    pub watch_days_to_stop: i64,
    pub better_by: f64,
    pub average_up_to_worse: f64,
    pub average_up_to_watch: f64,
    pub settled_mornings: i64,
    pub muscle_strain_days: i64,
    pub managed_after_days: i64,
    pub min_check_ins: RulesCount,
    pub resolved_after_days: i64,
    pub resolved_max: i64,
    pub known_min_days: i64,
    pub known_min_runs: i64,
    pub known_min_lifts: i64,
    pub known_hold_days: i64,
    pub review_quiet_days: i64,
    pub review_extra_pain: i64,
    pub suggest_visit_days: i64,
    pub deep_hip_suggest_days: i64,
    pub step: f64,
    pub return_step: f64,
    pub time_off_days: i64,
    pub watch_share: f64,
    pub after_worse_share: f64,
    pub runs_before_quality: i64,
    pub tendon_quiet_max: i64,
    pub joint_max_share_of_week: f64,
    pub bone_edge_week_share: f64,
    pub bone_return_step: f64,
    pub bone_edge_quality_after_days: i64,
    pub bone_edge_after_over_share: f64,
    pub bone_edge_runs_after_over: i64,
    pub bone_stress_week_share: f64,
    pub bone_stress_quality_share: f64,
    pub emergency_undo_minutes: f64,
}

pub(crate) type RulesTrainingConfig = rules::TrainingConfig;
#[uniffi::remote(Record)]
pub struct RulesTrainingConfig {
    pub run_step: f64,
    pub run_step_risk_accepted: f64,
    pub run_cap_floor_km: f64,
    pub race_asks_above: f64,
    pub race_asks_from_km: f64,
    pub min_usual_week_km: f64,
    pub join_runs_within_minutes: f64,
    pub acwr_high: f64,
    pub acwr_min_usual_km: f64,
    pub load_min_usual: f64,
    pub max_days_in_row: i64,
    pub rest_ride_max_minutes: f64,
    pub long_walk_minutes: f64,
    pub easy_effort: f64,
    pub long_effort: f64,
    pub quality_effort: f64,
    pub lift_effort: f64,
    pub other_effort: f64,
    pub hard_effort: f64,
    pub heavy_leg_sets: i64,
    pub minutes_per_set: f64,
    pub unknown_lift_sets: i64,
    pub lift_max_minutes: f64,
    pub other_app_lift_minutes: f64,
    pub counts_from_minutes: f64,
    pub start_runs_per_week: i64,
    pub breaks: Vec<RulesBreak>,
    pub races: Vec<RulesRaceRecovery>,
}

pub(crate) type RulesBreak = rules::Break;
#[uniffi::remote(Record)]
pub struct RulesBreak {
    pub days_off: i64,
    pub share: f64,
    pub is_run_walk: bool,
}

pub(crate) type RulesRaceRecovery = rules::RaceRecovery;
#[uniffi::remote(Record)]
pub struct RulesRaceRecovery {
    pub km: f64,
    pub rest_days: i64,
    pub easy_until_day: i64,
}

pub(crate) type RulesCautionConfig = rules::CautionConfig;
#[uniffi::remote(Record)]
pub struct RulesCautionConfig {
    pub easy: i64,
    pub rest: i64,
}

pub(crate) type RulesPlanConfig = rules::PlanConfig;
#[uniffi::remote(Record)]
pub struct RulesPlanConfig {
    pub level: RulesTrainingLevel,
    pub runs: RulesRuns,
    pub is_mix_guessed: bool,
    pub long_share_max: f64,
    pub run_walk_weeks: i64,
    pub pace_minutes: f64,
    pub derived_max_days: i64,
    pub week_step: f64,
    pub week_step_km: f64,
    pub quality_due_weeks: i64,
    pub lifts_before_normal: i64,
}

pub(crate) type RulesTrainingLevel = rules::TrainingLevel;
#[uniffi::remote(Enum)]
pub enum RulesTrainingLevel {
    Relaxed,
    Normal,
    Aggressive,
}
