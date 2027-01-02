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
use crate::pain::PainRecord;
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
    /// There is no word for a race. The days before and after it count with it.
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
    /// How many days without a lift come between two.
    pub lift_rest_days: i64,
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
    /// It is the day of a race. Another run on it isn't possible.
    RaceDay,
    /// Runs are shorter in the 7 days before a race, and nobody checks yet by how much.
    RaceWeek,
    /// Somebody qualified said how many runs 7 days may have, and with this one the race is one too many.
    CostsRace,
    /// Something was done on that day already.
    AlreadyTrained,
    /// It fits if the check-ins until that morning say that nothing hurts. Without them it is more than the
    /// app would advise.
    CheckIn,
    /// The answer depends on this, which nobody knows yet.
    NotKnown(Unknown),
}

/// What nobody knows yet. **One for each thing that a person would call by another name,** so that the app can say
/// what is missing. A new one needs a line of its own there.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Unknown {
    /// What they will do on this day. It has no plan yet, or none that is clear.
    Plan(Day),
    /// What they did on this day, because not all of it has synced.
    Sync(Day),
    /// How far they ran on this day.
    Distance(Day),
    /// What is usual for them. Too little of their training is known, or there was too little.
    UsualWeek,
    /// How short runs have to be this close to a race. Only Swift knows the weeks that a race plan makes.
    NearRace,
    /// How long it takes, on a day with so much time.
    Time { minutes: i64 },
    /// How long a ride takes that is given in kilometers.
    RideTime,
    /// When they will be well again.
    Illness,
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
///
/// What a daily rule says of its morning is a `Why::Day` with that rule, also if it is about the same: whoever was told
/// of one of these may still not know of that.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum WeekRule {
    /// W1. No hard run on the day before a race. On Relaxed no lift after a hard run either.
    HardDaysApart,
    /// W2. No leg lifting the day before a hard run.
    FreshLegs,
    /// W3. Enough days without a lift between two.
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

/// All that is asked about, and every race that anybody knows of.
#[derive(Debug)]
struct Plan {
    /// Without the races. `None` for a day that nobody can read.
    days: BTreeMap<Day, Option<Vec<Planned>>>,
    /// How far each one goes: the one that they train for, those in the plan, and today's.
    races: BTreeMap<Day, f64>,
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
}

