//! Whether a week that is given fits, such as one that Claude proposed. The words are in docs/planning.md,
//! and the rules between days are W1 to W7 in docs/recommendation.md.
use alloc::collections::{BTreeMap, BTreeSet};
use alloc::vec::Vec;

use crate::ahead::Part;
use crate::daily::{DailyInput, DailyRules, RuleId};
use crate::paces::{Block, Length, Paces, RunLength, StepEffort};
use crate::workout::NO_KM;
use crate::{
    Config, Day, DaysAhead, LiftLimit, Limits, PlannedLift, PlannedRun, RideLimit, RunKind,
    RunKinds, Workout, WorkoutKind,
};

/// The furthest day that gets a word: a plan has 16 weeks at most, and may start next week.
const MOST_DAYS_AHEAD: i64 = 17 * 7;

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
    /// Not a race. A plan can't hold one, so a day with one isn't clear.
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
    /// How far the race goes that they train for. Without it the days after one count as after a marathon.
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
    /// More than two workouts, or two of a kind.
    TooMany,
    /// Longer than they have on that weekday, or nobody knows how long it is.
    TooLong { minutes: i64 },
    /// It is the day of their race.
    RaceDay,
    /// Something was done on that day already.
    AlreadyTrained,
    /// Something before it isn't known that the answer depends on.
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
    QualityInWeek {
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
    /// Runs and rides are only this share of what they would be. The run is longer than that share of the
    /// longest one.
    LongerThanShare {
        share: f64,
    },
    /// The same, and nobody knows what it would be.
    IsShareKept {
        share: f64,
    },
    TooLong {
        minutes: i64,
    },
    Ride,
    /// No ride is planned then, but one is fine.
    OnlyByChoice,
    Walk,
    Lift,
    /// The app makes the lift a light one.
    OnlyLightLift,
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
        )
    }
}

/// The rules between the days of a week.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum WeekRule {
    /// W1. No two hard runs on two days in a row.
    HardRunsApart,
    /// W2. No leg lifting the day before a hard run.
    FreshLegs,
    /// W3. No lifting on two days in a row.
    LiftsApart,
    /// W4. No lift on the day of the long run.
    NoLiftOnLongRun,
    /// W5. Enough days of rest.
    RestDays,
    /// W6. No leg lifting in the 2 days before a race.
    BeforeRace,
    /// W7. Only on days that they have.
    FreeDays,
}

/// Goes through the days of a plan, each as if the ones before it had been done as planned.
#[derive(Clone, Debug)]
pub struct WeekCheck {
    ahead: DaysAhead,
    today: Day,
    race_day: Option<Day>,
    /// They marked today's run as a race. It may be another one than the one they train for.
    is_race_today: bool,
    week: Week,
    config: Config,
    /// They said how much time they have today, so it is a day they have.
    has_time_today: bool,
    /// Training days in a row up to yesterday.
    days_in_row: i64,
    /// Minutes a km.
    usual_pace: Option<f64>,
    /// The longest run of the month, without what is planned.
    longest_km: Option<f64>,
    /// The usual week when a sore joint was logged.
    joint_week_km: Option<f64>,
    /// Days of the plan that nobody can read.
    unclear: BTreeSet<Day>,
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

/// The runs of a week, from Monday to Sunday, done or planned.
#[derive(Clone, Copy, Debug, Default)]
struct WeekRuns {
    /// Without what isn't possible, and without a race that is still to come.
    km: f64,
    runs: i64,
    /// With all of that.
    most_runs: i64,
}

impl WeekCheck {
    /// `rules` is what came out of `input`, once the plan has set the week in it.
    pub fn new(rules: &DailyRules, input: &DailyInput, config: &Config, week: &Week) -> WeekCheck {
        // Nothing shortens a race, so on its day the rules are for the race alone. A plan never holds one.
        let without_race = input.is_race_day.then(|| DailyInput {
            is_race_day: false,
            ..input.clone()
        });
        let without_race = without_race.map(|input| DailyRules::new(&input, config));
        let rules = without_race.as_ref().unwrap_or(rules);
        let (today, log) = (rules.day, &input.log);
        let joints = input.pain.iter().zip(&rules.pain);
        let joints = joints.filter(|(_, it)| it.later_limits.max_share_of_week.is_some());
        WeekCheck {
            ahead: DaysAhead::new(rules, input, config),
            today,
            race_day: input.days_to_race.map(|days| today.plus(days)),
            is_race_today: input.is_race_day,
            week: week.clone(),
            config: config.clone(),
            has_time_today: input.minutes_available.is_some_and(|it| it > 0),
            days_in_row: log.days_in_row(today, &config.training),
            usual_pace: log.usual_pace(today),
            longest_km: log.longest_km(today),
            joint_week_km: joints
                .filter_map(|(record, _)| record.issue.before.usual_week_km)
                .reduce(f64::min),
            unclear: BTreeSet::new(),
        }
    }

