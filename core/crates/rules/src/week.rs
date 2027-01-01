//! Whether a week that is given fits, such as one that Claude proposed. The words are in docs/planning.md.
//!
//! **Each day is asked of the daily rules themselves,** as on its own morning, with the days before it done as
//! planned. So every rule for a day holds for a later one too. Only what no single day knows is here: the
//! rules between the days of a week (W1 to W7 in docs/recommendation.md), how far the week goes in all, and
//! what a plan means in km and minutes.
use alloc::collections::{BTreeMap, BTreeSet};
use alloc::vec::Vec;

use crate::caution::{Recovery, RecoveryStatus};
use crate::daily::{DailyInput, DailyRules, FiredRule, RuleId, RuleReason, WALK_PACE};
use crate::log::UnnamedRun;
use crate::paces::{Block, Length, Paces, RunLength, StepEffort};
use crate::wellbeing::passed_after;
use crate::workout::NO_KM;
use crate::{
    AreaLimit, CautionSign, Config, Day, DayLog, LiftLimit, Limits, PlannedLift, PlannedRun,
    RideLimit, RunKind, RunKinds, TrainingLevel, Workout, WorkoutKind,
};

/// The furthest day that gets a word: a plan has 16 weeks at most, and may start next week.
const MOST_DAYS_AHEAD: i64 = 17 * 7;
/// Whatever is longer was typed or read wrong.
const MOST_MINUTES: f64 = 24.0 * 60.0;
const MOST_KM: f64 = 1_000.0;

/// One day as it is asked about.
#[derive(Clone, PartialEq, Debug)]
pub struct AskedDay {
    pub day: Day,
    /// Empty is a day of rest. **`None` when nobody knows what it holds,** which is never the same.
    pub workouts: Option<Vec<AskedWorkout>>,
}

/// What a plan can say about a workout.
#[derive(Clone, PartialEq, Debug)]
pub struct AskedWorkout {
    pub kind: AskedKind,
    /// How long or how far in all. Only a lift can do without it, and a run that has steps.
    pub length: Option<Length>,
    /// Of a run, all of it, with the easy minutes before and after.
    pub steps: Vec<Block>,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum AskedKind {
    /// A plan can't hold a race, so a day with one isn't clear. The days after it still come after a race.
    Run(RunKind),
    Lift,
    Ride,
    Walk,
}

/// What the person's week is like, and what their hard runs say about the next ones.
#[derive(Clone, PartialEq, Debug)]
pub struct Week {
    /// By weekday, from 1 for Monday. One that isn't here isn't free.
    pub free_days: BTreeMap<i64, FreeDay>,
    /// Dates on which they can't, whatever weekday it is.
    pub days_off: BTreeSet<Day>,
    /// In a week, with what the level makes of it today.
    pub max_train_days: i64,
    /// How far the race goes that they train for. Without it the days after it are those after a marathon.
    pub race_km: Option<f64>,
    pub paces: Paces,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub struct FreeDay {
    /// `None` is no limit.
    pub minutes: Option<i64>,
    /// Two workouts are fine.
    pub allows_two: bool,
}

/// What stands beside a day.
///
/// There is no word for a day that is made smaller yet. Until then such a day is not possible, with what it
/// is over.
#[derive(Clone, PartialEq, Debug)]
pub enum Word {
    /// Every rule holds on that morning, as long as nobody gets ill or sore and the nights are good enough.
    Fits,
    /// It can be used as it is, but it is more than the app would advise, or something isn't known.
    FitsBut(Vec<Why>),
    /// The day stays open.
    NotPossible(Vec<Why>),
}

#[derive(Clone, PartialEq, Debug)]
pub enum Why {
    /// It is outside what a rule allows on that day.
    Day(RuleId, Outside),
    /// It breaks a rule between the days of a week.
    Week(WeekRule),
    /// The app doesn't know how far the run goes, because it doesn't know the person's usual pace.
    NoDistance,
    /// More workouts than one day can have, or two that don't go together.
    TooMany,
    /// Longer than the time they have that day.
    TooLong { minutes: i64 },
    /// With it the week is well over the usual one: over `most_km`, or in all that they train.
    MoreThanUsual { most_km: Option<f64> },
    /// The first lifts are light ones, and hard runs come after some weeks of running.
    TooEarly,
    /// It is the day of a race.
    RaceDay,
    /// Something was done on that day already.
    AlreadyTrained,
    /// The answer depends on something that nobody knows yet.
    NotKnown,
}

/// What of a workout a limit is about.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Outside {
    /// No run of any kind.
    AnyRun,
    Kind(RunKind),
    TooFar {
        most_km: f64,
    },
    /// There are this many runs in 7 days already.
    RunsInWeek {
        most: i64,
    },
    /// There was a run the day before, or there may have been one.
    DayBetweenRuns,
    /// More on one day than this share of the week.
    ShareOfWeek {
        most_km: f64,
    },
    /// With it the week grows too fast.
    WeekGrows {
        most_km: f64,
    },
    /// It needs walking breaks and has none.
    WalkingBreaks,
    /// It has some, and nobody checks yet whether they come often enough.
    AreBreaksEnough,
    /// It should only be this share of what it would be, and nobody knows what that is.
    IsShareKept {
        share: f64,
    },
    Ride,
    /// No ride is planned then, but one is fine.
    OnlyByChoice,
    Walk,
    Lift,
    /// The app makes the lift a light one.
    OnlyLightLift,
    /// The app leaves out or eases what loads a sore area.
    LiftSparesArea,
}

impl Outside {
    /// Nothing that a plan says goes past the limit. It is only that the day can't be taken as it is without
    /// a word.
    fn is_only_said(self) -> bool {
        matches!(
            self,
            Outside::AreBreaksEnough
                | Outside::IsShareKept { .. }
                | Outside::OnlyByChoice
                | Outside::OnlyLightLift
                | Outside::LiftSparesArea
        )
    }
}

/// The rules between the days of a week. W6, no leg lifting before a race, is a rule of the day too.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum WeekRule {
    /// W1. No two hard runs on two days in a row. On Relaxed no lift after one either.
    HardDaysApart,
    /// W2. No leg lifting the day before a hard run.
    FreshLegs,
    /// W3. No lifting on two days in a row.
    LiftsApart,
    /// W4. No lift on the day of the long run.
    NoLiftOnLongRun,
    /// W5. Enough days of rest.
    RestDays,
    /// W7. Only on days that they have.
    FreeDays,
}

