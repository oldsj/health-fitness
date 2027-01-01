use alloc::collections::BTreeSet;
use alloc::string::String;
use alloc::vec::Vec;
use core::ops::RangeInclusive;

use crate::sessions::{Lift, Run, RunKind, Sessions};
use crate::{Day, TrainingConfig};

/// What one day of training came to, as far as the limits look at it.
#[derive(Clone, PartialEq, Debug)]
pub struct TrainingDay {
    pub day: Day,
    /// All running, races included.
    pub run_km: f64,
    /// The longest run that wasn't a race.
    pub longest_run_km: f64,
    pub race_km: f64,
    /// The run in `race_km` may have been a race, and nobody has said. `None` when there is none.
    pub possible_race_km: Option<f64>,
    pub runs: i64,
    /// One of the runs has no distance, so `run_km` isn't all of it.
    pub has_unknown_km: bool,
    pub lifts: i64,
    /// A run or a lift, a planned ride, a long or harder ride or walk, or another workout that wasn't
    /// short and easy. Not a short run that nobody planned.
    pub is_training: bool,
    /// All that `is_training` is from is another sport or a walk, so it isn't the easy day that has to
    /// come after being sick.
    pub is_only_other: bool,
    /// All that `is_training` is from is a walk that the user didn't rate hard.
    pub is_only_walk: bool,
    /// A hard run, or a ride, a walk or another workout as hard as one.
    pub has_hard_run: bool,
    /// All that `has_hard_run` is from is another sport that nobody rated.
    pub is_hard_guess: bool,
    pub has_heavy_legs: bool,
    pub quality_runs: i64,
    /// The runs of a kind that nobody knows.
    pub unnamed: Vec<UnnamedRun>,
    /// Of the runs that say something about the usual pace: no races, no quality runs, and none
    /// without a distance.
    pub steady_km: f64,
    pub steady_minutes: f64,
    /// Of all that was done, but for walks that are no training: effort × minutes. `None` if nobody
    /// knows.
    pub load: Option<f64>,
    /// What is known of `load` when some of it isn't.
    pub least_load: Option<f64>,
    /// The IDs of what is in here, so nothing is added twice.
    pub sessions: BTreeSet<String>,
}

/// A run that matched no plan, and that nobody gave a kind.
#[derive(Clone, PartialEq, Debug)]
pub struct UnnamedRun {
    pub km: f64,
    /// `None` when nobody knows the effort.
    pub is_hard: Option<bool>,
}

impl TrainingDay {
    pub fn new(day: Day) -> TrainingDay {
        TrainingDay {
            day,
            run_km: 0.0,
            longest_run_km: 0.0,
            race_km: 0.0,
            possible_race_km: None,
            runs: 0,
            has_unknown_km: false,
            lifts: 0,
            is_training: false,
            is_only_other: false,
            is_only_walk: false,
            has_hard_run: false,
            is_hard_guess: false,
            has_heavy_legs: false,
            quality_runs: 0,
            unnamed: Vec::new(),
            steady_km: 0.0,
            steady_minutes: 0.0,
            load: Some(0.0),
            least_load: None,
            sessions: BTreeSet::new(),
        }
    }

    /// Adds what else was done on the same day.
    fn add(&mut self, other: TrainingDay) {
        self.run_km += other.run_km;
        self.longest_run_km = self.longest_run_km.max(other.longest_run_km);
        self.race_km = self.race_km.max(other.race_km);
        self.possible_race_km = longest(self.possible_race_km, other.possible_race_km);
        self.runs += other.runs;
        self.has_unknown_km |= other.has_unknown_km;
        self.lifts += other.lifts;
        // Only if everything that made it one is.
        self.is_only_other = (self.is_training || other.is_training)
            && (!self.is_training || self.is_only_other)
            && (!other.is_training || other.is_only_other);
        self.is_only_walk = (self.is_training || other.is_training)
            && (!self.is_training || self.is_only_walk)
            && (!other.is_training || other.is_only_walk);
        self.is_training |= other.is_training;
        self.is_hard_guess = (self.has_hard_run || other.has_hard_run)
            && (!self.has_hard_run || self.is_hard_guess)
            && (!other.has_hard_run || other.is_hard_guess);
        self.has_hard_run |= other.has_hard_run;
        self.has_heavy_legs |= other.has_heavy_legs;
        self.quality_runs += other.quality_runs;
        self.steady_km += other.steady_km;
        self.steady_minutes += other.steady_minutes;
        let least = self.known_load() + other.known_load();
        self.load = self.load.zip(other.load).map(|(a, b)| a + b);
        self.least_load = self.load.is_none().then_some(least);
        self.unnamed.extend(other.unnamed);
        self.sessions.extend(other.sessions);
    }

