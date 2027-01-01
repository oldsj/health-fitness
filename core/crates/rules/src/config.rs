use alloc::vec;
use alloc::vec::Vec;

/// The settings that the rules here use. docs/recommendation.md has the table of all of them.
///
/// Swift still checks that a saved setting is no looser than the rules allow
/// (`ConfigBounds.swift`). Nothing here does that yet, so take these only from there.
#[derive(Clone, PartialEq, Debug, Default)]
pub struct Config {
    pub pain: PainConfig,
    pub training: TrainingConfig,
    pub caution: CautionConfig,
    pub plan: PlanConfig,
}

/// How many caution points make a day easy, or a rest day.
#[derive(Clone, PartialEq, Debug)]
pub struct CautionConfig {
    pub easy: i64,
    pub rest: i64,
}

impl Default for CautionConfig {
    fn default() -> CautionConfig {
        CautionConfig { easy: 2, rest: 4 }
    }
}

/// How much to train in all. It can add a rule to a day and never takes one away, so every limit of
/// a day holds at each of them.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum TrainingLevel {
    /// Fewer days, and an easy day when recovery is low.
    Relaxed,
    #[default]
    Normal,
    /// Fewer fixed days off. The recovery score picks them.
    Aggressive,
}

/// What the limits of a day need of the user's plan.
#[derive(Clone, PartialEq, Debug)]
pub struct PlanConfig {
    pub level: TrainingLevel,
    /// Long, quality and easy runs in a week.
    pub runs: [i64; 3],
    /// That is what the past shows, and the user hasn't said that it is theirs.
    pub is_mix_guessed: bool,
    /// The longest run is at most this share of the week.
    pub long_share_max: f64,
    /// How many weeks the run-walk start has.
    pub run_walk_weeks: i64,
    /// Easy running, in minutes a kilometer, until the past says it.
    pub pace_minutes: f64,
    /// What the phone last sent is too old after this many days.
    pub derived_max_days: i64,
    /// A week may be this much longer than the usual one, or this many km if that is more.
    pub week_step: f64,
    pub week_step_km: f64,
    /// Hard runs come once this many of the last 6 weeks had 2 runs.
    pub quality_due_weeks: i64,
    /// Lifts are light until there were this many in 28 days.
    pub lifts_before_normal: i64,
}

impl Default for PlanConfig {
    fn default() -> PlanConfig {
        PlanConfig {
            level: TrainingLevel::Normal,
            runs: [1, 1, 1],
            is_mix_guessed: false,
            long_share_max: 0.6,
            run_walk_weeks: 4,
            pace_minutes: 8.0,
            derived_max_days: 7,
            week_step: 0.10,
            week_step_km: 1.5,
            quality_due_weeks: 4,
            lifts_before_normal: 2,
        }
    }
}

impl PlanConfig {
    /// How many runs a week needs to count for a careful start: 2, or the only one that the user
    /// wants in it. In a week without runs, or in a guess, nobody asked for only one.
    pub(crate) fn runs_to_count(&self) -> i64 {
        let [long, quality, easy] = self.runs;
        let runs = long.clamp(0, 1) + quality.clamp(0, 2) + easy.clamp(0, 6);
        if runs == 1 && !self.is_mix_guessed {
            1
        } else {
            2
        }
    }
}

/// The pain rules. Changing one of these can let someone run on an injury.
#[derive(Clone, PartialEq, Debug)]
pub struct PainConfig {
    // Pain that is fine during a session, by tissue. A healing bone allows none.
    pub tendon_max: i64,
    pub joint_max: i64,
    pub muscle_max: i64,
    pub bone_edge_max: i64,
    /// The most a doctor or physio can allow.
    pub ceiling: i64,
    /// `stop`, whatever else is true.
    pub severe: i64,
    /// Settled by morning. A healing bone has to be at 0.
    pub settled_max: i64,

    // States
    pub worse_days_to_stop: i64,
    pub watch_days_to_stop: i64,
    /// How far a 7-day average has to fall to count as better. Less is noise.
    pub better_by: f64,
    /// The 7-day average of morning pain is up by this much on the week before: `worse`.
    pub average_up_to_worse: f64,
    /// Up by more than this: no longer `managed`.
    pub average_up_to_watch: f64,
    pub settled_mornings: i64,
    pub muscle_strain_days: i64,
    pub managed_after_days: i64,
    /// Days with a check-in in the last 7, below which there is too little to tell.
    pub min_check_ins: usize,
    pub resolved_after_days: i64,
    pub resolved_max: i64,

    // An issue the user already had
    pub known_min_days: i64,
    /// Days with a run in each of the last 2 weeks.
    pub known_min_runs: i64,
    /// The same for lifts, for an arm or shoulder.
    pub known_min_lifts: i64,
    pub known_hold_days: i64,

