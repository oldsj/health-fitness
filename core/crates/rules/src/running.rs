//! How far they run: the cap on one run, the usual week, breaks and races.
use alloc::collections::BTreeSet;
use alloc::vec::Vec;

use crate::log::{UnnamedRun, longest};
use crate::pain::RunningBefore;
use crate::sessions::RunKind;
use crate::{Break, Day, DayLog, TrainingConfig, TrainingDay};

/// The first known day has to be this far back before what was run says more than the user's word.
const MONTH: i64 = 29;

/// The user's word.
impl DayLog {
    /// What the user said, while it still counts. An old answer must not come back when the last
    /// days haven't synced.
    pub fn stated_km(&self, day: Day) -> Option<f64> {
        self.stated_longest_km.filter(|_| !self.has_month(day))
    }

    pub(crate) fn has_month(&self, day: Day) -> bool {
        self.from.is_some_and(|from| day.since(from) >= MONTH)
    }

    /// They said they run, and that answer still counts.
    pub(crate) fn says_they_run(&self, day: Day) -> bool {
        self.stated_km(day).is_some_and(|km| km > 0.0)
    }

    /// There aren't 30 days of history that anyone recorded, and the user hasn't said how long their
    /// longest run was.
    pub(crate) fn needs_longest_run(&self, day: Day) -> bool {
        self.stated_longest_km.is_none() && (self.has_empty_start || !self.has_month(day))
    }
}

/// The longest run.
impl DayLog {
    /// The furthest any run but a race may go today. `step` is how far past the longest run it may
    /// go.
    pub(crate) fn run_cap_km(&self, day: Day, step: f64, config: &TrainingConfig) -> f64 {
        let floor = config.run_cap_floor_km;
        let Some(longest) = self.longest_km(day) else {
            return floor;
        };
        // One step a week, not one a day.
        let is_new_longest = longest > self.longest_since(day, 7).unwrap_or(0.0);
        let most = longest * if is_new_longest { 1.0 } else { 1.0 + step };
        most.max(floor)
    }

    /// The longest single run in 30 days, races left out. `None` if none is known.
    pub(crate) fn longest_km(&self, day: Day) -> Option<f64> {
        self.longest_since(day, 0)
    }

    /// The same without the last `ago` days.
    pub(crate) fn longest_since(&self, day: Day, ago: i64) -> Option<f64> {
        let runs = self.window(day, ago..=29).map(|it| it.longest_run_km);
        longest(runs.reduce(f64::max), self.stated_km(day)).filter(|km| *km > 0.0)
    }

    /// The kind that an unnamed run looks like. A long one is clearly longer than the user's usual
    /// run, and not far from the longest, in the 30 days before that week.
    pub(crate) fn looks_like(&self, run: &UnnamedRun, day: Day) -> RunKind {
        let before = day.week_start().plus(-1);
        let runs = self.window(before, 0..=29).map(|it| it.longest_run_km);
        let usual = lower_middle(runs.filter(|km| *km > 0.0).collect()).unwrap_or(0.0);
        if self.is_near_longest(run.km, day) && run.km >= 1.2 * usual {
            RunKind::Long
        } else if run.is_hard == Some(true) {
            RunKind::Quality
        } else {
            RunKind::Easy
        }
    }

    pub(crate) fn is_near_longest(&self, km: f64, day: Day) -> bool {
        let longest = self.longest_km(day.week_start().plus(-1));
        longest.is_some_and(|it| km >= 0.8 * it)
    }

    /// Whether an unnamed run was a long one, only the runs before it show.
    pub(crate) fn has_hard_run(&self, day: Day) -> bool {
        self.entry(day).is_some_and(|it| {
            let is_long = |run| self.looks_like(run, day) == RunKind::Long;
            it.has_hard_run || it.unnamed.iter().any(is_long)
        })
    }
}