/// Looks at the days of a plan in order, each on its own morning.
#[derive(Clone, Copy, Debug)]
pub struct WeekCheck<'a> {
    /// What the daily rules look at today.
    pub input: &'a DailyInput,
    pub config: &'a Config,
    pub week: &'a Week,
}

/// One day of the plan, as far as it is clear.
#[derive(Clone, Debug)]
struct PlannedDay {
    workouts: Option<Vec<Planned>>,
    /// 0 when nobody said how far the race goes.
    race_km: Option<f64>,
}

/// A workout of the plan with all that the rules ask about.
#[derive(Clone, Debug)]
struct Planned {
    workout: Workout,
    length: RunLength,
    /// A long run with hard parts is a quality run too.
    is_long: bool,
    has_breaks: bool,
}

/// What is behind them on the morning of a day.
#[derive(Clone, Debug)]
struct Done {
    log: DayLog,
    /// Days of the plan that nobody can read.
    unclear: BTreeSet<Day>,
}

/// The runs from Monday to Sunday, done or planned, without what isn't possible and without races.
#[derive(Clone, Copy, Debug)]
struct WeekRuns {
    km: f64,
    runs: i64,
    /// Days to come that nobody can read, or that aren't in the plan. Each may hold a run.
    unclear: i64,
}

/// What the person will say on the mornings to come. Nobody knows, so each one is asked with both. What the
/// best answers don't allow isn't possible. What only silence doesn't allow isn't known.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Answers {
    /// Being ill passes tomorrow, and no sore spot hurts any more.
    Best,
    None,
}

/// What is against a day.
#[derive(Default)]
struct Found {
    stops: Vec<Why>,
    advice: Vec<Why>,
}

impl Found {
    fn stop(&mut self, is_it: bool, why: Why) {
        if is_it && !self.stops.contains(&why) {
            self.stops.push(why);
        }
    }

    fn advise(&mut self, is_it: bool, why: Why) {
        if is_it && !self.advice.contains(&why) {
            self.advice.push(why);
        }
    }

    fn all(&self) -> impl Iterator<Item = &Why> {
        self.stops.iter().chain(&self.advice)
    }

    fn word(self) -> Word {
        if !self.stops.is_empty() {
            Word::NotPossible(self.stops)
        } else if !self.advice.is_empty() {
            Word::FitsBut(self.advice)
        } else {
            Word::Fits
        }
    }
}