    /// A word for each day from today on, in order. `None` for a day that isn't clear, for one that is over,
    /// and for one that is more than 17 weeks away.
    ///
    /// **Give every day from today to the last one,** also those of the plan that stands. A day that is
    /// missing in between counts as one that nobody knows. So does one that is in here twice.
    ///
    /// A day that isn't possible stays open, so for the days after it nothing is done on it.
    pub fn words(&self, days: &[AskedDay]) -> Vec<(Day, Option<Word>)> {
        let mut asked: BTreeMap<Day, Option<Vec<Planned>>> = BTreeMap::new();
        for it in days {
            let is_new = !asked.contains_key(&it.day);
            let planned = it.workouts.as_ref().filter(|_| is_new);
            let planned = planned.and_then(|all| self.all_understood(all));
            asked.insert(it.day, planned);
        }
        // How long a week is depends on what is possible in it, and the other way round. So what isn't
        // possible is left out of the week, until nothing changes. A shorter week never allows more.
        let mut left_out = BTreeSet::new();
        loop {
            let words = self.clone().pass(&asked, &left_out);
            let not_possible = words.iter().filter_map(|(day, word)| {
                matches!(word, Some(Word::NotPossible(_))).then_some(*day)
            });
            let count = left_out.len();
            left_out.extend(not_possible);
            if left_out.len() == count {
                return words;
            }
        }
    }

    fn pass(
        mut self,
        asked: &BTreeMap<Day, Option<Vec<Planned>>>,
        left_out: &BTreeSet<Day>,
    ) -> Vec<(Day, Option<Word>)> {
        let weeks = self.weeks(asked, left_out);
        let mut words = Vec::new();
        let last = self.today.plus(MOST_DAYS_AHEAD);
        let before_today = asked.range(..self.today);
        words.extend(before_today.map(|(day, _)| (*day, None)));
        let mut next = self.today;
        for (day, planned) in asked.range(self.today..=last) {
            while next < *day {
                self.unclear.insert(next);
                self.add_race(next);
                next = next.plus(1);
            }
            next = day.plus(1);
            let word = planned.as_ref().map(|planned| {
                let week = weeks.get(&day.week_start()).copied();
                self.word(*day, planned, week.unwrap_or_default())
            });
            match (&word, planned) {
                (Some(Word::Fits | Word::FitsBut(_)), Some(planned)) => {
                    for it in planned {
                        self.ahead.add(&it.workout, *day);
                    }
                }
                (Some(Word::NotPossible(_)), _) => {}
                _ => {
                    self.unclear.insert(*day);
                }
            }
            self.add_race(*day);
            words.push((*day, word));
        }
        let too_far = asked.range(last.plus(1)..);
        words.extend(too_far.map(|(day, _)| (*day, None)));
        words
    }