/// The middle one, and of two the lower. `None` without any.
fn lower_middle(mut km: Vec<f64>) -> Option<f64> {
    km.sort_by(f64::total_cmp);
    km.get(km.len().checked_sub(1)? / 2).copied()
}

/// The usual week, breaks and what a sore spot keeps of both.
impl DayLog {
    /// The median of the last four 7-day totals, without race days. Uses the weeks that are known.
    /// `None` if none is. With `unknown_is_none` a day that nobody knows counts as one without a run.
    pub(crate) fn base_km(&self, day: Day, unknown_is_none: bool) -> Option<f64> {
        let mut weeks: Vec<f64> = [0, 7, 14, 21]
            .into_iter()
            .filter(|ago| unknown_is_none || self.knows(day, *ago..=ago + 6))
            .map(|ago| self.km_without_races(day.plus(-ago - 6), day.plus(-ago)))
            .collect();
        weeks.sort_by(f64::total_cmp);
        let lower = weeks.get(weeks.len().checked_sub(1)? / 2)?;
        Some((lower + weeks.get(weeks.len() / 2)?) / 2.0)
    }

    /// The average day of those four weeks, times 7. `None` if all of them are known.
    fn known_days_week_km(&self, day: Day) -> Option<f64> {
        let from = self.from?;
        if !self.is_known(day) || self.is_known(day.plus(-27)) {
            return None;
        }
        let days = (day.since(from) + 1) as f64;
        Some(self.km_without_races(day.plus(-27), day) / days * 7.0)
    }

    /// What an issue needs to know about the running before it was opened.
    ///
    /// Of a week that began before the first known day, what is known counts. That is at least what
    /// was run, so a hold at it is at most too low. Without it a sore spot would get no hold at all.
    pub fn running_before(&self, day: Day, config: &TrainingConfig) -> RunningBefore {
        let week = |ago: i64| {
            let is_known = self.is_known(day.plus(-ago));
            is_known.then(|| self.window(day, ago..=ago + 6).collect::<Vec<_>>())
        };
        let (last, before) = (week(0), week(7));
        // Someone who stopped running because it hurt still had an old week.
        let usual_day = self
            .last_break(day, config)
            .and_then(|it| it.last_run)
            .filter(|day| self.base_km(*day, false).is_some())
            .unwrap_or(day);
        let has_run = self.window(day, 0..=89).any(|it| it.runs > 0);
        let both = last.as_ref().zip(before.as_ref());
        let km = |week: &[&TrainingDay]| week.iter().fold(0.0, |km, it| km + it.run_km);
        let days = |week: &Option<Vec<&TrainingDay>>, runs: bool| {
            let count = |it: &&&TrainingDay| if runs { it.runs } else { it.lifts } > 0;
            week.as_ref()
                .map(|week| week.iter().filter(count).count() as i64)
        };
        RunningBefore {
            usual_week_km: self.base_km(usual_day, false),
            known_days_week_km: self.known_days_week_km(usual_day),
            has_run_in_90_days: match has_run {
                true => Some(true),
                false => self.knows(day, 0..=89).then_some(false),
            },
            two_week_average_km: both.map(|(last, before)| (km(last) + km(before)) / 2.0),
            longest_km: both.map(|(last, before)| {
                let runs = last.iter().chain(before).map(|it| it.longest_run_km);
                runs.fold(0.0, f64::max)
            }),
            run_days_last_week: days(&last, true),
            run_days_week_before: days(&before, true),
            lift_days_last_week: days(&last, false),
            lift_days_week_before: days(&before, false),
        }
    }

    /// `None` when there is no break, and in the second week back.
    pub fn run_break(&self, day: Day, config: &TrainingConfig) -> Option<RunBreak> {
        let last = self.last_break(day, config)?;
        let usual_km = last.last_run.and_then(|day| self.base_km(day, false));
        let is_new = config.usual_week(usual_km).is_none() && !self.says_they_run(day);
        Some(RunBreak {
            days_off: last.rule.map(|_| last.days_off),
            is_run_walk: is_new || last.rule.is_some_and(|it| it.is_run_walk),
            max_week_km: last.rule.and_then(|it| config.week_km(it.share, usual_km)),
        })
    }

