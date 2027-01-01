//! The last check that every workout has to pass.
use alloc::collections::BTreeSet;

use crate::pain::BodyArea;
use crate::{AreaLimit, LiftLimit, Limits, RideLimit, RunKind, RunKinds};

/// A workout as the app would show it, as far as a limit is about it.
#[derive(Clone, PartialEq, Debug)]
pub struct Workout {
    pub kind: WorkoutKind,
    /// The planned time. `None` for rest and a race.
    pub minutes: Option<i64>,
    /// Lighter or shorter than usual.
    pub is_light: bool,
}

#[derive(Clone, PartialEq, Debug)]
pub enum WorkoutKind {
    /// Without a plan it has no `PlannedRun`.
    Run(RunKind, Option<PlannedRun>),
    Lift(Option<PlannedLift>),
    Ride,
    Walk,
    Rest,
}

#[derive(Clone, PartialEq, Debug)]
pub struct PlannedRun {
    pub km: f64,
    /// From 1 to 10.
    pub effort: i64,
    pub no_hills: bool,
    /// Walking breaks from the first minutes on.
    pub is_run_walk: bool,
}

#[derive(Clone, PartialEq, Debug)]
pub struct PlannedLift {
    pub is_light: bool,
    pub avoid: BTreeSet<BodyArea>,
    pub go_easy: BTreeSet<BodyArea>,
    /// Leg exercises go light, because of a hard run the day after.
    pub has_light_legs: bool,
    /// No more work sets than this. `None` is the whole workout.
    pub most_sets: Option<i64>,
}

/// One workout of the plan as it was. `None` in all of these if nobody knows.
#[derive(Clone, PartialEq, Debug, Default)]
pub struct EarlierPlan {
    pub minutes: Option<i64>,
    pub km: Option<f64>,
    pub effort: Option<i64>,
    pub is_light: Option<bool>,
}

/// Two ways to work out the same distance can differ by less than this.
pub(crate) const NO_KM: f64 = 1e-6;

impl Workout {
    /// Longer or harder than the one it takes the place of. After a missed day nothing may be.
    pub fn is_more_than(&self, earlier: &EarlierPlan) -> bool {
        let run = match &self.kind {
            WorkoutKind::Run(_, run) => run.as_ref(),
            _ => None,
        };
        let km = run.map_or(0.0, |it| it.km);
        let effort = run.map_or(0, |it| it.effort);
        self.minutes.unwrap_or(0) > earlier.minutes.unwrap_or(i64::MAX)
            || km > earlier.km.unwrap_or(f64::INFINITY) + NO_KM
            || effort > earlier.effort.unwrap_or(i64::MAX)
            || (matches!(self.kind, WorkoutKind::Lift(_))
                && earlier.is_light == Some(true)
                && !self.is_light)
    }
}

impl Limits {
    /// The last check that every workout has to pass before it is shown, the pick and one chosen by
    /// hand alike. Whatever goes wrong before this, nothing outside the limits gets out.
    ///
    /// `is_optional`: a ride that nobody planned, on a day off or by the user's choice.
    pub fn allows(&self, workout: &Workout, is_optional: bool) -> bool {
        let is_race = matches!(workout.kind, WorkoutKind::Run(RunKind::Race, _));
        let is_too_long = self
            .max_minutes
            .zip(workout.minutes)
            .is_some_and(|(most, minutes)| minutes > most);
        if is_too_long && !is_race {
            return false;
        }
        match &workout.kind {
            WorkoutKind::Run(kind, run) => {
                !self.forbids_runs
                    && !self.blocked_runs.has(RunKinds::from(*kind))
                    && match run {
                        // Nobody knows how far it goes.
                        None => self.max_run_km.is_none(),
                        Some(run) => {
                            run.km > 0.0
                                && run.km <= self.max_run_km.unwrap_or(f64::INFINITY) + NO_KM
                                && (is_race || run.is_run_walk || !self.is_run_walk)
                                && (run.no_hills || !self.no_hills)
                        }
                    }
            }
            WorkoutKind::Lift(None) => false,
            WorkoutKind::Lift(Some(lift)) => {
                let spares = |(area, limit): (&BodyArea, &AreaLimit)| match limit {
                    AreaLimit::Avoid | AreaLimit::Stop => lift.avoid.contains(area),
                    AreaLimit::GoEasy => lift.go_easy.contains(area),
                    AreaLimit::NoIncrease => true,
                };
                !self.forbids_lifts
                    && match self.lift {
                        LiftLimit::Normal => true,
                        LiftLimit::Light => lift.is_light,
                        LiftLimit::None => false,
                    }
                    && self.areas.iter().all(spares)
            }
            WorkoutKind::Ride => match self.ride {
                RideLimit::Planned => true,
                RideLimit::Optional => is_optional,
                RideLimit::None => false,
            },
            WorkoutKind::Walk => self.allows_walk,
            WorkoutKind::Rest => true,
        }
    }
}

impl From<RunKind> for RunKinds {
    fn from(kind: RunKind) -> RunKinds {
        match kind {
            RunKind::Easy => RunKinds::EASY,
            RunKind::Long => RunKinds::LONG,
            RunKind::Quality => RunKinds::QUALITY,
            RunKind::Race => RunKinds::RACE,
        }
    }
}
