//! A workout that is only planned, counted in the log as if it had been done as planned. The days after
//! it are looked at that way.
use crate::log::TrainingDay;
use crate::sessions::RunKind;
use crate::{Day, DayLog, PlannedLift, TrainingConfig, Workout, WorkoutKind};

impl Workout {
    /// Uses up a training day. Of the walks only a long one does.
    pub(crate) fn is_training(&self, config: &TrainingConfig) -> bool {
        match self.kind {
            WorkoutKind::Run(..) | WorkoutKind::Lift(_) | WorkoutKind::Ride => true,
            WorkoutKind::Walk => self.planned_minutes() > config.long_walk_minutes,
            WorkoutKind::Rest => false,
        }
    }

    fn planned_minutes(&self) -> f64 {
        self.minutes.unwrap_or(0) as f64
    }

    /// What it adds to the load of the week. A lift that the plan has no sets for counts like a done one
    /// without them, or for the time that the day has if that is less.
    pub(crate) fn load(&self, usual_lift_sets: Option<i64>, config: &TrainingConfig) -> f64 {
        let effort = match &self.kind {
            WorkoutKind::Lift(lift) => {
                let most_sets = lift.as_ref().and_then(|it| it.most_sets);
                let minutes = most_sets.map_or_else(
                    || {
                        let time = self.minutes.map_or(f64::INFINITY, |it| it as f64);
                        config.unknown_lift_minutes(usual_lift_sets).min(time)
                    },
                    |sets| config.lift_minutes(sets),
                );
                return config.lift_effort * minutes;
            }
            WorkoutKind::Run(RunKind::Quality | RunKind::Race, _) => config.quality_effort,
            WorkoutKind::Run(RunKind::Long, _) => config.long_effort,
            WorkoutKind::Run(RunKind::Easy, _) | WorkoutKind::Ride => config.easy_effort,
            WorkoutKind::Walk if self.is_training(config) => config.easy_effort,
            WorkoutKind::Walk | WorkoutKind::Rest => 0.0,
        };
        effort * self.planned_minutes()
    }
}

impl DayLog {
    /// Takes the days from `today` to `last` as planned. The ones before them that haven't synced stay
    /// open.
    pub(crate) fn plan(&mut self, today: Day, last: Day) {
        let next = self.through.plus(1);
        if next < today {
            self.gap = Some((next, today.plus(-1)));
        }
        self.through = self.through.max(last);
    }

    /// Counts a workout as done as planned.
    ///
    /// A run that has no distance adds none, as in Swift. No limit on how far runs go lets one through
    /// (`Limits::allows`), so it never gets here from a plan that was checked.
    pub(crate) fn add_planned(&mut self, workout: &Workout, day: Day, config: &TrainingConfig) {
        let is_training = workout.is_training(config);
        let is_only_walk = is_training && workout.kind == WorkoutKind::Walk;
        let mut new = TrainingDay {
            is_training,
            is_only_walk,
            is_only_other: is_only_walk,
            load: Some(workout.load(self.usual_lift_sets, config)),
            ..TrainingDay::new(day)
        };
        match &workout.kind {
            WorkoutKind::Run(kind, run) => {
                let km = run.as_ref().map_or(0.0, |it| it.km);
                new.runs = 1;
                new.run_km = km;
                if *kind == RunKind::Race {
                    new.race_km = km;
                } else {
                    new.longest_run_km = km;
                }
                new.has_hard_run = *kind != RunKind::Easy;
                new.quality_runs = i64::from(*kind == RunKind::Quality);
            }
            WorkoutKind::Lift(lift) => {
                // With so few sets it is never heavy on the legs.
                let spares_legs = |it: &PlannedLift| it.has_light_legs || it.most_sets.is_some();
                new.lifts = 1;
                new.has_heavy_legs = !lift.as_ref().is_some_and(spares_legs);
            }
            WorkoutKind::Ride | WorkoutKind::Walk | WorkoutKind::Rest => {}
        }
        self.add_day(new);
    }
}
