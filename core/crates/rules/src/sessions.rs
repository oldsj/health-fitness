//! Single workouts, and what each one counts for in the training log.
use alloc::string::String;
use alloc::vec::Vec;

use crate::{Day, Moment, TrainingConfig};

/// How hard a session felt, from 1 to 10.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Effort {
    pub value: f64,
    /// The user's own rating. Otherwise it is Apple's estimate.
    pub is_own: bool,
}

impl Effort {
    /// The user's rating beats Apple's. Between two of the same source, the harder one.
    fn stronger(a: Option<Effort>, b: Option<Effort>) -> Option<Effort> {
        let (Some(first), Some(second)) = (a, b) else {
            return a.or(b);
        };
        let is_second = match (first.is_own, second.is_own) {
            (true, false) => false,
            (false, true) => true,
            _ => second.value > first.value,
        };
        Some(if is_second { second } else { first })
    }
}

/// The value of a rating, if there is one.
fn value(effort: Option<Effort>) -> Option<f64> {
    effort.map(|it| it.value)
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum RunKind {
    Easy,
    Long,
    Quality,
    Race,
}

/// A finished run, on a treadmill or outside.
#[derive(Clone, PartialEq, Debug)]
pub struct Run {
    pub id: String,
    /// The user's own date when it started.
    pub day: Day,
    pub start: Moment,
    pub minutes: f64,
    /// 0 when nobody knows how far.
    pub km: f64,
    /// `None` when the run matched no plan and nobody said. Mark races, because an unmarked race
    /// raises the distance cap.
    pub kind: Option<RunKind>,
    /// Whether it can have been a race that nobody named. `None` goes by the kind: only one without
    /// a kind can. `false` is the user's word that it wasn't one.
    pub may_be_race: Option<bool>,
    pub effort: Option<Effort>,
}

/// Minutes a km. The world's best run 5 km at 2:31, so a whole run that is faster was recorded wrong,
/// such as a car ride with the watch still on.
const FASTEST_PACE: f64 = 2.5;

impl Run {
    /// Without a distance that nobody can run in that time: how far it was is unknown. A race keeps it,
    /// because the easy days after it follow from that, and it is never the longest training run.
    pub(crate) fn as_possible(&self) -> Run {
        let is_too_fast = self.minutes > 0.0 && self.minutes < self.km * FASTEST_PACE;
        let km = if is_too_fast && self.kind != Some(RunKind::Race) {
            0.0
        } else {
            self.km
        };
        Run { km, ..self.clone() }
    }

    /// Nobody has said whether it was a race.
    pub(crate) fn is_race_open(&self) -> bool {
        self.kind != Some(RunKind::Race) && self.may_be_race.unwrap_or(self.kind.is_none())
    }

    /// A run with no kind and no effort could have been hard, so it counts as hard.
    pub(crate) fn is_hard(&self, config: &TrainingConfig) -> bool {
        match self.kind {
            Some(RunKind::Long | RunKind::Quality | RunKind::Race) => true,
            kind => self.is_rated_hard(config).unwrap_or(kind.is_none()),
        }
    }

    /// `None` when nobody knows the effort.
    pub(crate) fn is_rated_hard(&self, config: &TrainingConfig) -> Option<bool> {
        value(self.effort).map(|it| it >= config.hard_effort)
    }

    /// Too short to make a day of it. Only one that nobody planned, because a planned one is as long as
    /// it should be, and only if it is known not to have been hard. How far it was counts all the same.
    /// A length of 0 is one that nobody knows.
    pub(crate) fn is_short(&self, config: &TrainingConfig) -> bool {
        self.kind.is_none()
            && self.minutes > 0.0
            && self.minutes < config.counts_from_minutes
            && self.is_rated_hard(config) == Some(false)
    }

    pub(crate) fn load(&self, config: &TrainingConfig) -> f64 {
        let usual = match self.kind {
            Some(RunKind::Easy) | None => config.easy_effort,
            Some(RunKind::Long) => config.long_effort,
            Some(RunKind::Quality | RunKind::Race) => config.quality_effort,
        };
        value(self.effort).unwrap_or(usual) * self.minutes
    }

    /// Joins the parts of a run that were only minutes apart.
    ///
    /// Two records that mostly overlap are the same run recorded twice. Only the longer one counts,
    /// so a doubled run can't raise the distance cap.
    pub(crate) fn joined(runs: &[Run], config: &TrainingConfig) -> Vec<Run> {
        let mut runs: Vec<&Run> = runs.iter().collect();
        runs.sort_by(|a, b| (a.start, &a.id).cmp(&(b.start, &b.id)));
        let mut joined: Vec<Run> = Vec::new();
        // The end of the last run on the clock, with its stops.
        let mut end = Moment::DISTANT_PAST;
        for run in runs {
            let gap = run.start.seconds_since(end) / 60.0;
            end = end.max(run.start.plus(run.minutes * 60.0));
            match joined.last_mut() {
                Some(last) if gap < config.join_runs_within_minutes => last.join(run, gap),
                _ => joined.push(run.clone()),
            }
        }
        joined
    }

    /// `gap` is how many minutes later `run` began. Below 0 they overlap.
    fn join(&mut self, run: &Run, gap: f64) {
        let is_same_run = -gap >= run.minutes.min(self.minutes) / 2.0;
        if !is_same_run {
            self.km += run.km;
            self.minutes += run.minutes;
        } else if (run.minutes, -run.km) > (self.minutes, -self.km) {
            self.km = run.km;
            self.minutes = run.minutes;
        }
        self.may_be_race = match (self.may_be_race, run.may_be_race) {
            (Some(false), _) | (_, Some(false)) => Some(false),
            (a, b) => a.or(b),
        };
        self.kind = joined_kind(self.kind, run.kind);
        self.effort = Effort::stronger(self.effort, run.effort);
    }
}

/// A race stays a race with its warm-up. Otherwise the harder kind, and unknown stays unknown
/// unless the other part was hard anyway.
fn joined_kind(a: Option<RunKind>, b: Option<RunKind>) -> Option<RunKind> {
    [RunKind::Race, RunKind::Quality, RunKind::Long]
        .into_iter()
        .find(|kind| [a, b].contains(&Some(*kind)))
        .or(if a == b { a } else { None })
}

/// What is known about the legs in a lift.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum LegWork {
    /// From another app, and the user hasn't answered "Did you train legs?".
    Unknown,
    /// The user said no.
    None,
    /// The user said yes.
    Trained,
    /// Work sets for the legs at effort 7 or more, or not rated.
    HardSets(i64),
}

