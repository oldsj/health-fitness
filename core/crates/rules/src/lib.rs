//! The rules of the app: numbers in, a decision out. No clock, no time zone, no language, no files
//! and no network, so the same input gives the same answer on every device.
//!
//! So far this is the training log, made out of single workouts, what a sore spot allows today, and
//! with every other rule what the day may hold at most, and each day after it. And `WeekCheck` says for
//! each day of a week that is given whether it fits. The app doesn't use it yet: it still asks the Swift package `packages/Core`, and `make core-rust` checks that both answer
//! alike.
//! docs/architecture.md says what is still missing here.
//!
//! Numbers must be finite. IDs are plain ASCII, as the app makes them.
#![forbid(unsafe_code)]
// Without the standard library there is no way to a clock, a file or the network. The compiler
// refuses it.
#![no_std]

extern crate alloc;

mod ahead;
mod caution;
mod config;
mod daily;
mod day;
mod limits;
mod load;
mod log;
mod meters;
mod paces;
pub mod pain;
mod planned;
mod report;
mod running;
mod sessions;
mod start;
mod week;
mod wellbeing;
mod workout;

pub use ahead::DaysAhead;
pub use caution::{
    Caution, CautionSign, Recovery, RecoveryBand, RecoveryCaution, RecoveryScore, RecoveryStatus,
};
pub use config::{
    Break, CautionConfig, Config, PainConfig, PlanConfig, RaceRecovery, TrainingConfig,
    TrainingLevel,
};
pub use daily::{DailyInput, DailyRules, FiredRule, MissingInput, RuleId, RuleReason};
pub use day::Day;
pub use limits::{AreaLimit, LiftLimit, Limits, RideLimit, RunKinds};
pub use log::{DayLog, TrainingDay, UnnamedRun};
pub use meters::{meters_at_least, meters_at_most};
pub use paces::{
    BestResult, Block, HardResult, HardRun, Length, Paces, RunLength, Step, StepEffort,
};
pub use report::{Cleared, Clearing, Moment, Report};
pub use running::{AfterRace, DistanceUnit, RunBreak};
pub use sessions::{Effort, LegWork, Lift, OtherWorkout, Ride, Run, RunKind, Sessions, Walk};
pub use week::{
    AskedDay, AskedKind, AskedWorkout, FreeDay, Outside, Week, WeekCheck, WeekRule, Why, Word,
};
pub use wellbeing::{EmergencySign, Feel, Wellbeing, WellbeingDay};
pub use workout::{EarlierPlan, PlannedLift, PlannedRun, Workout, WorkoutKind};