    pub(crate) fn known_load(&self) -> f64 {
        self.load.or(self.least_load).unwrap_or(0.0)
    }
}

/// The longer of two distances. `None` is an unknown one.
pub(crate) fn longest(a: Option<f64>, b: Option<f64>) -> Option<f64> {
    a.into_iter().chain(b).reduce(f64::max)
}

/// The user's training by day, and which days are known at all.
///
/// A day from `from` to `through` with no entry was a day off. A day outside them is unknown, which
/// is never the same as a day off. An entry there is what was seen of it, and there can be more.
#[derive(Clone, PartialEq, Debug)]
pub struct DayLog {
    /// Oldest first, at most one for each day. Only days with something in them.
    pub days: Vec<TrainingDay>,
    /// `None` when no history could be read.
    pub from: Option<Day>,
    pub through: Day,
    /// What the user said their longest run of the past month was. 0 is "I haven't run". Used only
    /// until there are 30 days of history.
    pub stated_longest_km: Option<f64>,
    /// How many work sets a lift of theirs usually has. It stands in for one without known sets.
    pub usual_lift_sets: Option<i64>,
    /// The first workout is less than 30 days back, and the days before it are empty only by the
    /// user's word. So how far they ran this month is still a question.
    pub has_empty_start: bool,
    /// The first and last day between the last sync and a plan that went past them.
    pub gap: Option<(Day, Day)>,
}

/// Making it.
impl DayLog {
    /// Everything that was done from `from` to `through`.
    pub fn new(
        sessions: &Sessions,
        from: Option<Day>,
        through: Day,
        stated_longest_km: Option<f64>,
        config: &TrainingConfig,
    ) -> DayLog {
        let mut log = DayLog {
            days: Vec::new(),
            from,
            through,
            stated_longest_km,
            usual_lift_sets: Lift::usual_sets(&sessions.lifts),
            has_empty_start: false,
            gap: None,
        };
        log.add(sessions, config);
        log
    }

    /// Adds sessions. One whose ID is already in here is skipped, so adding it again changes
    /// nothing. To correct a session, or to join a part to a run that is in here, make a new log.
    pub fn add(&mut self, sessions: &Sessions, config: &TrainingConfig) {
        let known = self.days.iter().flat_map(|it| it.sessions.iter().cloned());
        let mut seen: BTreeSet<String> = known.collect();
        let runs = sessions.runs.iter().filter(|it| !seen.contains(&it.id));
        let runs: Vec<Run> = runs.map(Run::as_possible).collect();
        let joined = Run::joined(&runs, config);
        // Before any of them is in here.
        let possible_races = self.possible_races(&joined, config);
        let mut is_new = |id: &String| seen.insert(id.clone());
        let entry = |id: &String, day: Day| TrainingDay {
            sessions: BTreeSet::from([id.clone()]),
            ..TrainingDay::new(day)
        };

        // Before runs are joined, or the distance of one part would stand for all of it.
        for run in &runs {
            self.add_day(TrainingDay {
                has_unknown_km: run.km <= 0.0,
                ..entry(&run.id, run.day)
            });
        }
        // Whether one of its parts has a kind. The whole run may have none.
        let has_planned_part = |run: &Run| {
            let starts = |it: &Run, part: &Run| (it.start, &it.id) <= (part.start, &part.id);
            runs.iter().filter(|it| it.kind.is_some()).any(|part| {
                let whole = joined.iter().rev().find(|it| starts(it, part));
                whole.is_some_and(|it| it.id == run.id)
            })
        };
        for run in &joined {
            let may_be_race = possible_races.contains(&run.id);
            let is_short = run.is_short(config) && !may_be_race && !has_planned_part(run);
            self.add_day(TrainingDay {
                is_training: !is_short,
                ..run_day(run, may_be_race, config)
            });
        }
        for lift in &sessions.lifts {
            if lift.counts(config) && is_new(&lift.id) {
                self.add_day(TrainingDay {
                    lifts: 1,
                    load: Some(lift.load(config, self.usual_lift_sets)),
                    is_training: true,
                    has_heavy_legs: lift.is_heavy_on_legs(config),
                    ..entry(&lift.id, lift.day)
                });
            }
        }
        for ride in &sessions.rides {
            if is_new(&ride.id) {
                self.add_day(TrainingDay {
                    is_training: ride.is_training(config),
                    has_hard_run: ride.is_hard(config),
                    load: Some(ride.load(config)),
                    ..entry(&ride.id, ride.day)
                });
            }
        }
        for walk in &sessions.walks {
            if walk.counts(config) && is_new(&walk.id) {
                let is_training = walk.is_training(config);
                let has_hard_run = walk.is_hard(config);
                self.add_day(TrainingDay {
                    is_training,
                    is_only_other: is_training,
                    is_only_walk: is_training && !has_hard_run,
                    has_hard_run,
                    load: Some(walk.load(config)),
                    ..entry(&walk.id, walk.day)
                });
            }
        }
        for other in &sessions.others {
            if other.counts(config) && is_new(&other.id) {
                let is_training = other.is_training(config);
                let has_hard_run = other.is_hard(config);
                self.add_day(TrainingDay {
                    load: Some(other.load(config)),
                    is_training,
                    is_only_other: is_training,
                    has_hard_run,
                    is_hard_guess: has_hard_run && other.effort.is_none(),
                    ..entry(&other.id, other.day)
                });
            }
        }
    }

