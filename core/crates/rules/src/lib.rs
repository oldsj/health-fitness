//! The rules of the app: numbers in, a decision out. No clock, no time zone, no language, no files
//! and no network, so the same input gives the same answer on every device.
//!
//! So far this is the training log, made out of single workouts, and what a sore spot allows today.
//! The app doesn't use it yet: it still asks the Swift package `packages/Core`, and `make core-rust`
//! checks that both answer alike.
//! docs/architecture.md says what is still missing here.
//!
//! Numbers must be finite. IDs are plain ASCII, as the app makes them.
#![forbid(unsafe_code)]
// Without the standard library there is no way to a clock, a file or the network. The compiler
// refuses it.
#![no_std]

extern crate alloc;

mod config;
mod day;
mod limits;
mod log;
pub mod pain;
mod report;
mod running;
mod sessions;

pub use config::{Break, Config, PainConfig, TrainingConfig};
pub use day::Day;
pub use limits::{AreaLimit, Limits, RideLimit, RunKinds};
pub use log::{DayLog, TrainingDay, UnnamedRun};
pub use report::{Cleared, Clearing, Moment, Report};
pub use running::RunBreak;
pub use sessions::{Effort, LegWork, Lift, OtherWorkout, Ride, Run, RunKind, Sessions, Walk};