    /// The race isn't part of a plan, but the days after it come after a race.
    fn add_race(&mut self, day: Day) {
        let has_raced = |it: &crate::TrainingDay| it.race_km > 0.0;
        if !self.has_race(day) || self.ahead.log().entry(day).is_some_and(has_raced) {
            return;
        }
        let longest = self.config.training.races.iter().map(|it| it.km);
        let known = self.week.race_km.filter(|_| self.race_day == Some(day));
        let km = known.unwrap_or(longest.fold(0.0, f64::max));
        let race = PlannedRun {
            km,
            effort: 9,
            no_hills: false,
            is_run_walk: false,
        };
        let race = Workout {
            kind: WorkoutKind::Run(RunKind::Race, Some(race)),
            minutes: None,
            is_light: false,
        };
        self.ahead.add(&race, day);
    }

    fn has_race(&self, day: Day) -> bool {
        self.race_day == Some(day) || (self.is_race_today && day == self.today)
    }

    fn weeks(
        &self,
        asked: &BTreeMap<Day, Option<Vec<Planned>>>,
        left_out: &BTreeSet<Day>,
    ) -> BTreeMap<Day, WeekRuns> {
        let mut weeks: BTreeMap<Day, WeekRuns> = BTreeMap::new();
        let mut add = |day: Day, km: f64, runs: i64, is_left_out: bool| {
            let week = weeks.entry(day.week_start()).or_default();
            week.most_runs += runs;
            if !is_left_out {
                week.km += km;
                week.runs += runs;
            }
        };
        let monday = self.today.week_start();
        for it in self.ahead.log().between(monday, self.today) {
            add(it.day, it.run_km, it.runs, false);
        }
        for (day, planned) in asked.range(self.today..) {
            for it in planned.iter().flatten() {
                if matches!(it.workout.kind, WorkoutKind::Run(..)) {
                    let km = it.length.km.unwrap_or(0.0);
                    add(*day, km, 1, left_out.contains(day));
                }
            }
        }
        if let Some(day) = self.race_day {
            add(day, 0.0, 1, true);
        }
        weeks
    }

    fn word(&mut self, day: Day, planned: &[Planned], week: WeekRuns) -> Word {
        if planned.is_empty() {
            return Word::Fits;
        }
        let workouts: Vec<&Workout> = planned.iter().map(|it| &it.workout).collect();
        if has_too_many(&workouts) {
            return Word::NotPossible(Vec::from([Why::TooMany]));
        }
        let is_run = |it: &&Planned| matches!(it.workout.kind, WorkoutKind::Run(..));
        let (mut stops, mut advice) = (Vec::new(), Vec::new());
        if planned
            .iter()
            .filter(is_run)
            .any(|it| it.length.km.is_none())
        {
            stops.push(Why::NoDistance);
        }
        let mut parts = self.ahead.parts(day);
        parts.sort_by_key(|it| it.rule);
        for part in &parts {
            for it in planned {
                for outside in self.outside(&part.limits, it, day, week) {
                    let is_stop = part.is_by_hand && !outside.is_only_said();
                    let list = if is_stop { &mut stops } else { &mut advice };
                    add_once(list, Why::Day(part.rule, outside));
                }
            }
        }
        if !stops.is_empty() {
            return Word::NotPossible(stops);
        }

        let workouts: Vec<Workout> = planned.iter().map(|it| it.workout.clone()).collect();
        let mut broken = self.broken_rules(day, &workouts);
        if planned.iter().any(|it| it.is_long) && workouts.iter().any(is_lift) {
            broken.push(WeekRule::NoLiftOnLongRun);
        }
        for rule in broken {
            add_once(&mut advice, Why::Week(rule));
        }
        let free = self.week.free_days.get(&day.weekday());
        if let Some(most) = free.and_then(|it| it.minutes).filter(|_| day > self.today) {
            let minutes = planned
                .iter()
                .try_fold(0.0, |sum, it| Some(sum + self.minutes(it)?));
            if minutes.is_none_or(|it| it > most as f64) {
                advice.push(Why::TooLong { minutes: most });
            }
        }
        if self.has_race(day) {
            advice.push(Why::RaceDay);
        }
        if self.has_trained(day) && workouts.iter().any(is_training) {
            advice.push(Why::AlreadyTrained);
        }
        if self.depends_on_unknown(day, &workouts, &parts) {
            advice.push(Why::NotKnown);
        }
        if advice.is_empty() {
            Word::Fits
        } else {
            Word::FitsBut(advice)
        }
    }