/// What the person will say on the mornings to come. Nobody knows, so each one is asked with all of these. What
/// the best answers don't allow isn't possible. What only silence doesn't allow isn't known, or needs a good
/// check-in.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Answers {
    /// Being ill passes tomorrow, and no sore spot hurts any more.
    Best,
    /// No sore spot hurts any more, and nobody says that being ill has passed.
    CheckIns,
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

    fn has(&self, why: &Why) -> bool {
        self.all().any(|it| it == why)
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
    /// A word for each day from today on, in order. `None` for a day that isn't clear, for a race, for one
    /// that is over, and for one that is more than 17 weeks away.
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
        let plan = self.plan(days);
        let last = plan.days.keys().next_back().copied().unwrap_or(today);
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
        plan.days.keys().map(word).collect()
    }

    /// How long a run may be can depend on how far the whole week goes, and the other way round. So one day
    /// after the other is left out of the week until all that is left is possible. Of the runs that are
    /// only too long for their week it is the longest, because without it the others may be fine.
    fn week(&self, days: &[Day], plan: &Plan, before: Done) -> (BTreeMap<Day, Option<Word>>, Done) {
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
                let km = |day| plan.run_km(day);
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
        plan: &Plan,
        mut done: Done,
        left_out: &BTreeMap<Day, Word>,
    ) -> (BTreeMap<Day, Option<Word>>, Done) {
        let (today, training) = (self.input.day, &self.config.training);
        let mut week = WeekRuns { km: 0.0, runs: 0 };
        // Days to come that nobody can read, or that aren't in the plan, and those of a race. Each may hold a run.
        let mut unclear = Vec::new();
        if let (Some(first), Some(last)) = (days.first(), days.last()) {
            let monday = first.week_start();
            week.km = done.log.km_without_races(monday, *last);
            week.runs = done.log.between(monday, *last).map(|it| it.runs).sum();
        }
        for day in days.iter().filter(|it| !left_out.contains_key(it)) {
            let workouts = plan.days.get(day).and_then(Option::as_ref);
            if plan.races.contains_key(day) {
                unclear.push(Unknown::NearRace);
            } else if workouts.is_none() {
                unclear.push(Unknown::Plan(*day));
            }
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
            let planned = plan.days.get(day).and_then(Option::as_ref).map(|all| {
                let all = all.iter().map(|it| it.by_length(*day, &done, today));
                all.collect::<Vec<_>>()
            });
            let race_km = plan.races.get(day).copied();
            let word = left_out.get(day).cloned().or_else(|| {
                let planned = planned.as_ref()?;
                // There is no word for a race.
                let has_word = race_km.is_none() || !planned.is_empty();
                has_word.then(|| self.word(*day, planned, plan, (week, &unclear), &done))
            });
            // The days after a race come after it, whatever else is on its day. Today's may be in the log.
            let has_raced = done.log.entry(*day).is_some_and(|it| it.race_km > 0.0);
            let mut race_km = race_km.filter(|_| !has_raced);
            match &planned {
                None => {
                    done.unclear.insert(*day);
                    race_km = race_km.map(|_| self.longest_race_km());
                }
                Some(_) if matches!(word, Some(Word::NotPossible(_))) => {}
                Some(planned) => {
                    for it in planned {
                        done.log.add_planned(&it.workout, *day, training);
                    }
                }
            }
            if let Some(km) = race_km {
                done.log.add_planned(&race(km), *day, training);
            }
            words.insert(*day, word);
        }
        (words, done)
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
        plan: &Plan,
        (week, unclear): (WeekRuns, &[Unknown]),
        done: &Done,
    ) -> Word {
        if planned.is_empty() {
            return Word::Fits;
        }
        let to_race = plan.to_race(day).next().map(|it| it.0);
        let morning = |answers| self.morning(day, planned, to_race, &done.log, answers);
        let best = morning(Answers::Best);
        let (rules, mut found) = self.daily(&best, planned, week);
        // First without what nobody can know yet, then without what they say about a sore spot either.
        let fuller = WeekRuns {
            runs: week.runs + unclear.len() as i64,
            ..week
        };
        for answers in [Answers::CheckIns, Answers::None] {
            let silent = morning(answers);
            if silent == best && unclear.is_empty() {
                continue;
            }
            let (_, others) = self.daily(&silent, planned, fuller);
            let new: Vec<_> = others.all().filter(|it| !found.has(it)).collect();
            if new.is_empty() {
                continue;
            }
            if answers == Answers::None {
                found.advise(true, Why::CheckIn);
                break;
            }
            // Some of it is there with the best answers too. That is from the days of this week that aren't clear.
            let (_, of_week) = self.daily(&best, planned, fuller);
            let is_of_week = new.iter().any(|it| of_week.has(it));
            let is_ill = new.iter().any(|it| !of_week.has(it));
            for it in unclear.iter().filter(|_| is_of_week) {
                found.advise(true, Why::NotKnown(*it));
            }
            found.advise(is_ill, Why::NotKnown(Unknown::Illness));
            break;
        }
        self.between_days(day, planned, plan, &rules, done, &mut found);
        self.size_of_week(day, planned, plan, &rules, &done.log, &mut found);
        self.time(day, planned, &mut found);
        let has_race = plan.races.contains_key(&day);
        let has_run = planned.iter().any(Planned::is_run);
        found.stop(has_race && has_run, Why::RaceDay);
        found.advise(has_race, Why::RaceDay);
        found.word()
    }

    /// What the daily rules will look at on that morning.
    ///
    /// **Every field is written out, so a new one doesn't compile until somebody has said what it is on a
    /// later day.**
    fn morning(
        &self,
        day: Day,
        planned: &[Planned],
        to_race: Option<i64>,
        log: &DayLog,
        answers: Answers,
    ) -> DailyInput {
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
            pain: if answers != Answers::None {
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
            // Nothing shortens a race, so these would be the rules for the race alone. It gets no word.
            is_race_day: false,
            is_done: *is_done && is_today,
            // It was for this race. After it the usual steps count again.
            risk_accepted: *risk_accepted
                && (is_today || days_to_race.is_some_and(|it| it >= day.since(*today))),
            days_to_race: to_race,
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
                for why in reasons(fired, it, input) {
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
        plan: &Plan,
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

        let is_race_tomorrow = plan.to_race(day).any(|(days, _)| days == 1);
        let is_after_hard = is_relaxed && has_lift && log.has_hard_run(yesterday);
        let is_apart = !(has(Planned::is_hard_run) && is_race_tomorrow) && !is_after_hard;
        found.advise(!is_apart, Why::Week(WeekRule::HardDaysApart));
        let since = day.plus(-self.week.lift_rest_days);
        let had_lift = log.between(since, yesterday).any(|it| it.lifts > 0);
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
        let has_start = rules.start != Limits::default();
        for ago in 1..=27 {
            let (it, is_near) = (day.plus(-ago), ago <= 6);
            let hidden = done.hides_km(it, today);
            let hidden = hidden.filter(|_| is_near || has_start);
            // From before anything is known, so no week is.
            let is_before = is_near && it < today && log.is_unknown(it);
            let unknown = hidden.or(is_before.then_some(Unknown::UsualWeek));
            if let Some(unknown) = unknown.filter(|_| count > 0) {
                found.advise(true, Why::NotKnown(unknown));
            }
        }
    }

    /// Whether a race in the next 6 days still had its place among the runs that somebody qualified allowed, and has
    /// none with the ones of `day`. Like `runsWithRace` in Swift.
    fn costs_race(&self, day: Day, planned: &[Planned], plan: &Plan, log: &DayLog) -> bool {
        let runs = planned.iter().filter(|it| it.is_run()).count() as i64;
        let mut races = plan.to_race(day).take_while(|(days, _)| *days <= 6);
        races.any(|(days, _)| {
            let race = day.plus(days);
            let mut log = log.clone();
            log.plan(self.input.day, race);
            let of_spot = |it: &PainRecord| it.status(race, &log, self.config).race_limits;
            let limits: Vec<_> = self.input.pain.iter().map(of_spot).collect();
            let limits = Limits::strictest(&limits);
            let most = limits.runs_per_week;
            !limits.blocked_runs.has(RunKinds::RACE)
                && most.is_some_and(|most| log.runs_in_week(race) + runs >= most)
        })
    }

    /// Whether the week stays near the usual one.
    fn size_of_week(
        &self,
        day: Day,
        planned: &[Planned],
        plan: &Plan,
        rules: &DailyRules,
        log: &DayLog,
        found: &mut Found,
    ) {
        let (training, config) = (&self.config.training, &self.config.plan);
        let monday = day.week_start();
        for run in planned.iter().filter(|it| it.is_run()) {
            let km = log.km_without_races(monday, day) + run.length.km.unwrap_or(0.0);
            let has_cap = rules.fired.iter().any(|it| it.limits.max_week_km.is_some());
            match training.usual_week(log.base_km(monday.plus(-1), false)) {
                Some(usual) => {
                    let most_km = usual + (usual * config.week_step).max(config.week_step_km);
                    let most_km = Some(most_km).filter(|it| km > it + NO_KM);
                    found.advise(most_km.is_some(), Why::MoreThanUsual { most_km });
                }
                None => found.advise(!has_cap, Why::NotKnown(Unknown::UsualWeek)),
            }
            // The weeks before a race have their own distances, and only Swift knows them.
            let is_race_week = plan.to_race(day).any(|(days, _)| days <= 7);
            let is_taper = plan.to_race(day).any(|(days, km)| days <= taper_days(km));
            let no_long = Why::Day(RuleId::RaceWeek, Outside::Kind(RunKind::Long));
            found.stop(is_race_week && run.is_long, no_long);
            found.advise(is_race_week, Why::RaceWeek);
            let is_taper_only = is_taper && !is_race_week;
            found.advise(is_taper_only, Why::NotKnown(Unknown::NearRace));
        }
        found.advise(self.costs_race(day, planned, plan, log), Why::CostsRace);

        // All that they train.
        let is_ratio = |it: &CautionSign| matches!(it, CautionSign::HighRatio(_));
        let load: f64 = planned
            .iter()
            .map(|it| it.workout.load(log.usual_lift_sets, training))
            .sum();
        let week = log.load_ratio(monday.plus(6), load, training);
        let is_over_usual = config.level == TrainingLevel::Relaxed
            && load > 0.0
            && week.is_some_and(|it| it > 1.0 + NO_KM);
        let is_more = is_over_usual || rules.caution.signs.iter().any(is_ratio);
        found.advise(is_more, Why::MoreThanUsual { most_km: None });
        // For runs the distance says it too. A ride has only the load.
        let is_ride = |it: &Planned| it.workout.kind == WorkoutKind::Ride;
        for ride in planned.iter().filter(|it| is_ride(it)) {
            let has_no_time = ride.length.minutes.is_none();
            found.advise(has_no_time, Why::NotKnown(Unknown::RideTime));
            let has_no_usual = !has_no_time && week.is_none();
            found.advise(has_no_usual, Why::NotKnown(Unknown::UsualWeek));
        }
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
        let is_open = |it: &Planned| !it.is_lift() && it.length.minutes.is_none();
        let is_unknown = !is_over && planned.iter().any(is_open);
        let time = Unknown::Time { minutes: most };
        found.advise(is_unknown, Why::NotKnown(time));
    }

    // What the plan says

    fn plan(&self, asked: &[AskedDay]) -> Plan {
        let mut days = BTreeMap::new();
        // 0 when nobody said how far it goes.
        let mut races = BTreeMap::new();
        for AskedDay { day, workouts } in asked {
            let is_race = |it: &&AskedWorkout| it.kind == AskedKind::Run(RunKind::Race);
            let mut all_races = workouts.iter().flatten().filter(is_race);
            let planned = match (all_races.next(), workouts) {
                (Some(race), Some(all)) => {
                    let km = match race.length {
                        Some(Length::Km(km)) => km,
                        _ => 0.0,
                    };
                    races.insert(*day, km);
                    // With anything else on its day nobody knows what belongs to the race.
                    (all.len() == 1).then(Vec::new)
                }
                // `None` if one of them isn't clear.
                (_, all) => all
                    .as_ref()
                    .and_then(|all| all.iter().map(|it| self.understood(it)).collect()),
            };
            let is_twice = days.contains_key(day);
            days.insert(*day, planned.filter(|_| !is_twice));
        }
        let today = self.input.day;
        if let Some(days) = self.input.days_to_race {
            races.insert(today.plus(days), self.week.race_km.unwrap_or(0.0));
        }
        // They marked today's run as a race. It may be another one than the one they train for.
        if self.input.is_race_day {
            races.entry(today).or_insert(0.0);
        }
        for km in races.values_mut() {
            let is_known = *km > 0.0 && *km <= MOST_KM;
            if !is_known {
                *km = self.longest_race_km();
            }
        }
        Plan { days, races }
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

/// What a daily rule says.
fn reasons(fired: &FiredRule, outside: Outside, input: &DailyInput) -> Vec<Why> {
    let yesterday = input.day.plus(-1);
    let word = |it: &RuleReason| match it {
        RuleReason::HardRunYesterday => Why::Day(RuleId::Spacing, outside),
        RuleReason::HeavyLegsYesterday => Why::Week(WeekRule::FreshLegs),
        // Nobody knows what yesterday was.
        _ if input.log.is_open(yesterday) => Why::NotKnown(Unknown::Sync(yesterday)),
        _ => Why::NotKnown(Unknown::UsualWeek),
    };
    match fired.rule {
        RuleId::Spacing => fired.reasons.iter().map(word).collect(),
        RuleId::AlreadyTrained => Vec::from([Why::AlreadyTrained]),
        rule => Vec::from([Why::Day(rule, outside)]),
    }
}

/// How long before a race the distances go down ("Taper" in docs/recommendation.md). 5% over still counts as
/// the distance.
fn taper_days(race_km: f64) -> i64 {
    match race_km / 1.05 {
        km if km <= 10.0 => 7,
        km if km <= 21.1 => 14,
        _ => 21,
    }
}

impl Plan {
    /// How many days it is from `day` to each race after it, and how far that one goes. The nearest first.
    fn to_race(&self, day: Day) -> impl Iterator<Item = (i64, f64)> {
        let after = self.races.range(day.plus(1)..);
        after.map(move |(race, km)| (race.since(day), *km))
    }

    fn run_km(&self, day: &Day) -> f64 {
        let all = self.days.get(day).into_iter().flatten().flatten();
        all.filter(|it| it.is_run())
            .filter_map(|it| it.length.km)
            .sum()
    }
}

impl Done {
    /// Why nobody knows how far they ran on it, or will. `None` if it is known.
    fn hides_km(&self, day: Day, today: Day) -> Option<Unknown> {
        let has_unknown_km = self.log.entry(day).is_some_and(|it| it.has_unknown_km);
        if self.unclear.contains(&day) {
            Some(Unknown::Plan(day))
        } else if day < today && self.log.is_open(day) {
            Some(Unknown::Sync(day))
        } else {
            has_unknown_km.then_some(Unknown::Distance(day))
        }
    }
}

impl Planned {
    /// A run is a long one by how far it goes, whatever it is called. How far the usual run goes isn't clear
    /// after a day or a distance that nobody knows, so then one that is close to the longest is long.
    fn by_length(&self, day: Day, done: &Done, today: Day) -> Planned {
        let mut it = self.clone();
        if let (WorkoutKind::Run(kind, _), Some(km)) = (&mut it.workout.kind, it.length.km) {
            let run = UnnamedRun { km, is_hard: None };
            let mut month = (1..=30).map(|ago| day.week_start().plus(-ago));
            it.is_long |= done.log.looks_like(&run, day) == RunKind::Long
                || (done.log.is_near_longest(km, day)
                    && month.any(|it| done.hides_km(it, today).is_some()));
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