impl WeekCheck<'_> {
    /// A word for each day from today on, in order. `None` for a day that isn't clear, for one that is over,
    /// and for one that is more than 17 weeks away.
    ///
    /// **Give every day from today to a Sunday as it will really be,** also those of the plan that stands. A
    /// day of these weeks that is missing counts as one that nobody knows. So does one that is in here twice.
    ///
    /// **The words hold only for all of these days together. Ask again after each day that the person takes
    /// or leaves out, and once more before saving.** Without the easy run on Thursday the long one on
    /// Saturday may be too long.
    ///
    /// A day that isn't possible stays open, so for the days after it nothing is done on it.
    pub fn words(&self, days: &[AskedDay]) -> Vec<(Day, Option<Word>)> {
        let today = self.input.day;
        let mut plan: BTreeMap<Day, PlannedDay> = BTreeMap::new();
        for it in days {
            let mut planned = self.planned_day(it);
            if plan.contains_key(&it.day) {
                planned.workouts = None;
            }
            plan.insert(it.day, planned);
        }
        let last = plan.keys().next_back().copied().unwrap_or(today);
        let last = last.min(today.plus(MOST_DAYS_AHEAD));

        let mut done = Done {
            log: self.input.log.clone(),
            unclear: BTreeSet::new(),
        };
        let mut words = BTreeMap::new();
        let mut first = today;
        while first <= last {
            let next = first.week_start().plus(7);
            let days: Vec<Day> = (0..next.since(first)).map(|it| first.plus(it)).collect();
            let (week, after) = self.week(&days, &plan, done);
            words.extend(week.into_iter().filter(|(day, _)| *day <= last));
            (first, done) = (next, after);
        }
        let word = |day: &Day| (*day, words.remove(day).flatten());
        plan.keys().map(word).collect()
    }

    /// How long a run may be can depend on how far the whole week goes, and the other way round. So one day
    /// after the other is left out of the week until all that is left is possible. Of the runs that are
    /// only too long for their week it is the longest, because without it the others may be fine.
    fn week(
        &self,
        days: &[Day],
        plan: &BTreeMap<Day, PlannedDay>,
        before: Done,
    ) -> (BTreeMap<Day, Option<Word>>, Done) {
        let mut left_out: BTreeMap<Day, Word> = BTreeMap::new();
        loop {
            let (words, done) = self.pass(days, plan, before.clone(), &left_out);
            let new = words.iter().filter_map(|(day, word)| match word {
                Some(Word::NotPossible(why)) if !left_out.contains_key(day) => Some((*day, why)),
                _ => None,
            });
            let next = new.max_by(|(a, a_why), (b, b_why)| {
                let is_share = |it: &Why| matches!(it, Why::Day(_, Outside::ShareOfWeek { .. }));
                let has_more = |why: &[Why]| !why.iter().all(is_share);
                let km = |day| plan.get(day).map_or(0.0, PlannedDay::run_km);
                let order = has_more(a_why).cmp(&has_more(b_why));
                order.then(km(a).total_cmp(&km(b)))
            });
            let Some((day, why)) = next else {
                return (words, done);
            };
            left_out.insert(day, Word::NotPossible(why.clone()));
        }
    }

    fn pass(
        &self,
        days: &[Day],
        plan: &BTreeMap<Day, PlannedDay>,
        mut done: Done,
        left_out: &BTreeMap<Day, Word>,
    ) -> (BTreeMap<Day, Option<Word>>, Done) {
        let (today, training) = (self.input.day, &self.config.training);
        let mut week = WeekRuns {
            km: 0.0,
            runs: 0,
            unclear: 0,
        };
        if let (Some(first), Some(last)) = (days.first(), days.last()) {
            let monday = first.week_start();
            week.km = done.log.km_without_races(monday, *last);
            week.runs = done.log.between(monday, *last).map(|it| it.runs).sum();
        }
        for day in days.iter().filter(|it| !left_out.contains_key(it)) {
            let workouts = plan.get(day).and_then(|it| it.workouts.as_ref());
            week.unclear += i64::from(workouts.is_none());
            for run in workouts.into_iter().flatten().filter(|it| it.is_run()) {
                week.km += run.length.km.unwrap_or(0.0);
                week.runs += 1;
            }
        }

        let mut words = BTreeMap::new();
        for day in days {
            if *day > today {
                done.log.plan(today, *day);
            }
            let asked = plan.get(day);
            let race_km = self.race_km(*day, asked.and_then(|it| it.race_km));
            let planned = asked.and_then(|it| it.workouts.as_ref()).map(|all| {
                let all = all.iter().map(|it| it.by_length(*day, &done, today));
                all.collect::<Vec<_>>()
            });
            let word = left_out.get(day).cloned().or_else(|| {
                Some(self.word(*day, planned.as_ref()?, race_km.is_some(), week, &done))
            });
            // The race isn't part of a plan, but the days after it come after a race.
            let has_raced = done.log.entry(*day).is_some_and(|it| it.race_km > 0.0);
            let mut race_km = race_km.filter(|_| !has_raced);
            match (&word, &planned) {
                (Some(Word::NotPossible(_)), _) => {}
                (Some(_), Some(planned)) => {
                    for it in planned {
                        let mut workout = it.workout.clone();
                        // The log may join a run right before the race with it, so it counts as part of the
                        // race and not as a distance of its own.
                        if let (Some(km), WorkoutKind::Run(_, Some(run))) =
                            (&mut race_km, &mut workout.kind)
                        {
                            *km += core::mem::take(&mut run.km);
                        }
                        done.log.add_planned(&workout, *day, training);
                    }
                }
                _ => {
                    done.unclear.insert(*day);
                    race_km = race_km.map(|_| self.longest_race_km());
                }
            }
            if let Some(km) = race_km {
                done.log.add_planned(&race(km), *day, training);
            }
            words.insert(*day, word);
        }
        (words, done)
    }

    /// How far the race of that day goes, if there is one. The longest there is, if nobody said.
    fn race_km(&self, day: Day, asked: Option<f64>) -> Option<f64> {
        let to_race = self.input.days_to_race;
        let is_goal = to_race.is_some_and(|it| self.input.day.plus(it) == day);
        let goal = is_goal.then(|| self.week.race_km.unwrap_or(0.0));
        // They marked today's run as a race. It may be another one than the one they train for.
        let marked = (self.input.is_race_day && day == self.input.day).then_some(0.0);
        let known = goal.or(asked).or(marked)?;
        let is_known = known > 0.0 && known.is_finite();
        Some(if is_known {
            known
        } else {
            self.longest_race_km()
        })
    }

    fn longest_race_km(&self) -> f64 {
        let all = self.config.training.races.iter().map(|it| it.km);
        all.fold(0.0, f64::max)
    }

    // One day

    fn word(
        &self,
        day: Day,
        planned: &[Planned],
        has_race: bool,
        week: WeekRuns,
        done: &Done,
    ) -> Word {
        if planned.is_empty() {
            return Word::Fits;
        }
        let best = self.morning(day, planned, &done.log, Answers::Best);
        let silent = self.morning(day, planned, &done.log, Answers::None);
        let (rules, mut found) = self.daily(&best, planned, week);
        if silent != best || week.unclear > 0 {
            let runs = week.runs + week.unclear;
            let (_, others) = self.daily(&silent, planned, WeekRuns { runs, ..week });
            let is_more = others.all().any(|why| !found.all().any(|it| it == why));
            found.advise(is_more, Why::NotKnown);
        }
        self.between_days(day, planned, &rules, done, &mut found);
        self.size_of_week(day, planned, &rules, &done.log, &mut found);
        self.time(day, planned, &mut found);
        found.advise(has_race, Why::RaceDay);
        found.word()
    }

    /// What the daily rules will look at on that morning.
    ///
    /// **Every field is written out, so a new one doesn't compile until somebody has said what it is on a
    /// later day.**
    fn morning(&self, day: Day, planned: &[Planned], log: &DayLog, answers: Answers) -> DailyInput {
        let DailyInput {
            day: today,
            log: _,
            wellbeing,
            pain,
            has_new_sore_spot,
            planned_km: _,
            planned_load: _,
            recovery,
            is_race_day: _,
            is_done,
            risk_accepted,
            days_to_race,
            minutes_available: _,
            minutes_needed: _,
            days_since_derived,
        } = self.input;
        let is_today = day == *today;
        let is_ill = || {
            let today = self.input;
            let rules = crate::Wellbeing::new(wellbeing, today.day, &today.log, &self.config.pain);
            rules.is_ill
        };
        let training = &self.config.training;
        let load = |it: &Planned| it.workout.load(log.usual_lift_sets, training);
        DailyInput {
            day,
            log: log.clone(),
            wellbeing: if answers == Answers::Best && !is_today && is_ill() {
                passed_after(wellbeing, *today)
            } else {
                wellbeing.clone()
            },
            pain: if answers == Answers::Best {
                let well = pain.iter().map(|it| it.if_all_goes_well(*today, day, log));
                well.collect()
            } else {
                pain.clone()
            },
            // It stays until somebody describes it, and then the plan is asked again.
            has_new_sore_spot: *has_new_sore_spot,
            planned_km: planned.iter().filter_map(|it| it.length.km).sum(),
            planned_load: planned.iter().map(load).sum(),
            // As early in the morning, before the night is in: nobody knows it, and the plan stands.
            recovery: if is_today {
                recovery.clone()
            } else {
                Some(Recovery {
                    day,
                    status: RecoveryStatus::Waiting,
                    knows_sleep: false,
                    cautions: Vec::new(),
                })
            },
            // Nothing shortens a race, so these would be the rules for the race alone. A plan never holds one.
            is_race_day: false,
            is_done: *is_done && is_today,
            // It was for this race. After it the usual steps count again.
            risk_accepted: *risk_accepted
                && (is_today || days_to_race.is_some_and(|it| it >= day.since(*today))),
            days_to_race: days_to_race.map(|it| it - day.since(*today)),
            // `time` has the minutes of each day.
            minutes_available: None,
            minutes_needed: None,
            days_since_derived: *days_since_derived,
        }
    }

    /// What the daily rules have against it. What no choice goes past is a stop.
    fn daily(
        &self,
        input: &DailyInput,
        planned: &[Planned],
        week: WeekRuns,
    ) -> (DailyRules, Found) {
        let rules = DailyRules::new(input, self.config);
        let joints = input.pain.iter().zip(&rules.pain);
        let joints = joints.filter(|(_, it)| it.limits.max_share_of_week.is_some());
        let joint_week_km = joints
            .filter_map(|(record, _)| record.issue.before.usual_week_km)
            .reduce(f64::min);
        let outside = |limits: &Limits| {
            let all = planned.iter();
            let all = all.map(|it| self.outside(limits, it, input, week, joint_week_km));
            all.flatten().collect::<Vec<_>>()
        };
        let mut found = Found::default();
        for fired in &rules.fired {
            let by_hand = rules.by_hand_of(fired);
            for it in by_hand.iter().flat_map(&outside) {
                found.stop(!it.is_only_said(), Why::Day(fired.rule, it));
            }
            for it in outside(&fired.limits) {
                for why in reasons(fired, it) {
                    let is_new = !found.stops.contains(&why);
                    found.advise(is_new, why);
                }
            }
        }
        let has_no_distance = |it: &Planned| it.is_run() && it.length.km.is_none();
        found.stop(planned.iter().any(has_no_distance), Why::NoDistance);
        (rules, found)
    }

    /// What of a workout is outside these limits.
    fn outside(
        &self,
        limits: &Limits,
        it: &Planned,
        input: &DailyInput,
        week: WeekRuns,
        joint_week_km: Option<f64>,
    ) -> Vec<Outside> {
        let share = limits.planned_share;
        let only_if = |is_it: bool, outside| is_it.then_some(outside);
        let is_share_kept = only_if(share < 1.0, Outside::IsShareKept { share });
        let spares = |it: &AreaLimit| *it > AreaLimit::NoIncrease;
        let spares_area = limits.areas.values().any(spares) || !limits.avoid_exercises.is_empty();
        let found = match &it.workout.kind {
            WorkoutKind::Run(kind, _) => {
                return self.run_outside(limits, *kind, it, input, week, joint_week_km);
            }
            WorkoutKind::Lift(_) if limits.forbids_lifts || limits.lift == LiftLimit::None => {
                [Some(Outside::Lift), None]
            }
            WorkoutKind::Lift(_) => [
                only_if(limits.lift == LiftLimit::Light, Outside::OnlyLightLift),
                only_if(spares_area, Outside::LiftSparesArea),
            ],
            WorkoutKind::Ride => match limits.ride {
                RideLimit::Planned => [is_share_kept, None],
                RideLimit::Optional => [Some(Outside::OnlyByChoice), is_share_kept],
                RideLimit::None => [Some(Outside::Ride), None],
            },
            WorkoutKind::Walk => [only_if(!limits.allows_walk, Outside::Walk), None],
            WorkoutKind::Rest => [None, None],
        };
        found.into_iter().flatten().collect()
    }

    fn run_outside(
        &self,
        limits: &Limits,
        kind: RunKind,
        it: &Planned,
        input: &DailyInput,
        week: WeekRuns,
        joint_week_km: Option<f64>,
    ) -> Vec<Outside> {
        let (day, log) = (input.day, &input.log);
        if limits.forbids_runs || limits.allows_no_run() {
            let most = limits
                .runs_per_week
                .filter(|_| limits.is_week_full(day, log));
            let is_close = limits.rest_day_between_runs && log.may_have_run(day.plus(-1), true);
            return Vec::from([match most {
                Some(most) => Outside::RunsInWeek { most },
                None if is_close => Outside::DayBetweenRuns,
                None => Outside::AnyRun,
            }]);
        }
        let mut outside = Vec::new();
        let is_blocked = |kind| limits.blocked_runs.has(RunKinds::from(kind));
        if is_blocked(kind) {
            outside.push(Outside::Kind(kind));
        } else if it.is_long && is_blocked(RunKind::Long) {
            outside.push(Outside::Kind(RunKind::Long));
        }
        if limits.is_run_walk {
            outside.push(if it.has_breaks {
                Outside::AreBreaksEnough
            } else {
                Outside::WalkingBreaks
            });
        }
        if limits.planned_share < 1.0 {
            let share = limits.planned_share;
            outside.push(Outside::IsShareKept { share });
        }

        // Without a distance the day stays open anyway.
        let Some(km) = it.length.km else {
            return outside;
        };
        if let Some(most_km) = limits.max_run_km
            && km > most_km + NO_KM
        {
            outside.push(Outside::TooFar { most_km });
        }
        // A week with one or two runs goes by the usual one before the joint was sore: 40% of each would
        // make it smaller, and the next one smaller again.
        let old_week = joint_week_km.unwrap_or(0.0);
        if let Some(share) = limits.max_share_of_week {
            let least = if week.runs <= 2 { old_week } else { 0.0 };
            let most_km = share * week.km.max(least);
            let so_far = log.entry(day).map_or(0.0, |it| it.run_km);
            if so_far + km > most_km + NO_KM {
                outside.push(Outside::ShareOfWeek { most_km });
            }
        }
        if let Some(step) = limits.week_step {
            let monday = day.week_start();
            let training = &self.config.training;
            let usual = training.usual_week(log.base_km(monday.plus(-1), false));
            let least = week.runs.clamp(1, 3) as f64 * training.run_cap_floor_km;
            let most_km = (usual.unwrap_or(0.0).max(old_week) * (1.0 + step)).max(least);
            if log.km_without_races(monday, day) + km > most_km + NO_KM {
                outside.push(Outside::WeekGrows { most_km });
            }
        }
        outside
    }

    // What no single day knows

    /// W1 to W7, as far as the daily rules don't have them, and how many workouts a day may have.
    fn between_days(
        &self,
        day: Day,
        planned: &[Planned],
        rules: &DailyRules,
        done: &Done,
        found: &mut Found,
    ) {
        let (log, config) = (&done.log, self.config);
        let training = &config.training;
        let is_relaxed = config.plan.level == TrainingLevel::Relaxed;
        let has = |is: fn(&Planned) -> bool| planned.iter().any(is);
        let has_lift = has(Planned::is_lift);
        let yesterday = day.plus(-1);

        // A walk is rest, unless it is a very long one.
        let counted = planned.iter().filter(|it| it.workout.is_training(training));
        let count = counted.clone().count() as i64;
        let was_trained = log.entry(day).is_some_and(|it| it.is_training);
        let kinds: Vec<_> = counted
            .map(|it| core::mem::discriminant(&it.workout.kind))
            .collect();
        let are_alike = kinds.first() == kinds.last();
        let goes_with_lift = has_lift && !has(|it| it.workout.kind == WorkoutKind::Walk);
        // The easy day after an emergency sign has one workout, whatever it was.
        let is_one = rules.is_back_from_emergency;
        let is_too_many = count > 2
            || (count == 2 && are_alike)
            || (is_one && count > 0 && count + i64::from(was_trained) > 1);
        found.stop(is_too_many, Why::TooMany);
        found.advise(count == 2 && (is_relaxed || !goes_with_lift), Why::TooMany);
        found.advise(was_trained && count > 0, Why::AlreadyTrained);

        let is_race_tomorrow = self.input.days_to_race == Some(day.since(self.input.day) + 1);
        let is_after_hard = is_relaxed && has_lift && log.has_hard_run(yesterday);
        let is_apart = !(has(Planned::is_hard_run) && is_race_tomorrow) && !is_after_hard;
        found.advise(!is_apart, Why::Week(WeekRule::HardDaysApart));
        let had_lift = log.entry(yesterday).is_some_and(|it| it.lifts > 0);
        found.advise(has_lift && had_lift, Why::Week(WeekRule::LiftsApart));
        let is_on_long = has_lift && has(|it| it.is_long);
        found.advise(is_on_long, Why::Week(WeekRule::NoLiftOnLongRun));

        // A day with only a walk never takes one of the training days.
        let takes_day = |it: &crate::TrainingDay| it.is_training && !it.is_only_walk;
        let is_new_day = has(|it| it.workout.kind != WorkoutKind::Walk)
            && !log.entry(day).is_some_and(takes_day);
        let days = log.between(day.week_start(), yesterday);
        let days = days.filter(|it| takes_day(it)).count() as i64;
        let is_rest_due = days >= self.week.max_train_days
            || (is_relaxed && log.days_in_row(day, training) >= RELAXED_DAYS_IN_ROW);
        found.advise(is_new_day && is_rest_due, Why::Week(WeekRule::RestDays));

        let free = self.week.free_days.get(&day.weekday());
        let has_time =
            day == self.input.day && self.input.minutes_available.is_some_and(|it| it > 0);
        let is_free = !self.week.days_off.contains(&day) && (free.is_some() || has_time);
        let has_room = is_free && (count < 2 || free.is_some_and(|it| it.allows_two));
        found.advise(count > 0 && !has_room, Why::Week(WeekRule::FreeDays));

        let is_early = (has(Planned::is_quality) && !log.is_quality_due(day, config))
            || (has_lift && log.is_lift_new(day, config));
        found.advise(is_early, Why::TooEarly);

        // A whole week is behind most of these rules, and a run without a distance is never 0 km. What a break
        // leaves goes by the last run before it and the usual week then.
        let today = self.input.day;
        let is_open = |day| done.is_open(day, today);
        let is_unsure = |day: Day| {
            is_open(day)
                || (day < today && log.is_unknown(day))
                || log.entry(day).is_some_and(|it| it.has_unknown_km)
        };
        let has_start = rules.start != Limits::default();
        let is_unknown = (1..=6).any(|ago| is_unsure(day.plus(-ago)))
            || (has_start && (7..=27).any(|ago| is_open(day.plus(-ago))));
        found.advise(count > 0 && is_unknown, Why::NotKnown);
    }

    /// Whether the week stays near the usual one.
    fn size_of_week(
        &self,
        day: Day,
        planned: &[Planned],
        rules: &DailyRules,
        log: &DayLog,
        found: &mut Found,
    ) {
        let (training, plan) = (&self.config.training, &self.config.plan);
        let monday = day.week_start();
        for run in planned.iter().filter(|it| it.is_run()) {
            let km = log.km_without_races(monday, day) + run.length.km.unwrap_or(0.0);
            let has_cap = rules.fired.iter().any(|it| it.limits.max_week_km.is_some());
            match training.usual_week(log.base_km(monday.plus(-1), false)) {
                Some(usual) => {
                    let most_km = usual + (usual * plan.week_step).max(plan.week_step_km);
                    let most_km = Some(most_km).filter(|it| km > it + NO_KM);
                    found.advise(most_km.is_some(), Why::MoreThanUsual { most_km });
                }
                None => found.advise(!has_cap, Why::NotKnown),
            }
            // The last week before a race has its own distances, and only Swift knows them.
            let to_race = self
                .input
                .days_to_race
                .map(|it| it - day.since(self.input.day));
            let is_race_week = to_race.is_some_and(|it| (1..=7).contains(&it));
            found.advise(is_race_week, Why::NotKnown);
        }

        // All that they train.
        let is_ratio = |it: &CautionSign| matches!(it, CautionSign::HighRatio(_));
        let load: f64 = planned
            .iter()
            .map(|it| it.workout.load(log.usual_lift_sets, training))
            .sum();
        let week = log.load_ratio(monday.plus(6), load, training);
        let is_over_usual = plan.level == TrainingLevel::Relaxed
            && load > 0.0
            && week.is_some_and(|it| it > 1.0 + NO_KM);
        let is_more = is_over_usual || rules.caution.signs.iter().any(is_ratio);
        found.advise(is_more, Why::MoreThanUsual { most_km: None });
        // For runs the distance says it too. A ride has only the load.
        let is_ride = |it: &Planned| it.workout.kind == WorkoutKind::Ride;
        let mut rides = planned.iter().filter(|it| is_ride(it));
        let is_unknown = rides.any(|it| it.length.minutes.is_none() || week.is_none());
        found.advise(is_unknown, Why::NotKnown);
    }

    fn time(&self, day: Day, planned: &[Planned], found: &mut Found) {
        let said = self.input.minutes_available;
        let said = said.filter(|_| day == self.input.day);
        let free = self.week.free_days.get(&day.weekday());
        let Some(most) = said.or_else(|| free.and_then(|it| it.minutes)) else {
            return;
        };
        let known = planned.iter().filter_map(|it| it.length.minutes);
        let minutes: f64 = known.sum();
        // The app makes a lift as long as there is time for.
        let has_open_lift = planned
            .iter()
            .any(|it| it.is_lift() && it.length.minutes.is_none());
        let is_over = minutes > most as f64 || (has_open_lift && minutes >= most as f64);
        // What they said today no choice goes past.
        found.stop(is_over && said.is_some(), Why::TooLong { minutes: most });
        found.advise(is_over && said.is_none(), Why::TooLong { minutes: most });
    }

    // What the plan says

    fn planned_day(&self, asked: &AskedDay) -> PlannedDay {
        let all = || asked.workouts.iter().flatten();
        let mut races = all().filter(|it| it.kind == AskedKind::Run(RunKind::Race));
        PlannedDay {
            // `None` if one of them isn't clear.
            workouts: asked
                .workouts
                .as_ref()
                .and_then(|all| all.iter().map(|it| self.understood(it)).collect()),
            race_km: races.next().map(|it| match it.length {
                Some(Length::Km(km)) => km,
                _ => 0.0,
            }),
        }
    }

    fn understood(&self, asked: &AskedWorkout) -> Option<Planned> {
        let is_clear = asked.length.is_none_or(Length::is_clear)
            && asked.steps.iter().all(|block| {
                block.repeats > 0
                    && !block.steps.is_empty()
                    && block.steps.iter().all(|it| it.length.is_clear())
            });
        let is_run = matches!(asked.kind, AskedKind::Run(_));
        if !is_clear || (!is_run && !asked.steps.is_empty()) {
            return None;
        }
        let no_length = RunLength {
            km: None,
            minutes: None,
        };
        let (kind, length) = match (asked.kind, asked.length) {
            (AskedKind::Run(RunKind::Race), _) => return None,
            (AskedKind::Run(kind), _) => {
                let mut steps = asked.steps.iter().flat_map(|it| &it.steps);
                let is_hard = steps.any(|it| it.effort.is_hard());
                let kind = if is_hard { RunKind::Quality } else { kind };
                let length = self.run_length(kind, asked)?;
                let run = length.km.map(|km| PlannedRun {
                    km,
                    // No rule here looks at it, and the app says to skip hills when a limit does.
                    effort: 3,
                    no_hills: true,
                    is_run_walk: false,
                });
                (WorkoutKind::Run(kind, run), length)
            }
            // What is in it is the app's, and so is what it spares. Until then it is heavy on the legs.
            (AskedKind::Lift, length) => {
                let lift = WorkoutKind::Lift(Some(PlannedLift {
                    is_light: false,
                    avoid: BTreeSet::new(),
                    go_easy: BTreeSet::new(),
                    has_light_legs: false,
                    most_sets: None,
                }));
                match length {
                    None => (lift, no_length),
                    Some(Length::Seconds(seconds)) => (lift, in_minutes(seconds / 60.0)),
                    Some(Length::Km(_)) => return None,
                }
            }
            (AskedKind::Ride | AskedKind::Walk, None) => return None,
            (AskedKind::Ride, Some(Length::Km(_))) => (WorkoutKind::Ride, no_length),
            (AskedKind::Ride, Some(Length::Seconds(it))) => {
                (WorkoutKind::Ride, in_minutes(it / 60.0))
            }
            (AskedKind::Walk, Some(Length::Km(km))) => {
                (WorkoutKind::Walk, in_minutes(km * WALK_PACE))
            }
            (AskedKind::Walk, Some(Length::Seconds(it))) => {
                (WorkoutKind::Walk, in_minutes(it / 60.0))
            }
        };
        let is_real = length.minutes.is_none_or(|it| it <= MOST_MINUTES)
            && length.km.is_none_or(|it| it <= MOST_KM);
        if !is_real {
            return None;
        }
        let has_break = |block: &Block| block.steps.iter().any(|it| it.effort == StepEffort::Walk);
        let whole_minutes = |minutes: f64| {
            let whole = minutes as i64;
            whole + i64::from(whole as f64 + 1e-9 < minutes)
        };
        Some(Planned {
            workout: Workout {
                kind,
                minutes: length.minutes.map(whole_minutes),
                is_light: false,
            },
            length,
            is_long: asked.kind == AskedKind::Run(RunKind::Long),
            has_breaks: !asked.steps.is_empty() && asked.steps.iter().all(has_break),
        })
    }

    /// `None` when the plan doesn't say how long it is. With both a length and steps the further one counts.
    fn run_length(&self, kind: RunKind, asked: &AskedWorkout) -> Option<RunLength> {
        let today = self.input.day;
        let pace = self.input.log.usual_pace(today);
        let steps = (!asked.steps.is_empty())
            .then(|| self.week.paces.run_length(&asked.steps, pace, today));
        let whole = match asked.length {
            None => None,
            Some(Length::Km(km)) => Some(RunLength {
                km: Some(km),
                minutes: pace.map(|pace| km * pace),
            }),
            // How much of it is hard nobody knows, so nor how far it goes.
            Some(Length::Seconds(_)) if kind == RunKind::Quality && steps.is_none() => None,
            Some(Length::Seconds(seconds)) => Some(RunLength {
                km: pace.map(|pace| seconds / 60.0 / pace),
                minutes: Some(seconds / 60.0),
            }),
        };
        let further = |a: Option<f64>, b: Option<f64>| Some(a?.max(b?));
        match (whole, steps) {
            (Some(a), Some(b)) => Some(RunLength {
                km: further(a.km, b.km),
                minutes: further(a.minutes, b.minutes),
            }),
            (a, b) => a.or(b),
        }
    }
}