    /// How long it takes. A lift without minutes is as long as their usual one.
    fn minutes(&self, planned: &Planned) -> Option<f64> {
        planned.length.minutes.or_else(|| {
            let training = &self.config.training;
            let usual = training.unknown_lift_minutes(self.ahead.log().usual_lift_sets);
            is_lift(&planned.workout).then_some(usual)
        })
    }

    // What a day allows

    /// What of a workout is outside one rule's limits.
    fn outside(&self, limits: &Limits, it: &Planned, day: Day, week: WeekRuns) -> Vec<Outside> {
        let mut outside = match &it.workout.kind {
            WorkoutKind::Run(kind, _) => self.run_outside(limits, *kind, it, day, week),
            WorkoutKind::Lift(_) if limits.forbids_lifts || limits.lift == LiftLimit::None => {
                Vec::from([Outside::Lift])
            }
            WorkoutKind::Lift(_) if limits.lift == LiftLimit::Light => {
                Vec::from([Outside::OnlyLightLift])
            }
            WorkoutKind::Ride => match limits.ride {
                RideLimit::Planned => Vec::new(),
                RideLimit::Optional => Vec::from([Outside::OnlyByChoice]),
                RideLimit::None => Vec::from([Outside::Ride]),
            },
            WorkoutKind::Walk if !limits.allows_walk => Vec::from([Outside::Walk]),
            WorkoutKind::Lift(_) | WorkoutKind::Walk | WorkoutKind::Rest => Vec::new(),
        };
        if matches!(it.workout.kind, WorkoutKind::Ride) && limits.planned_share < 1.0 {
            let share = limits.planned_share;
            outside.push(Outside::IsShareKept { share });
        }
        if let Some(minutes) = limits.max_minutes
            && self.minutes(it).is_none_or(|it| it > minutes as f64)
        {
            outside.push(Outside::TooLong { minutes });
        }
        outside
    }

    fn run_outside(
        &self,
        limits: &Limits,
        kind: RunKind,
        it: &Planned,
        day: Day,
        week: WeekRuns,
    ) -> Vec<Outside> {
        if limits.forbids_runs || limits.allows_no_run() {
            return Vec::from([Outside::AnyRun]);
        }
        let mut outside = Vec::new();
        let log = self.ahead.log();
        for (kind, is_it) in [
            (kind, true),
            (RunKind::Long, it.is_long && kind != RunKind::Long),
        ] {
            if is_it && limits.blocked_runs.has(RunKinds::from(kind)) {
                outside.push(Outside::Kind(kind));
            }
        }
        outside.extend(self.too_soon(limits, kind, day));
        if limits.is_run_walk {
            outside.push(if it.has_breaks {
                Outside::AreBreaksEnough
            } else {
                Outside::WalkingBreaks
            });
        }

        // Without a distance the day is open already.
        let Some(km) = it.length.km else {
            return outside;
        };
        if let Some(most_km) = limits.max_run_km
            && km > most_km + NO_KM
        {
            outside.push(Outside::TooFar { most_km });
        }
        // A week with one or two runs is planned from the usual one before the joint was sore: 40% of each
        // would make it smaller, and the next one smaller again.
        let least_week = if week.most_runs <= 2 {
            self.joint_week_km.unwrap_or(0.0)
        } else {
            0.0
        };
        let today = log.entry(day).map_or(0.0, |it| it.run_km);
        if let Some(share) = limits.max_share_of_week {
            let most_km = share * week.km.max(least_week);
            if today + km > most_km + NO_KM {
                outside.push(Outside::ShareOfWeek { most_km });
            }
        }
        if let Some(step) = limits.week_step {
            let monday = day.week_start();
            let training = &self.config.training;
            let usual = training.usual_week(log.base_km(monday.plus(-1), false));
            let usual = usual.unwrap_or(0.0).max(least_week);
            let least = week.runs.clamp(1, 3) as f64 * training.run_cap_floor_km;
            let most_km = (usual * (1.0 + step)).max(least);
            let so_far = log.between(monday, day).fold(0.0, |km, it| km + it.run_km);
            if so_far + km > most_km + NO_KM {
                outside.push(Outside::WeekGrows { most_km });
            }
        }
        if limits.planned_share < 1.0 {
            let share = limits.planned_share;
            let is_longer = self.longest_km.is_some_and(|it| km > share * it + NO_KM);
            outside.push(if is_longer {
                Outside::LongerThanShare { share }
            } else {
                Outside::IsShareKept { share }
            });
        }
        outside
    }

