//! Reps and bar speed from the watch's motion. See docs/measuring.md.
use crate::bar::{BarError, guarded};

/// The lifts whose bar moves with the wrist.
#[derive(uniffi::Enum)]
pub enum WristExercise {
    Squat,
    BenchPress,
    Deadlift,
}

/// The way up of one rep.
#[derive(uniffi::Record)]
pub struct WristRep {
    /// Seconds since the first sample.
    pub time: f64,
    /// Seconds.
    pub up: f64,
    /// Meters.
    pub distance: f64,
    /// Meters a second.
    pub average_speed: f64,
    /// Meters a second, at the fastest moment.
    pub peak_speed: f64,
}

/// Always rough. It changes no weight, record, trend or plan.
#[derive(uniffi::Record)]
pub struct WristSet {
    /// At least two.
    pub reps: Vec<WristRep>,
    /// How much slower the last rep was than the fastest, from 0 to 1.
    pub slowdown: f64,
    /// Why it is rough, in plain words for the user. At least one.
    pub remarks: Vec<String>,
}

/// Measures the file of one set, or says why not. `logged`: how many reps the user logged, only for a remark. It takes a
/// moment, so don't call it on the main thread.
#[uniffi::export]
pub fn wrist_speed(
    file: &[u8],
    lift: WristExercise,
    logged: Option<u32>,
) -> Result<WristSet, BarError> {
    let lift = match lift {
        WristExercise::Squat => bar::wrist::Lift::Squat,
        WristExercise::BenchPress => bar::wrist::Lift::BenchPress,
        WristExercise::Deadlift => bar::wrist::Lift::Deadlift,
    };
    guarded(|| {
        let set = bar::wrist::measure(file, lift, logged)?;
        Ok(WristSet {
            reps: set
                .reps
                .into_iter()
                .map(|r| WristRep {
                    time: r.time,
                    up: r.up,
                    distance: r.distance,
                    average_speed: r.average,
                    peak_speed: r.peak,
                })
                .collect(),
            slowdown: set.slowdown,
            remarks: set.remarks,
        })
    })
}