    /// The break that is still going on or just ended.
    fn last_break(&self, day: Day, config: &TrainingConfig) -> Option<LastBreak> {
        let ran = self.days.iter().filter(|it| it.runs > 0 && it.day <= day);
        let run_days: BTreeSet<Day> = ran.map(|it| it.day).collect();
        // Each run of the first week back, and today as the next one.
        let recent = run_days.iter().copied().filter(|it| day.since(*it) < 7);
        let recent: BTreeSet<Day> = recent.chain([day]).collect();
        recent.into_iter().find_map(|back| {
            let last_run = run_days.range(..back).next_back().copied();
            let days_off = match (last_run, self.from) {
                (Some(run), _) => back.since(run) - 1,
                // Without an earlier run, as many days as anyone knows about.
                (None, Some(from)) => back.since(from),
                (None, None) => 0,
            };
            let rule = config.break_rule(days_off);
            (rule.is_some() || last_run.is_none()).then_some(LastBreak {
                last_run,
                days_off,
                rule,
            })
        })
    }
}

/// Races.
impl DayLog {
    /// The recovery days of a race that still count on `day`. With two, the stricter one.
    pub(crate) fn after_race(&self, day: Day, config: &TrainingConfig) -> Option<AfterRace> {
        let races = self.days.iter().filter_map(|it| {
            let since = day.since(it.day);
            let recovery = config.race_recovery(it.race_km)?;
            let counts = it.race_km > 0.0 && (0..=recovery.easy_until_day).contains(&since);
            counts.then_some(AfterRace {
                days_since: since,
                km: it.race_km,
                is_rest: since <= recovery.rest_days,
                is_only_possible: it.possible_race_km == Some(it.race_km),
            })
        });
        // The first of two that are as strict.
        races.reduce(|a, b| if !a.is_rest && b.is_rest { b } else { a })
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct AfterRace {
    pub days_since: i64,
    pub km: f64,
    /// Rest days. After them, easy only.
    pub is_rest: bool,
    /// Nobody has said whether it was one.
    pub is_only_possible: bool,
}

/// How the user reads distances.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum DistanceUnit {
    #[default]
    Km,
    Miles,
}

impl DistanceUnit {
    /// Down to half a kilometer or a quarter mile, in kilometers. Down, so that rounding never
    /// breaks a cap.
    ///
    /// `is_growing`: on the way to a race, to 0.1 km or 0.1 mile. Half a kilometer is more than a 10%
    /// step for a run under 5 km, so such a run would never get any longer.
    pub fn rounded_down(self, km: f64, is_growing: bool) -> f64 {
        let (unit, parts) = match self {
            DistanceUnit::Km => (1.0, 2.0),
            DistanceUnit::Miles => (1.609344, 4.0),
        };
        let parts = if is_growing { 10.0 } else { parts };
        // The nudge keeps 5 km from becoming 4.5 because it was stored as 4.9999999999.
        let count = (km / unit * parts + 1e-9).max(0.0) as i64;
        count as f64 / parts * unit
    }
}

/// Days without a run that are a break, now or just before the first runs back.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct RunBreak {
    /// At least this many full days without a run. `None` if no earlier run is known.
    pub days_off: Option<i64>,
    pub is_run_walk: bool,
    /// What the first week back may add up to. `None` if there was no usual week before the break, or
    /// nobody knows it. A share of nothing would be a ban, so then the number of runs is limited
    /// instead.
    pub max_week_km: Option<f64>,
}

/// A break, and the last run before it. No `rule` means that nobody knows of an earlier run: there
/// may have been a break.
struct LastBreak {
    last_run: Option<Day>,
    days_off: i64,
    rule: Option<Break>,
}
