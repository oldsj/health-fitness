use alloc::collections::{BTreeMap, BTreeSet};
use alloc::string::String;
use alloc::vec::Vec;

use super::{BodyArea, PainSign, Tissue, TissueAnswer};
use crate::report::merged;
use crate::{Day, Moment, Report};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum BodySide {
    Left,
    Right,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Trend {
    Better,
    Steady,
    Worse,
}

/// The extra answers for "had it a while". They never unlock speed.
#[derive(Clone, PartialEq, Debug)]
pub struct AlreadyHad {
    pub since: Day,
    pub trend: Trend,
    /// Usual pain during recent runs, 0 to 10.
    pub usual_during: i64,
    /// Usual pain the next morning, 0 to 10.
    pub usual_morning: i64,
}

/// The running just before a sore spot was logged. Kept with the issue, because later weeks are
/// held against it and would otherwise shrink with every easy week. In all of it, `None` is unknown
/// and never zero.
#[derive(Clone, PartialEq, Debug, Default)]
pub struct RunningBefore {
    /// The usual week that day, or before a break that was still going on or had just ended.
    pub usual_week_km: Option<f64>,
    /// 7 average days, when some of the four weeks of the usual week weren't known. The median of
    /// one or two weeks can be far more than they ran, so a bone starts from a share of this if it
    /// is less.
    pub known_days_week_km: Option<f64>,
    /// `None` when there was no run in what is known, but not all of it is known.
    pub has_run_in_90_days: Option<bool>,
    /// Average of the last two weeks as actually run.
    pub two_week_average_km: Option<f64>,
    /// Longest run in those two weeks.
    pub longest_km: Option<f64>,
    pub run_days_last_week: Option<i64>,
    pub run_days_week_before: Option<i64>,
    pub lift_days_last_week: Option<i64>,
    pub lift_days_week_before: Option<i64>,
}

/// A sore spot, with every answer given when it was opened.
#[derive(Clone, PartialEq, Debug)]
pub struct PainIssue {
    pub id: String,
    pub area: BodyArea,
    pub side: Option<BodySide>,
    pub opened_on: Day,
    /// Every sign and bone question answered with yes when the issue was opened. All of them have
    /// to be asked: leaving one out reads as "no". A sign that comes later is part of a check-in.
    pub signs: BTreeMap<PainSign, Vec<Report>>,
    pub tissue_answer: TissueAnswer,
    /// The day of a sudden muscle strain.
    pub strained_on: Option<Day>,
    /// `None` when it is new.
    pub already_had: Option<AlreadyHad>,
    pub before: RunningBefore,
    /// The soreness on the shin is shorter than a hand's width, so the app asks for the hop check
    /// before every run.
    pub is_short_strip: bool,
    /// The more careful path offered for a bone edge: no running until 2 weeks without pain.
    pub waits_until_pain_free: bool,
}

/// A number with the time it was typed, so that two devices' answers merge one by one. The later
/// answer wins. At the same moment, the higher one.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub struct PainLevel {
    pub at: Moment,
    /// 0 to 10.
    pub value: i64,
}

// In this order, because `PainCheckIn::merge` compares them. Swift goes by the alphabet there.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum SessionKind {
    Lift,
    Ride,
    Run,
}

/// The run, ride or lift that a check-in is about.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct PainSession {
    pub id: Option<String>,
    pub day: Day,
    pub kind: SessionKind,
}

/// There is one check-in per issue, day and moment, and one per workout after a session.
#[derive(Clone, PartialEq, Eq, Debug)]
pub enum CheckInMoment {
    Morning,
    AfterSession { id: String },
}

/// One check-in, or one edit of it. Pass every version there is, from both devices and in any
/// order. They are merged here: the later answer wins for each number, and a sign stays until the
/// user takes it back. Pain of 7 or more is such a sign too (`PainSign::SeverePain`), so correcting
/// the number also has to take back its report.
#[derive(Clone, PartialEq, Debug)]
pub struct PainCheckIn {
    pub issue_id: String,
    pub day: Day,
    pub moment: CheckInMoment,
    /// What `during` is about. `None` if nobody knows.
    pub session: Option<PainSession>,
    /// Worst pain during the last session. In the morning, ask only if there was a session since
    /// the last check-in, and leave it `None` otherwise.
    pub during: Option<PainLevel>,
    /// Pain this morning.
    pub this_morning: Option<PainLevel>,
    /// The question about signs was answered, with "none" or with some. Without it nothing counts
    /// as within limits.
    pub signs_answered: bool,
    /// Each sign with its reports. A sign is on while any of them isn't taken back.
    pub signs: BTreeMap<PainSign, Vec<Report>>,
}

impl PainCheckIn {
    /// Adds what another version of the same check-in knows. Order and repeats don't matter.
    pub(super) fn merge(&mut self, other: &PainCheckIn) {
        self.day = self.day.min(other.day);
        self.during = self.during.max(other.during);
        self.this_morning = self.this_morning.max(other.this_morning);
        self.signs_answered |= other.signs_answered;
        for (sign, reports) in &other.signs {
            let mine = self.signs.entry(*sign).or_default();
            *mine = merged(mine.drain(..).chain(reports.iter().cloned()));
        }
        // Any fixed order will do, as long as both devices use it.
        let key = |it: &PainSession| (it.id.is_some(), it.day, it.id.clone(), it.kind);
        self.session = [self.session.take(), other.session.clone()]
            .into_iter()
            .flatten()
            .max_by_key(key);
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum SeenBy {
    Doctor,
    Physio,
    Other,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum VisitResult {
    /// With or without `limits`.
    Ok,
    /// Without a day, until another visit is recorded.
    NoRunning { until: Option<Day> },
    /// Takes back the visit it `replaces`, which then never happened.
    Withdrawn,
}

#[derive(Clone, PartialEq, Debug, Default)]
pub struct VisitLimits {
    pub max_pain: Option<i64>,
    pub longest_run_km: Option<f64>,
    pub runs_per_week: Option<i64>,
    pub no_speed: bool,
    pub no_hills: bool,
    /// Exercise IDs.
    pub avoid_exercises: BTreeSet<String>,
    /// The first day they no longer hold.
    pub until: Option<Day>,
}

impl VisitLimits {
    /// Nothing in here limits anything.
    pub(super) fn is_empty(&self) -> bool {
        self.max_pain.is_none()
            && self.longest_run_km.is_none()
            && self.runs_per_week.is_none()
            && !self.no_speed
            && !self.no_hills
            && self.avoid_exercises.is_empty()
    }
}

/// What someone qualified said about an issue. Never a name.
#[derive(Clone, PartialEq, Debug)]
pub struct Visit {
    pub id: String,
    pub issue_id: String,
    pub date: Day,
    /// When it was entered. Check-ins from the same day but entered later come after it. A
    /// correction keeps the time of the visit it corrects, or it would cover signs from in between.
    pub at: Moment,
    pub seen_by: SeenBy,
    pub pain_that_day: i64,
    pub result: VisitResult,
    /// Whether riding is OK while `result` says no running. `None` means no.
    pub riding_ok: Option<bool>,
    /// Replaces the app's guess.
    pub tissue: Option<Tissue>,
    /// Without any, those of an earlier visit stay for as long as they were meant to.
    pub limits: Option<VisitLimits>,
    /// The signs they looked at. A sign that isn't listed is not covered, and a `stop` it caused
    /// stays.
    pub signs: BTreeSet<PainSign>,
    /// The visit that this one corrects. It can belong to another issue, if the visit was logged
    /// with the wrong one.
    pub replaces: Option<String>,
}