/// A finished lift, as far as the running rules need to know it.
#[derive(Clone, PartialEq, Debug)]
pub struct Lift {
    pub id: String,
    pub day: Day,
    /// How long it took, with everything that was done in between. Only for whether it counts.
    pub minutes: Option<f64>,
    /// The work sets that were done, without the warm-ups. `None` if unknown.
    pub sets: Option<i64>,
    pub effort: Option<Effort>,
    pub legs: LegWork,
    pub is_from_other_app: bool,
}

impl Lift {
    /// A strength workout from another app has to last a while to count as a lift.
    pub(crate) fn counts(&self, config: &TrainingConfig) -> bool {
        !self.is_from_other_app
            || self
                .minutes
                .is_none_or(|it| it >= config.other_app_lift_minutes)
    }

    pub(crate) fn is_heavy_on_legs(&self, config: &TrainingConfig) -> bool {
        match self.legs {
            LegWork::Unknown | LegWork::Trained => true,
            LegWork::None => false,
            LegWork::HardSets(sets) => sets >= config.heavy_leg_sets,
        }
    }

    /// The load comes from the sets and never from the clock, because at home a lift can take hours
    /// with little in it. `usual_sets` stands in for sets that nobody counted.
    pub(crate) fn load(&self, config: &TrainingConfig, usual_sets: Option<i64>) -> f64 {
        let minutes = match self.sets {
            Some(sets) => config.lift_minutes(sets),
            None => config.unknown_lift_minutes(usual_sets),
        };
        value(self.effort).unwrap_or(config.lift_effort) * minutes
    }

    /// The middle one of the lifts whose sets are known, and of two the lower. `None` without any.
    pub(crate) fn usual_sets(lifts: &[Lift]) -> Option<i64> {
        let known = lifts.iter().filter_map(|it| it.sets);
        let mut sets: Vec<i64> = known.filter(|it| *it > 0).collect();
        sets.sort_unstable();
        sets.get(sets.len().checked_sub(1)? / 2).copied()
    }
}

/// A bike ride. It never counts as running.
#[derive(Clone, PartialEq, Debug)]
pub struct Ride {
    pub id: String,
    pub day: Day,
    pub minutes: f64,
    /// `None` counts as easy.
    pub effort: Option<Effort>,
    /// It was one of the week's planned rides, not the option on a day off.
    pub is_planned: bool,
}

