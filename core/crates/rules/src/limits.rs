use alloc::collections::{BTreeMap, BTreeSet};
use alloc::string::String;

use crate::pain::BodyArea;
use crate::{Day, DayLog};

/// Kinds of run that are ruled out today.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub struct RunKinds(u8);

impl RunKinds {
    pub const NONE: RunKinds = RunKinds(0);
    pub const EASY: RunKinds = RunKinds(1);
    pub const LONG: RunKinds = RunKinds(2);
    pub const QUALITY: RunKinds = RunKinds(4);
    pub const RACE: RunKinds = RunKinds(8);

    /// Easy running stays.
    pub const HARD: RunKinds = RunKinds(2 | 4);
    /// Everything but a race, which has its own rules.
    pub const TRAINING: RunKinds = RunKinds(1 | 2 | 4);
    pub const ALL: RunKinds = RunKinds(1 | 2 | 4 | 8);

    /// The same as the numbers that Swift saves.
    pub fn from_bits(bits: u8) -> Option<RunKinds> {
        (bits <= RunKinds::ALL.0).then_some(RunKinds(bits))
    }

    /// Whether all of `kinds` are in here.
    pub fn has(self, kinds: RunKinds) -> bool {
        self.0 & kinds.0 == kinds.0
    }

    pub(crate) fn add(&mut self, kinds: RunKinds) {
        self.0 |= kinds.0;
    }
}

/// Rides are always easy, so there is no limit on how hard. Mildest first.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug, Default)]
pub enum RideLimit {
    /// As the week has it.
    #[default]
    Planned,
    /// None planned. An easy one can still be offered, on a day off or instead of a run.
    Optional,
    None,
}

/// How much of a lift today holds. Mildest first.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug, Default)]
pub enum LiftLimit {
    #[default]
    Normal,
    Light,
    /// No lift today.
    None,
}

/// What a lift may do with a sore area. Mildest first.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum AreaLimit {
    /// Managed, but last time went over the limit or hadn't settled by morning.
    NoIncrease,
    /// `watch`
    GoEasy,
    /// `worse`
    Avoid,
    /// `stop`
    Stop,
}

/// What a rule still allows today. The default allows everything the plan has.
///
/// Rules never loosen each other: `tighten` takes the lower number, the longer list of what is
/// ruled out, and the more serious state of each area.
#[derive(Clone, PartialEq, Debug)]
pub struct Limits {
    pub blocked_runs: RunKinds,
    /// No choice of the user's brings a run back.
    pub forbids_runs: bool,
    /// The furthest any run may go today. `None` is no limit from these rules.
    pub max_run_km: Option<f64>,
    /// At most this share of what the plan had: the distance of a run, the minutes of a ride.
    pub planned_share: f64,
    /// The most that 7 days may add up to, counted from the day the cap began. What it leaves for
    /// today is already in `max_run_km`.
    pub max_week_km: Option<f64>,
    /// No run over this share of the week's distance.
    pub max_share_of_week: Option<f64>,
    pub is_run_walk: bool,
    pub no_hills: bool,
    /// No runs on two days in a row.
    pub rest_day_between_runs: bool,
    pub runs_per_week: Option<i64>,
    pub quality_per_week: Option<i64>,
    /// The most the longest run and the week may grow. `None` is the normal step.
    pub run_step: Option<f64>,
    pub week_step: Option<f64>,
    pub ride: RideLimit,
    /// A walk, planned or offered on a day off.
    pub allows_walk: bool,
    pub lift: LiftLimit,
    /// No choice of the user's brings a lift back.
    pub forbids_lifts: bool,
    /// What the lift rules get for each sore area. A `managed` one that takes more weight well
    /// isn't in here.
    pub areas: BTreeMap<BodyArea, AreaLimit>,
    /// IDs of the exercises that a doctor or physio said to avoid.
    pub avoid_exercises: BTreeSet<String>,
    /// The time the user has.
    pub max_minutes: Option<i64>,
}

impl Default for Limits {
    fn default() -> Limits {
        Limits {
            blocked_runs: RunKinds::NONE,
            forbids_runs: false,
            max_run_km: None,
            planned_share: 1.0,
            max_week_km: None,
            max_share_of_week: None,
            is_run_walk: false,
            no_hills: false,
            rest_day_between_runs: false,
            runs_per_week: None,
            quality_per_week: None,
            run_step: None,
            week_step: None,
            ride: RideLimit::Planned,
            allows_walk: true,
            lift: LiftLimit::Normal,
            forbids_lifts: false,
            areas: BTreeMap::new(),
            avoid_exercises: BTreeSet::new(),
            max_minutes: None,
        }
    }
}