/// `level_days_in_row` of Relaxed, on top of `max_days_in_row`.
const RELAXED_DAYS_IN_ROW: i64 = 3;

fn in_minutes(minutes: f64) -> RunLength {
    RunLength {
        km: None,
        minutes: Some(minutes),
    }
}

fn race(km: f64) -> Workout {
    let run = PlannedRun {
        km,
        effort: 9,
        no_hills: false,
        is_run_walk: false,
    };
    Workout {
        kind: WorkoutKind::Run(RunKind::Race, Some(run)),
        minutes: None,
        is_light: false,
    }
}

/// What a daily rule says, in the words of the week where it has one.
fn reasons(fired: &FiredRule, outside: Outside) -> Vec<Why> {
    let word = |it: &RuleReason| match it {
        RuleReason::HardRunYesterday => Why::Week(WeekRule::HardDaysApart),
        RuleReason::HeavyLegsYesterday => Why::Week(WeekRule::FreshLegs),
        _ => Why::NotKnown,
    };
    match fired.rule {
        RuleId::Spacing => fired.reasons.iter().map(word).collect(),
        RuleId::RestDue => Vec::from([Why::Week(WeekRule::RestDays)]),
        RuleId::AlreadyTrained => Vec::from([Why::AlreadyTrained]),
        rule => Vec::from([Why::Day(rule, outside)]),
    }
}