    /// What of one more run on `day` is over how many runs there may be, or how close together.
    pub fn too_soon(&self, limits: &Limits, kind: RunKind, day: Day) -> Vec<Outside> {
        let mut outside = Vec::new();
        let log = self.ahead.log();
        if let Some(most) = limits.runs_per_week
            && log.runs_in_week(day) >= most
        {
            outside.push(Outside::RunsInWeek { most });
        }
        if let Some(most) = limits.quality_per_week
            && kind == RunKind::Quality
            && log.quality_in_week(day) >= most
        {
            outside.push(Outside::QualityInWeek { most });
        }
        if limits.rest_day_between_runs && (log.has_run(day, day) || self.day_before(day).has_run) {
            outside.push(Outside::DayBetweenRuns);
        }
        outside
    }

    // Between days

    /// The rules of the week that these workouts break on `day`, after what was added before it.
    pub fn broken_rules(&self, day: Day, workouts: &[Workout]) -> Vec<WeekRule> {
        let has = |is: fn(&Workout) -> bool| workouts.iter().any(is);
        let (has_hard_run, has_lift) = (has(is_hard_run), has(is_lift));
        let is_long = |it: &Workout| matches!(it.kind, WorkoutKind::Run(RunKind::Long, _));
        let before = self.day_before(day);
        let to_race = self.race_day.map(|it| it.since(day));
        let training = &self.config.training;

        let has_trained = self.has_trained(day);
        let row = self.row_before(day);
        let trained = self.trained_this_week(day).0;
        let is_rest_due = row >= training.max_days_in_row || trained >= self.week.max_train_days;

        let is_off = self.week.days_off.contains(&day);
        let free = self.week.free_days.get(&day.weekday());
        let is_free = !is_off && (free.is_some() || (day == self.today && self.has_time_today));
        let planned = workouts.iter().filter(|it| it.kind != WorkoutKind::Rest);
        let count = planned.count();
        let has_room = is_free && (count < 2 || free.is_some_and(|it| it.allows_two));

        let rules = [
            (
                has_hard_run && (before.has_hard_run || to_race == Some(1)),
                WeekRule::HardRunsApart,
            ),
            (has_hard_run && before.has_heavy_legs, WeekRule::FreshLegs),
            (has_lift && before.has_lift, WeekRule::LiftsApart),
            (has_lift && has(is_long), WeekRule::NoLiftOnLongRun),
            (
                has(is_training) && !has_trained && is_rest_due,
                WeekRule::RestDays,
            ),
            (
                has_lift && to_race.is_some_and(|it| (0..=2).contains(&it)),
                WeekRule::BeforeRace,
            ),
            (count > 0 && !has_room, WeekRule::FreeDays),
        ];
        let broken = rules.iter().filter(|(is_broken, _)| *is_broken);
        broken.map(|(_, rule)| *rule).collect()
    }