    pub(crate) fn add_day(&mut self, new: TrainingDay) {
        let at = self.days.partition_point(|it| it.day < new.day);
        match self.days.get_mut(at) {
            Some(known) if known.day == new.day => known.add(new),
            _ => self.days.insert(at, new),
        }
    }

    /// The IDs of the runs that are far longer than any other in the 30 days around them, if nobody
    /// has said whether they were a race. The longest first, because one can hide the next. Also
    /// those that are too old to ask about: one of last month would hide the race of this one.
    fn possible_races(&self, runs: &[Run], config: &TrainingConfig) -> BTreeSet<String> {
        let is_open = |it: &&Run| it.is_race_open() && it.km >= config.race_asks_from_km;
        let mut open: Vec<&Run> = runs.iter().filter(is_open).collect();
        open.sort_by(|a, b| b.km.total_cmp(&a.km).then_with(|| b.id.cmp(&a.id)));
        let stated = self.stated_km(self.through).unwrap_or(0.0);
        let mut found = BTreeSet::new();
        for run in open {
            let is_near = |day: Day| day.since(run.day).abs() <= 30;
            let others = runs.iter().filter(|it| {
                it.id != run.id
                    && it.kind != Some(RunKind::Race)
                    && !found.contains(&it.id)
                    && is_near(it.day)
            });
            let known = self.days.iter().filter(|it| is_near(it.day));
            let next = others
                .map(|it| it.km)
                .chain(known.map(|it| it.longest_run_km))
                .fold(stated, f64::max);
            if run.km > config.race_asks_above * next {
                found.insert(run.id.clone());
            }
        }
        found
    }

    /// Without what was done on one day.
    pub(crate) fn without(&self, day: Day) -> DayLog {
        let mut log = self.clone();
        log.days.retain(|it| it.day != day);
        log
    }

    /// Leaves out what is older, so that it makes no difference how old the log is.
    pub fn forget_before(&mut self, day: Day) {
        self.from = self.from.map(|from| from.max(day));
        self.days.retain(|it| it.day >= day);
    }
}

/// What a whole run adds to its day, but for whether that makes it a training day. Until the user says
/// otherwise, one that may have been a race stands for one in everything that follows from how far they
/// run.
fn run_day(run: &Run, may_be_race: bool, config: &TrainingConfig) -> TrainingDay {
    let is_race = run.kind == Some(RunKind::Race) || may_be_race;
    let is_hard = run.is_rated_hard(config);
    let unnamed = UnnamedRun {
        km: run.km,
        is_hard,
    };
    // Minutes without a distance say nothing about the pace.
    let is_steady = run.km > 0.0
        && !is_race
        && run.kind != Some(RunKind::Quality)
        && (run.kind.is_some() || is_hard != Some(true));
    TrainingDay {
        run_km: run.km,
        longest_run_km: if is_race { 0.0 } else { run.km },
        race_km: if is_race { run.km } else { 0.0 },
        possible_race_km: may_be_race.then_some(run.km),
        runs: 1,
        load: Some(run.load(config)),
        has_hard_run: run.is_hard(config) || may_be_race,
        quality_runs: i64::from(run.kind == Some(RunKind::Quality)),
        unnamed: run.kind.is_none().then_some(unnamed).into_iter().collect(),
        steady_km: if is_steady { run.km } else { 0.0 },
        steady_minutes: if is_steady { run.minutes } else { 0.0 },
        ..TrainingDay::new(run.day)
    }
}