impl Ride {
    /// A planned, long or harder ride uses up a training day. A short easy one on a day off is rest.
    pub(crate) fn is_training(&self, config: &TrainingConfig) -> bool {
        self.is_planned
            || self.minutes > config.rest_ride_max_minutes
            || value(self.effort).unwrap_or(0.0) > config.easy_effort
    }

    /// Counts like a hard run for the days around it.
    pub(crate) fn is_hard(&self, config: &TrainingConfig) -> bool {
        value(self.effort).unwrap_or(0.0) >= config.hard_effort
    }

    pub(crate) fn load(&self, config: &TrainingConfig) -> f64 {
        value(self.effort).unwrap_or(config.easy_effort) * self.minutes
    }
}

/// Any other workout, such as a swim, a class or a match. It is training, but it is never one of the
/// week's runs, rides or lifts, and adds no distance.
#[derive(Clone, PartialEq, Debug)]
pub struct OtherWorkout {
    pub id: String,
    pub day: Day,
    pub minutes: f64,
    pub effort: Option<Effort>,
}

impl OtherWorkout {
    /// Long enough to count at all, or hard.
    pub(crate) fn counts(&self, config: &TrainingConfig) -> bool {
        self.minutes >= config.counts_from_minutes || self.is_rated_hard(config)
    }

    fn is_rated_hard(&self, config: &TrainingConfig) -> bool {
        value(self.effort).is_some_and(|it| it >= config.hard_effort)
    }

    /// Of one that counts: uses up a training day, unless it is known to be a short easy one, as with
    /// a ride.
    pub(crate) fn is_training(&self, config: &TrainingConfig) -> bool {
        self.minutes > config.rest_ride_max_minutes
            || value(self.effort).is_none_or(|it| it > config.easy_effort)
    }

    /// Of one that counts: like a hard run for the days around it. Without an effort it may have been
    /// one.
    pub(crate) fn is_hard(&self, config: &TrainingConfig) -> bool {
        self.effort.is_none() || self.is_rated_hard(config)
    }

    pub(crate) fn load(&self, config: &TrainingConfig) -> f64 {
        value(self.effort).unwrap_or(config.other_effort) * self.minutes
    }
}

/// A walk or a hike that was recorded as a workout. It counts by its size, like a ride, but adds no
/// distance and is never one of the week's runs or rides.
#[derive(Clone, PartialEq, Debug)]
pub struct Walk {
    pub id: String,
    pub day: Day,
    pub minutes: f64,
    /// `None` counts as easy.
    pub effort: Option<Effort>,
    pub is_planned: bool,
}

impl Walk {
    /// Whether it is in the log at all.
    pub(crate) fn counts(&self, config: &TrainingConfig) -> bool {
        self.is_planned || self.minutes >= config.counts_from_minutes
    }

    /// The user's own rating. Apple's estimate decides nothing here: a brisk walk to the store is no
    /// workout.
    fn own_effort(&self) -> Option<f64> {
        value(self.effort.filter(|it| it.is_own))
    }

    /// A long walk uses up a training day, and so does a shorter one that the user rated harder than
    /// easy, if it isn't very short. Any other one is rest, planned or not.
    pub(crate) fn is_training(&self, config: &TrainingConfig) -> bool {
        let is_harder = self.own_effort().is_some_and(|it| it > config.easy_effort);
        self.minutes > config.rest_ride_max_minutes
            || (is_harder && self.minutes >= config.counts_from_minutes)
    }

    /// Counts like a hard run for the days around it.
    pub(crate) fn is_hard(&self, config: &TrainingConfig) -> bool {
        self.is_training(config) && self.own_effort().is_some_and(|it| it >= config.hard_effort)
    }

    /// None if it is rest. A long one takes Apple's estimate too, as a ride does.
    pub(crate) fn load(&self, config: &TrainingConfig) -> f64 {
        if self.is_training(config) {
            value(self.effort).unwrap_or(config.easy_effort) * self.minutes
        } else {
            0.0
        }
    }
}

/// Workouts of every sort, in the order that they were read.
#[derive(Clone, PartialEq, Debug, Default)]
pub struct Sessions {
    pub runs: Vec<Run>,
    pub lifts: Vec<Lift>,
    pub rides: Vec<Ride>,
    pub walks: Vec<Walk>,
    pub others: Vec<OtherWorkout>,
}