    /// Counts workouts as done as planned, for the days after it.
    pub fn add(&mut self, day: Day, workouts: &[Workout]) {
        // Also when there are none: a day off is known.
        self.ahead.limits(day);
        for it in workouts {
            self.ahead.add(it, day);
        }
    }

    /// What was done the day before. A day that hasn't synced may have been a hard one, whatever was seen of
    /// it, and so may one of the plan that nobody can read. Once something was seen, a lift that may be
    /// missing doesn't count.
    fn day_before(&self, day: Day) -> DayBefore {
        let yesterday = day.plus(-1);
        let log = self.ahead.log();
        let seen = log.entry(yesterday);
        let is_open =
            self.unclear.contains(&yesterday) || (yesterday < self.today && log.is_open(yesterday));
        DayBefore {
            has_hard_run: is_open || log.has_hard_run(yesterday),
            has_run: is_open || seen.is_some_and(|it| it.runs > 0),
            has_heavy_legs: is_open || seen.is_some_and(|it| it.has_heavy_legs),
            has_lift: seen.map_or(is_open, |it| it.lifts > 0),
        }
    }

    fn has_trained(&self, day: Day) -> bool {
        let entry = self.ahead.log().entry(day);
        entry.is_some_and(|it| it.is_training && !it.is_only_walk)
    }

    /// Training days in a row up to the day before. One that nobody can read may have been one.
    fn row_before(&self, day: Day) -> i64 {
        let planned = day.since(self.today).max(0);
        let is_training = |ago: &i64| {
            let day = day.plus(-ago);
            self.unclear.contains(&day) || self.has_trained(day)
        };
        let row = (1..=planned).take_while(is_training).count() as i64;
        if row == planned {
            row + self.days_in_row
        } else {
            row
        }
    }

    /// Training days of this week before `day`: the ones that are known, and with those that may have been.
    fn trained_this_week(&self, day: Day) -> (i64, i64) {
        let before = (1..day.weekday()).map(|ago| day.plus(-ago));
        before.fold((0, 0), |(known, most), day| {
            let has_trained = self.has_trained(day);
            (
                known + i64::from(has_trained),
                most + i64::from(has_trained || self.is_unsure(day)),
            )
        })
    }

    /// Nobody knows all that was done on it, or what the plan has for it.
    fn is_unsure(&self, day: Day) -> bool {
        let log = self.ahead.log();
        self.unclear.contains(&day)
            || (day < self.today && (log.is_unknown(day) || log.is_open(day)))
    }

    /// Whether something that isn't known could make it break a rule.
    fn depends_on_unknown(&self, day: Day, workouts: &[Workout], parts: &[Part]) -> bool {
        let has = |is: fn(&Workout) -> bool| workouts.iter().any(is);
        let has_run = has(|it| matches!(it.kind, WorkoutKind::Run(..)));
        let is_after_unsure = self.is_unsure(day.plus(-1)) && (has(is_hard_run) || has(is_lift));
        let (known, most) = self.trained_this_week(day);
        let is_week_unsure = has(is_training)
            && !self.has_trained(day)
            && (known + 1..=most).contains(&self.week.max_train_days);
        let counts_runs = parts.iter().any(|it| {
            let limits = &it.limits;
            limits.runs_per_week.is_some()
                || limits.quality_per_week.is_some()
                || limits.week_step.is_some()
                || limits.rest_day_between_runs
        });
        let has_unknown_km = |day: Day| {
            let entry = self.ahead.log().entry(day);
            entry.is_some_and(|it| it.has_unknown_km)
        };
        let mut last_week = (0..=6).map(|ago| day.plus(-ago));
        let are_runs_unsure = has_run
            && last_week.any(|it| {
                self.unclear.contains(&it)
                    || (counts_runs && (self.is_unsure(it) || has_unknown_km(it)))
            });
        is_after_unsure || is_week_unsure || are_runs_unsure
    }

    // What the plan says

    /// `None` if one of them isn't clear.
    fn all_understood(&self, asked: &[AskedWorkout]) -> Option<Vec<Planned>> {
        asked.iter().map(|it| self.understood(it)).collect()
    }