/// What is in it.
impl DayLog {
    pub(crate) fn entry(&self, day: Day) -> Option<&TrainingDay> {
        self.days.iter().find(|it| it.day == day)
    }

    pub(crate) fn between(&self, first: Day, last: Day) -> impl Iterator<Item = &TrainingDay> {
        self.days
            .iter()
            .filter(move |it| first <= it.day && it.day <= last)
    }

    /// The days that are so many days before `day`, for example 0 to 6 for a week.
    pub(crate) fn window(
        &self,
        day: Day,
        ago: RangeInclusive<i64>,
    ) -> impl Iterator<Item = &TrainingDay> {
        self.days
            .iter()
            .filter(move |it| ago.contains(&day.since(it.day)))
    }

    pub(crate) fn is_known(&self, day: Day) -> bool {
        self.from
            .is_some_and(|from| from <= day && day <= self.through)
    }

    /// A day after the last sync. One device may have seen something on it, but not all there was.
    pub(crate) fn is_open(&self, day: Day) -> bool {
        self.from.is_some_and(|from| from <= day)
            && (day > self.through
                || self
                    .gap
                    .is_some_and(|(first, last)| first <= day && day <= last))
    }

    /// Nothing was seen on it, and nobody knows that there was nothing.
    pub(crate) fn is_unknown(&self, day: Day) -> bool {
        self.entry(day).is_none() && (!self.is_known(day) || self.is_open(day))
    }

    /// Running in the 7 days up to and including `day`. `None` if one of them is unknown.
    pub(crate) fn week_km(&self, day: Day) -> Option<f64> {
        let week = self.between(day.plus(-6), day);
        self.knows_week(day)
            .then(|| week.fold(0.0, |km, it| km + it.run_km))
    }

    /// The same without the days that had a race.
    pub(crate) fn week_km_without_races(&self, day: Day) -> Option<f64> {
        self.knows_week(day)
            .then(|| self.km_without_races(day.plus(-6), day))
    }

    fn knows_week(&self, day: Day) -> bool {
        self.knows(day, 0..=6)
    }

    /// Whether the days that are so many days before `day` are known, from the first to the last.
    pub(crate) fn knows(&self, day: Day, ago: RangeInclusive<i64>) -> bool {
        self.is_known(day.plus(-ago.end())) && self.is_known(day.plus(-ago.start()))
    }

    /// Running on the days that are known, at least, without the days that had a race.
    pub(crate) fn km_without_races(&self, first: Day, last: Day) -> f64 {
        let days = self.between(first, last).filter(|it| it.race_km == 0.0);
        days.fold(0.0, |km, it| km + it.run_km)
    }

    /// What a cap on 7 days leaves for `day`. An unknown day counts as an even share of it, and an
    /// open day before `day` as at least that. If no history can be read at all, only the runs that
    /// are in here count: with a share for each unknown day nobody would run again.
    ///
    /// The cap began on `first`, if that is known. Running before it was allowed, so it isn't held
    /// against the user.
    pub(crate) fn km_left(&self, day: Day, week_km: f64, first: Option<Day>) -> f64 {
        let back = first.map_or(6, |first| day.since(first).clamp(0, 6));
        let unknown = match self.from {
            None => 0,
            Some(_) => (0..=back)
                .filter(|ago| self.is_unknown(day.plus(-ago)))
                .count(),
        };
        let done = self
            .window(day, 0..=back)
            .fold(0.0, |km, it| km + it.run_km);
        let open = self
            .window(day, 0..=back)
            .filter(|it| it.day < day && self.is_open(it.day));
        let unseen = open.fold(0.0, |km, it| km + (week_km / 7.0 - it.run_km).max(0.0));
        (week_km - done - unknown as f64 * week_km / 7.0 - unseen).max(0.0)
    }

    /// Runs on `day` and in the 6 days before it. A day that hasn't synced may have had one.
    pub(crate) fn runs_in_week(&self, day: Day) -> i64 {
        self.count_in_week(day, |it| it.runs)
    }

    /// The same for quality runs, with the unnamed ones that may have been one.
    pub(crate) fn quality_in_week(&self, day: Day) -> i64 {
        self.count_in_week(day, |it| {
            let unnamed = it.unnamed.iter();
            it.quality_runs + unnamed.filter(|run| run.is_hard != Some(false)).count() as i64
        })
    }