/// The lower of two limits. `None` is no limit.
pub(crate) fn lower(a: Option<f64>, b: Option<f64>) -> Option<f64> {
    match (a, b) {
        (Some(a), Some(b)) => Some(a.min(b)),
        (a, b) => a.or(b),
    }
}

fn fewer(a: Option<i64>, b: Option<i64>) -> Option<i64> {
    a.into_iter().chain(b).min()
}

impl Limits {
    pub(crate) fn rest() -> Limits {
        Limits {
            blocked_runs: RunKinds::TRAINING,
            ride: RideLimit::Optional,
            lift: LiftLimit::None,
            ..Limits::default()
        }
    }

    pub(crate) fn easy() -> Limits {
        Limits {
            blocked_runs: RunKinds::HARD,
            lift: LiftLimit::Light,
            ..Limits::default()
        }
    }

    /// This many days before a race. `None` when that is no part of its last week.
    pub(crate) fn race_week(days: i64) -> Option<Limits> {
        (1..=7).contains(&days).then(|| Limits {
            lift: if days <= 2 {
                LiftLimit::None
            } else {
                LiftLimit::Light
            },
            ..Limits::default()
        })
    }

    /// The strictest of all of them.
    pub(crate) fn strictest<'a>(all: impl IntoIterator<Item = &'a Limits>) -> Limits {
        let mut limits = Limits::default();
        all.into_iter().for_each(|it| limits.tighten(it));
        limits
    }

    /// No training run of any kind.
    pub fn allows_no_run(&self) -> bool {
        self.blocked_runs.has(RunKinds::TRAINING)
    }

    pub fn tighten(&mut self, other: &Limits) {
        self.blocked_runs.add(other.blocked_runs);
        self.forbids_runs |= other.forbids_runs;
        self.max_run_km = lower(self.max_run_km, other.max_run_km);
        self.planned_share = self.planned_share.min(other.planned_share);
        self.max_week_km = lower(self.max_week_km, other.max_week_km);
        self.max_share_of_week = lower(self.max_share_of_week, other.max_share_of_week);
        self.is_run_walk |= other.is_run_walk;
        self.no_hills |= other.no_hills;
        self.rest_day_between_runs |= other.rest_day_between_runs;
        self.runs_per_week = fewer(self.runs_per_week, other.runs_per_week);
        self.quality_per_week = fewer(self.quality_per_week, other.quality_per_week);
        self.run_step = lower(self.run_step, other.run_step);
        self.week_step = lower(self.week_step, other.week_step);
        self.ride = self.ride.max(other.ride);
        self.allows_walk &= other.allows_walk;
        self.lift = self.lift.max(other.lift);
        self.forbids_lifts |= other.forbids_lifts;
        for (area, limit) in &other.areas {
            let mine = self.areas.entry(*area).or_insert(*limit);
            *mine = (*mine).max(*limit);
        }
        self.avoid_exercises
            .extend(other.avoid_exercises.iter().cloned());
        self.max_minutes = fewer(self.max_minutes, other.max_minutes);
    }

    pub(crate) fn at_most_km(&mut self, km: f64) {
        self.max_run_km = lower(self.max_run_km, Some(km));
    }

    pub(crate) fn at_most_week_km(&mut self, km: f64) {
        self.max_week_km = lower(self.max_week_km, Some(km));
    }

    pub(crate) fn at_most_runs(&mut self, runs: i64) {
        self.runs_per_week = fewer(self.runs_per_week, Some(runs));
    }

    /// The runs of the last 7 days are used up.
    pub(crate) fn is_week_full(&self, day: Day, log: &DayLog) -> bool {
        self.runs_per_week
            .is_some_and(|most| log.runs_in_week(day) >= most)
    }

    /// Rules out a run today when the last 7 days are full, or when a day between runs is due. And
    /// a quality run when they have had as many as a bone allows.
    pub(crate) fn space_runs(&mut self, day: Day, log: &DayLog) {
        if self.is_week_full(day, log) {
            self.blocked_runs.add(RunKinds::TRAINING);
        }
        if self
            .quality_per_week
            .is_some_and(|most| log.quality_in_week(day) >= most)
        {
            self.blocked_runs.add(RunKinds::QUALITY);
        }
        // Yesterday may not have synced. A day before anything is known would rule out running for
        // good.
        let if_unknown = log.from.is_some_and(|from| from < day);
        if self.rest_day_between_runs
            && (log.has_run(day, day) || log.may_have_run(day.plus(-1), if_unknown))
        {
            self.blocked_runs.add(RunKinds::TRAINING);
        }
    }

    /// Only what is about sore areas in a lift.
    pub(crate) fn lift_part(&self) -> Limits {
        Limits {
            areas: self.areas.clone(),
            avoid_exercises: self.avoid_exercises.clone(),
            ..Limits::default()
        }
    }
}