    // Visits
    pub review_quiet_days: i64,
    /// A quiet sign counts again when pain is this much above its level at the visit.
    pub review_extra_pain: i64,
    pub suggest_visit_days: i64,
    /// Groin and deep hip pain that lasts longer than this should be looked at.
    pub deep_hip_suggest_days: i64,

    // Running
    /// How much the longest run and the week may grow with an open issue.
    pub step: f64,
    /// Growth back toward the old week after a stop of at least `time_off_days`.
    pub return_step: f64,
    pub time_off_days: i64,
    pub watch_share: f64,
    /// First run after `worse`: this share of the last one that felt fine. Never under the same
    /// share of `run_cap_floor_km`, or a few bad first runs would end at 0 km.
    pub after_worse_share: f64,
    /// Runs within limits before quality runs return.
    pub runs_before_quality: i64,
    /// No speed or hills on a tendon above this.
    pub tendon_quiet_max: i64,
    pub joint_max_share_of_week: f64,
    pub bone_edge_week_share: f64,
    /// Bone edge and healing bone.
    pub bone_return_step: f64,
    /// Also how long a healing bone is `managed` before it closes when there is no old week to come
    /// back to.
    pub bone_edge_quality_after_days: i64,
    /// After a run over the limit, the next ones are this share of it.
    pub bone_edge_after_over_share: f64,
    pub bone_edge_runs_after_over: i64,
    pub bone_stress_week_share: f64,
    /// No quality and no closing of the issue until the week is back to this share.
    pub bone_stress_quality_share: f64,

    /// How long an emergency sign can be taken back as a mis-tap.
    pub emergency_undo_minutes: f64,
}

impl Default for PainConfig {
    fn default() -> PainConfig {
        PainConfig {
            tendon_max: 4,
            joint_max: 2,
            muscle_max: 2,
            bone_edge_max: 3,
            ceiling: 5,
            severe: 7,
            settled_max: 2,
            worse_days_to_stop: 14,
            watch_days_to_stop: 21,
            better_by: 0.5,
            average_up_to_worse: 1.0,
            average_up_to_watch: 0.5,
            settled_mornings: 2,
            muscle_strain_days: 5,
            managed_after_days: 7,
            min_check_ins: 3,
            resolved_after_days: 14,
            resolved_max: 1,
            known_min_days: 14,
            known_min_runs: 2,
            known_min_lifts: 1,
            known_hold_days: 7,
            review_quiet_days: 28,
            review_extra_pain: 2,
            suggest_visit_days: 42,
            deep_hip_suggest_days: 7,
            step: 0.05,
            return_step: 0.20,
            time_off_days: 7,
            watch_share: 0.8,
            after_worse_share: 0.5,
            runs_before_quality: 3,
            tendon_quiet_max: 2,
            joint_max_share_of_week: 0.4,
            bone_edge_week_share: 0.5,
            bone_return_step: 0.10,
            bone_edge_quality_after_days: 21,
            bone_edge_after_over_share: 0.8,
            bone_edge_runs_after_over: 2,
            bone_stress_week_share: 0.3,
            bone_stress_quality_share: 0.5,
            emergency_undo_minutes: 10.0,
        }
    }
}

/// Running load, the distance cap, spacing, breaks and races.
#[derive(Clone, PartialEq, Debug)]
pub struct TrainingConfig {
    /// How far past the longest run of the month a run may go.
    pub run_step: f64,
    /// The same when the user accepted the risk of a short build-up.
    pub run_step_risk_accepted: f64,
    /// The furthest somebody may run about whom nothing is known.
    pub run_cap_floor_km: f64,
    /// A run this many times as long as any other of its month may have been a race.
    pub race_asks_above: f64,
    /// A shorter one isn't asked about.
    pub race_asks_from_km: f64,
    /// Under this there is no usual week to take a share of.
    pub min_usual_week_km: f64,
    /// Two parts closer together than this are one run.
    pub join_runs_within_minutes: f64,
    /// This week against the usual one: above this it is a sign to take it easy.
    pub acwr_high: f64,
    /// Below this usual week the ratio says nothing.
    pub acwr_min_usual_km: f64,
    /// The same for the load of all training.
    pub load_min_usual: f64,