    fn understood(&self, asked: &AskedWorkout) -> Option<Planned> {
        let is_clear = asked.length.is_none_or(Length::is_clear)
            && asked.steps.iter().all(|block| {
                block.repeats > 0
                    && !block.steps.is_empty()
                    && block.steps.iter().all(|it| it.length.is_clear())
            });
        if !is_clear {
            return None;
        }
        let steps = || asked.steps.iter().flat_map(|it| &it.steps);
        let (kind, length) = match asked.kind {
            AskedKind::Run(RunKind::Race) => return None,
            AskedKind::Run(kind) => {
                let length = self.run_length(kind, asked)?;
                let has_hard_part = steps().any(|it| it.effort.is_hard());
                let kind = if has_hard_part {
                    RunKind::Quality
                } else {
                    kind
                };
                let run = length.km.map(|km| PlannedRun {
                    km,
                    effort: match kind {
                        RunKind::Easy => 3,
                        RunKind::Long => 4,
                        RunKind::Quality | RunKind::Race => 7,
                    },
                    // The app says to skip hills when a limit does.
                    no_hills: true,
                    is_run_walk: false,
                });
                (WorkoutKind::Run(kind, run), length)
            }
            AskedKind::Lift => {
                // What it holds is the app's, and so is what it spares. Until then it counts as heavy on the
                // legs.
                let lift = PlannedLift {
                    is_light: false,
                    avoid: BTreeSet::new(),
                    go_easy: BTreeSet::new(),
                    has_light_legs: false,
                    most_sets: None,
                };
                let minutes = match asked.length {
                    None => None,
                    Some(Length::Seconds(seconds)) => Some(seconds / 60.0),
                    Some(Length::Km(_)) => return None,
                };
                (
                    WorkoutKind::Lift(Some(lift)),
                    RunLength { km: None, minutes },
                )
            }
            AskedKind::Ride | AskedKind::Walk => {
                let kind = if asked.kind == AskedKind::Ride {
                    WorkoutKind::Ride
                } else {
                    WorkoutKind::Walk
                };
                let length = match asked.length? {
                    Length::Seconds(seconds) => RunLength {
                        km: None,
                        minutes: Some(seconds / 60.0),
                    },
                    Length::Km(km) => RunLength {
                        km: Some(km),
                        minutes: None,
                    },
                };
                (kind, length)
            }
        };
        if !matches!(asked.kind, AskedKind::Run(_)) && !asked.steps.is_empty() {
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
        let pace = self.usual_pace;
        let steps = (!asked.steps.is_empty())
            .then(|| self.week.paces.run_length(&asked.steps, pace, self.today));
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

/// What the day before means for a day.
#[derive(Clone, Copy, Debug)]
struct DayBefore {
    has_hard_run: bool,
    has_run: bool,
    has_heavy_legs: bool,
    has_lift: bool,
}

fn is_hard_run(it: &Workout) -> bool {
    matches!(it.kind, WorkoutKind::Run(kind, _) if kind != RunKind::Easy)
}

fn is_lift(it: &Workout) -> bool {
    matches!(it.kind, WorkoutKind::Lift(_))
}

/// It takes one of the training days. A walk never does, however long.
fn is_training(it: &Workout) -> bool {
    !matches!(it.kind, WorkoutKind::Walk | WorkoutKind::Rest)
}

/// More than two, or two of a kind. All runs are one kind.
fn has_too_many(workouts: &[&Workout]) -> bool {
    let is_like = |a: &Workout, b: &Workout| {
        core::mem::discriminant(&a.kind) == core::mem::discriminant(&b.kind)
    };
    match workouts {
        [] | [_] => false,
        [a, b] => is_like(a, b),
        _ => true,
    }
}

fn add_once(list: &mut Vec<Why>, why: Why) {
    if !list.contains(&why) {
        list.push(why);
    }
}