impl Done {
    /// Nobody knows what was done on it, or will be.
    fn is_open(&self, day: Day, today: Day) -> bool {
        self.unclear.contains(&day) || (day < today && self.log.is_open(day))
    }
}

impl PlannedDay {
    fn run_km(&self) -> f64 {
        let all = self.workouts.iter().flatten();
        all.filter(|it| it.is_run())
            .filter_map(|it| it.length.km)
            .sum()
    }
}

impl Planned {
    /// A run is a long one by how far it goes, whatever it is called. How far the usual run goes isn't clear
    /// after a day that nobody knows, so then one that is close to the longest is long.
    fn by_length(&self, day: Day, done: &Done, today: Day) -> Planned {
        let mut it = self.clone();
        if let (WorkoutKind::Run(kind, _), Some(km)) = (&mut it.workout.kind, it.length.km) {
            let run = UnnamedRun { km, is_hard: None };
            let mut month = (1..=30).map(|ago| day.week_start().plus(-ago));
            it.is_long |= done.log.looks_like(&run, day) == RunKind::Long
                || (done.log.is_near_longest(km, day) && month.any(|it| done.is_open(it, today)));
            if it.is_long && *kind == RunKind::Easy {
                *kind = RunKind::Long;
            }
        }
        it
    }

    fn is_run(&self) -> bool {
        matches!(self.workout.kind, WorkoutKind::Run(..))
    }

    fn is_hard_run(&self) -> bool {
        matches!(self.workout.kind, WorkoutKind::Run(kind, _) if kind != RunKind::Easy)
    }

    fn is_quality(&self) -> bool {
        matches!(self.workout.kind, WorkoutKind::Run(RunKind::Quality, _))
    }

    fn is_lift(&self) -> bool {
        matches!(self.workout.kind, WorkoutKind::Lift(_))
    }
}