    /// An open day before `day` counts as at least one, whatever was seen on it. `day` itself isn't over, so
    /// only what was seen counts, and so it is before anything is known.
    fn count_in_week(&self, day: Day, count: impl Fn(&TrainingDay) -> i64) -> i64 {
        let days = (0..=6).map(|ago| day.plus(-ago));
        days.map(|it| {
            let seen = self.entry(it).map_or(0, &count);
            let may_have_more = it < day && self.is_open(it);
            seen.max(i64::from(may_have_more))
        })
        .sum()
    }

    /// The longest run of that day, races left out. `None` if there was none, or nobody knows.
    pub(crate) fn longest_run_km(&self, day: Day) -> Option<f64> {
        self.entry(day)
            .map(|it| it.longest_run_km)
            .filter(|km| *km > 0.0)
    }

    /// All that was run on that day, races too. `None` if one of the runs has no distance: unknown is
    /// not zero.
    pub(crate) fn all_km(&self, day: Day) -> Option<f64> {
        match self.entry(day) {
            None => Some(0.0),
            Some(it) if it.has_unknown_km || (it.runs > 0 && it.run_km == 0.0) => None,
            Some(it) => Some(it.run_km),
        }
    }

    /// What was run on that day leaves this much of a limit. Nothing if nobody knows how far it was.
    pub(crate) fn left(&self, limit_km: f64, day: Day) -> f64 {
        self.all_km(day).map_or(0.0, |km| (limit_km - km).max(0.0))
    }

    pub(crate) fn has_run(&self, first: Day, last: Day) -> bool {
        self.between(first, last).any(|it| it.runs > 0)
    }

    /// Whether there was a run on that day, or may have been one. `if_unknown` is the answer for a
    /// day outside all that is known.
    pub(crate) fn may_have_run(&self, day: Day, if_unknown: bool) -> bool {
        match self.entry(day) {
            Some(it) => it.runs > 0 || self.is_open(day),
            None => self.is_unknown(day) && if_unknown,
        }
    }

    /// The latest run before `day` that felt fine, or a shorter one since then that didn't, or that
    /// nobody said anything about. Races are left out. Without a fine one it is `floor` at most.
    pub(crate) fn last_fine_km(&self, day: Day, floor: f64, is_fine: impl Fn(Day) -> bool) -> f64 {
        let mut shortest = f64::INFINITY;
        for it in self.days.iter().rev() {
            if it.day < day && it.longest_run_km > 0.0 {
                shortest = shortest.min(it.longest_run_km);
                if is_fine(it.day) {
                    return shortest;
                }
            }
        }
        shortest.min(floor)
    }

    /// The most in 7 days since the last break, from the second week back on. Without the last 7
    /// days, so it can grow by one step a week and not by one a day. `None` without a break in what
    /// is known, and in the first week back, which has its own limit.
    pub(crate) fn most_km_since_break(&self, day: Day, config: &TrainingConfig) -> Option<f64> {
        let runs = self
            .days
            .iter()
            .filter(|it| it.runs > 0 && it.day <= day)
            .map(|it| it.day);
        let next = runs.clone().skip(1);
        let back = runs
            .zip(next)
            .filter(|(before, run)| config.break_rule(run.since(*before) - 1).is_some())
            .last()
            .map(|(_, run)| run)?;
        let weeks = day.since(back) - 7;
        if weeks < 0 {
            return None;
        }
        let ends = core::iter::once(6)
            .chain(0..=weeks)
            .map(|days| back.plus(days));
        Some(ends.fold(0.0, |most, end| {
            self.km_without_races(end.plus(-6), end).max(most)
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::{DayLog, TrainingDay};
    use crate::{Day, Limits, RunKinds, Sessions, TrainingConfig};

    /// Unknown is not zero.
    #[test]
    fn a_day_that_has_not_synced_may_have_had_a_run() {
        let monday = Day::parse("2026-03-02").unwrap();
        let saturday = monday.plus(5);
        let allows = |through: Day, most: i64| {
            let from = Some(monday.plus(-60));
            let config = TrainingConfig::default();
            let mut log = DayLog::new(&Sessions::default(), from, through, None, &config);
            log.days = [0, 2]
                .map(|days| TrainingDay {
                    runs: 1,
                    ..TrainingDay::new(monday.plus(days))
                })
                .to_vec();
            let mut limits = Limits {
                runs_per_week: Some(most),
                ..Limits::default()
            };
            limits.space_runs(saturday, &log);
            !limits.blocked_runs.has(RunKinds::TRAINING)
        };
        assert!(allows(monday.plus(4), 3), "only today isn't over");
        assert!(!allows(monday.plus(3), 3), "Friday may have had the third");
        assert!(allows(monday.plus(3), 4));
    }
}