    pub max_days_in_row: i64,
    /// A ride or another sport for longer than this is training, however easy.
    pub rest_ride_max_minutes: f64,
    /// A walk for longer than this is training, however easy.
    pub long_walk_minutes: f64,
    /// Easy effort goes up to here.
    pub easy_effort: f64,
    pub long_effort: f64,
    pub quality_effort: f64,
    pub lift_effort: f64,
    /// Of another sport that nobody rated, only for the load.
    pub other_effort: f64,
    /// A session is hard from here, whatever kind it is.
    pub hard_effort: f64,
    /// This many hard leg sets make a lift heavy on the legs.
    pub heavy_leg_sets: i64,
    /// What one work set of a lift counts for in the load, with its rest.
    pub minutes_per_set: f64,
    /// What a lift without known sets counts for, for someone without any lift that has them.
    pub unknown_lift_sets: i64,
    /// A lift without known sets counts for at most this many minutes.
    pub lift_max_minutes: f64,
    /// A strength workout from another app counts from this length.
    pub other_app_lift_minutes: f64,
    /// A walk that wasn't planned, or another sport, counts from this length.
    pub counts_from_minutes: f64,

    /// The most runs in 7 days for someone without a usual week.
    pub start_runs_per_week: i64,
    /// What is left of the old week after a break, shortest break first.
    pub breaks: Vec<Break>,
    /// Shortest race first. A distance in between takes the next one up.
    pub races: Vec<RaceRecovery>,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct RaceRecovery {
    pub km: f64,
    pub rest_days: i64,
    /// Easy only until this many days after the race, rest days included.
    pub easy_until_day: i64,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Break {
    /// From how many full days without a run.
    pub days_off: i64,
    pub share: f64,
    pub is_run_walk: bool,
}

impl Default for TrainingConfig {
    fn default() -> TrainingConfig {
        let rest = |days_off, share, is_run_walk| Break {
            days_off,
            share,
            is_run_walk,
        };
        let race = |km, rest_days, easy_until_day| RaceRecovery {
            km,
            rest_days,
            easy_until_day,
        };
        TrainingConfig {
            run_step: 0.10,
            run_step_risk_accepted: 0.20,
            run_cap_floor_km: 3.0,
            race_asks_above: 1.25,
            race_asks_from_km: 4.5,
            min_usual_week_km: 1.0,
            join_runs_within_minutes: 15.0,
            acwr_high: 1.5,
            acwr_min_usual_km: 8.0,
            load_min_usual: 300.0,
            max_days_in_row: 6,
            rest_ride_max_minutes: 60.0,
            long_walk_minutes: 90.0,
            easy_effort: 3.0,
            long_effort: 4.0,
            quality_effort: 7.0,
            lift_effort: 5.0,
            other_effort: 5.0,
            hard_effort: 7.0,
            heavy_leg_sets: 4,
            minutes_per_set: 3.0,
            unknown_lift_sets: 15,
            lift_max_minutes: 60.0,
            other_app_lift_minutes: 20.0,
            counts_from_minutes: 15.0,
            start_runs_per_week: 3,
            breaks: vec![
                rest(7, 0.75, false),
                rest(14, 0.5, false),
                rest(28, 0.3, true),
            ],
            races: vec![
                race(5.0, 1, 3),
                race(10.0, 1, 5),
                race(21.1, 3, 10),
                race(42.2, 7, 21),
            ],
        }
    }
}

impl TrainingConfig {
    /// The minutes that so many work sets count for in the load.
    pub(crate) fn lift_minutes(&self, sets: i64) -> f64 {
        self.minutes_per_set * sets as f64
    }

    /// The same for a lift whose sets nobody knows.
    pub(crate) fn unknown_lift_minutes(&self, usual_sets: Option<i64>) -> f64 {
        let sets = usual_sets.unwrap_or(self.unknown_lift_sets);
        self.lift_max_minutes.min(self.lift_minutes(sets))
    }

    /// The old week, if it is one to take a share of. Unknown is no.
    pub(crate) fn usual_week(&self, km: Option<f64>) -> Option<f64> {
        km.filter(|km| *km >= self.min_usual_week_km)
    }

    /// A share of an old week, but enough for one short run if the old week had that much. `None`
    /// without an old week: a share of nothing would be a ban.
    pub(crate) fn week_km(&self, share: f64, old: Option<f64>) -> Option<f64> {
        self.usual_week(old)
            .map(|old| (old * share).max(old.min(self.run_cap_floor_km)))
    }

    /// 5% over still counts as the distance, because a watch rarely measures exactly 10 km.
    pub(crate) fn race_recovery(&self, km: f64) -> Option<RaceRecovery> {
        let fits = |it: &&RaceRecovery| km <= it.km * 1.05;
        self.races.iter().find(fits).or(self.races.last()).copied()
    }

    /// The most that a week of short first runs comes to.
    pub(crate) fn start_week_km(&self) -> f64 {
        self.run_cap_floor_km * self.start_runs_per_week as f64
    }

    pub(crate) fn break_rule(&self, days_off: i64) -> Option<Break> {
        let fits = |it: &&Break| it.days_off <= days_off;
        self.breaks.iter().rev().find(fits).copied()
    }
}
