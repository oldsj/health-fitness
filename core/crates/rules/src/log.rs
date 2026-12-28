use crate::{Day, TrainingConfig};
use alloc::vec::Vec;

/// What one day of training came to, as far as the pain rules look at it.
#[derive(Clone, PartialEq, Debug)]
pub struct TrainingDay {
    pub day: Day,
    /// All running, races included.
    pub run_km: f64,
    /// The longest run that wasn't a race.
    pub longest_run_km: f64,
    pub race_km: f64,
    pub runs: i64,
    /// One of the runs has no distance, so `run_km` isn't all of it.
    pub has_unknown_km: bool,
    pub quality_runs: i64,
    /// The runs of a kind that nobody knows.
    pub unnamed: Vec<UnnamedRun>,
}

/// A run that matched no plan, and that nobody gave a kind.
#[derive(Clone, PartialEq, Debug)]
pub struct UnnamedRun {
    /// `None` when nobody knows the effort.
    pub is_hard: Option<bool>,
}

/// The user's training by day, and which days are known at all.
///
/// A day from `from` to `through` with no entry was a day off. A day outside them is unknown, which
/// is never the same as a day off. An entry there is what was seen of it, and there can be more.
///
/// Swift makes it out of the single workouts: it joins the parts of a run, and finds what may have
/// been a race. That part isn't here yet.
#[derive(Clone, PartialEq, Debug)]
pub struct DayLog {
    /// Oldest first, at most one for each day. Only days with something in them.
    pub days: Vec<TrainingDay>,
    /// `None` when no history could be read.
    pub from: Option<Day>,
    pub through: Day,
    /// The first and last day between the last sync and a plan that went past them.
    pub gap: Option<(Day, Day)>,
}

impl DayLog {
    fn entry(&self, day: Day) -> Option<&TrainingDay> {
        self.days.iter().find(|it| it.day == day)
    }

    fn between(&self, first: Day, last: Day) -> impl Iterator<Item = &TrainingDay> {
        self.days
            .iter()
            .filter(move |it| first <= it.day && it.day <= last)
    }

    /// `day` and the days before it, up to `back` of them.
    fn window(&self, day: Day, back: i64) -> impl Iterator<Item = &TrainingDay> {
        self.days
            .iter()
            .filter(move |it| (0..=back).contains(&day.since(it.day)))
    }

    fn is_known(&self, day: Day) -> bool {
        self.from
            .is_some_and(|from| from <= day && day <= self.through)
    }

    /// A day after the last sync. One device may have seen something on it, but not all there was.
    fn is_open(&self, day: Day) -> bool {
        self.from.is_some_and(|from| from <= day)
            && (day > self.through
                || self
                    .gap
                    .is_some_and(|(first, last)| first <= day && day <= last))
    }

    /// Nothing was seen on it, and nobody knows that there was nothing.
    fn is_unknown(&self, day: Day) -> bool {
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
        self.is_known(day.plus(-6)) && self.is_known(day)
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
    /// The cap began on `first`. Running before it was allowed, so it isn't held against the user.
    pub(crate) fn km_left(&self, day: Day, week_km: f64, first: Day) -> f64 {
        let back = day.since(first).clamp(0, 6);
        let unknown = match self.from {
            None => 0,
            Some(_) => (0..=back)
                .filter(|ago| self.is_unknown(day.plus(-ago)))
                .count(),
        };
        let done = self.window(day, back).fold(0.0, |km, it| km + it.run_km);
        let open = self
            .window(day, back)
            .filter(|it| it.day < day && self.is_open(it.day));
        let unseen = open.fold(0.0, |km, it| km + (week_km / 7.0 - it.run_km).max(0.0));
        (week_km - done - unknown as f64 * week_km / 7.0 - unseen).max(0.0)
    }

    /// Runs on `day` and in the 6 days before it.
    pub(crate) fn runs_in_week(&self, day: Day) -> i64 {
        self.window(day, 6).map(|it| it.runs).sum()
    }

    /// The same for quality runs, with the unnamed ones that may have been one.
    pub(crate) fn quality_in_week(&self, day: Day) -> i64 {
        let maybe = |it: &TrainingDay| {
            it.unnamed
                .iter()
                .filter(|run| run.is_hard != Some(false))
                .count() as i64
        };
        self.window(day, 6)
            .map(|it| it.quality_runs + maybe(it))
            .sum()
    }

    /// The longest run of that day, races left out. `None` if there was none, or nobody knows.
    pub(crate) fn longest_run_km(&self, day: Day) -> Option<f64> {
        self.entry(day)
            .map(|it| it.longest_run_km)
            .filter(|km| *km > 0.0)
    }

    /// What was run on that day, races too, leaves this much of a limit. Nothing if one of the runs
    /// has no distance: unknown is not zero.
    pub(crate) fn left(&self, limit_km: f64, day: Day) -> f64 {
        match self.entry(day) {
            None => limit_km.max(0.0),
            Some(it) if it.has_unknown_km || (it.runs > 0 && it.run_km == 0.0) => 0.0,
            Some(it) => (limit_km - it.run_km).max(0.0),
        }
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
            .filter(|(before, run)| config.is_break(run.since(*before) - 1))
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
