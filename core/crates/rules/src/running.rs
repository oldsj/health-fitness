//! How far they run: the usual week, and breaks.
use alloc::collections::BTreeSet;
use alloc::vec::Vec;

use crate::pain::RunningBefore;
use crate::{Break, Day, DayLog, TrainingConfig, TrainingDay};

/// The first known day has to be this far back before what was run says more than the user's word.
const MONTH: i64 = 29;

/// The user's word.
impl DayLog {
    /// What the user said, while it still counts. An old answer must not come back when the last
    /// days haven't synced.
    pub(crate) fn stated_km(&self, day: Day) -> Option<f64> {
        self.stated_longest_km.filter(|_| !self.has_month(day))
    }

    pub(crate) fn has_month(&self, day: Day) -> bool {
        self.from.is_some_and(|from| day.since(from) >= MONTH)
    }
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
        let has_run_lately = self.stated_km(day).is_some_and(|km| km > 0.0);
        let is_new = config.usual_week(usual_km).is_none() && !has_run_lately;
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
