//! Someone who is new to running or lifting: which week of the run-walk start they are in, and what comes
//! later.
use alloc::collections::BTreeSet;
use alloc::vec::Vec;

use crate::pain::{PainRecord, PainState, PainStatus};
use crate::{Config, Day, DayLog};

/// After more days than this without a run, running is new again.
const NEW_AFTER_DAYS: i64 = 28;

fn is_long_gap(from: Day, to: Day) -> bool {
    to.since(from) > NEW_AFTER_DAYS
}

impl DayLog {
    /// Which week of the run-walk start `day` is in, from 1. `None` once it is over, and for someone
    /// who already ran before.
    ///
    /// A week counts when it had 2 runs, or the only one that the user wants in it, and none went
    /// over a sore spot's limit. With a sore spot each week is done twice. 28 days without a run start
    /// it again.
    pub(crate) fn run_walk_start(
        &self,
        day: Day,
        pain: &[PainRecord],
        statuses: &[PainStatus],
        config: &Config,
    ) -> Option<i64> {
        let first = self.new_runner(day, config)?;
        let hurt = pain
            .iter()
            .zip(statuses)
            .filter(|(_, it)| it.state != PainState::Resolved && it.area.affects_running());
        let opened: Vec<Day> = hurt.clone().map(|(record, _)| record.opened_on()).collect();
        let over_limit: BTreeSet<Day> = hurt
            .flat_map(|(record, status)| record.days_over(status.max_pain))
            .collect();
        let weeks = first.map_or(0, |first| {
            self.weeks_done(
                first,
                day,
                config.plan.runs_to_count(),
                &opened,
                &over_limit,
            )
        });
        (weeks < config.plan.run_walk_weeks).then_some(weeks + 1)
    }

    /// Hard runs are due when enough of the last 6 weeks had 2 or more runs.
    pub(crate) fn is_quality_due(&self, day: Day, config: &Config) -> bool {
        let weeks = (1..=6).filter(|back| {
            let monday = day.week_start().plus(-7 * back);
            let runs = self.between(monday, monday.plus(6)).map(|it| it.runs);
            runs.sum::<i64>() >= 2
        });
        weeks.count() as i64 >= config.plan.quality_due_weeks
    }

    /// Lifts are light until there were 2 in the last 28 days.
    pub(crate) fn is_lift_new(&self, day: Day, config: &Config) -> bool {
        let lifts = self.window(day, 1..=28).map(|it| it.lifts);
        lifts.sum::<i64>() < config.plan.lifts_before_normal
    }

    /// Someone whose running started in the time that is known, with the first run if there was one.
    /// `None` for anyone who ran before, or who told us how far they run.
    fn new_runner(&self, day: Day, config: &Config) -> Option<Option<Day>> {
        // Nor is someone who runs more than the start would have them run.
        let training = &config.training;
        // "I haven't run": then the days before the known ones had no run, and the first one is new.
        let had_not_run = self.stated_longest_km == Some(0.0);
        let base = self.base_km(day, had_not_run).unwrap_or(0.0);
        if self.says_they_run(day) || base >= training.start_week_km() {
            return None;
        }
        let ran = self.days.iter().filter(|it| it.runs > 0 && it.day <= day);
        // The first run since the last long gap, and the last one before it.
        let (mut first, mut before) = (None, None);
        for run in ran.map(|it| it.day) {
            if before.is_none_or(|last| is_long_gap(last, run)) {
                first = Some((run, before));
            }
            before = Some(run);
        }
        let (first, before) = match (first, before) {
            (Some((first, before)), Some(last)) if !is_long_gap(last, day) => (Some(first), before),
            (_, last) => (None, last),
        };
        if let Some(before) = before {
            // Someone with an old week comes back to that. The rule for a break has the limits.
            if training.usual_week(self.base_km(before, false)).is_some() {
                return None;
            }
        } else if let (false, Some(first), Some(from)) = (had_not_run, first, self.from)
            && !is_long_gap(from.plus(-1), first)
        {
            // Running from the start of what is known. Whether it is new, nobody knows.
            return None;
        }
        Some(first)
    }

    /// Weeks that count since `first`, before the one that `day` is in.
    fn weeks_done(
        &self,
        first: Day,
        day: Day,
        runs: i64,
        opened: &[Day],
        over_limit: &BTreeSet<Day>,
    ) -> i64 {
        let start = first.week_start();
        let weeks = day.week_start().since(start) / 7;
        let halves = (0..weeks).map(|week| {
            let monday = start.plus(7 * week);
            let sunday = monday.plus(6);
            let since = monday.max(first);
            let done: i64 = self.between(since, sunday).map(|it| it.runs).sum();
            if done < runs || over_limit.range(since..=sunday).next().is_some() {
                0
            } else if opened.iter().any(|it| *it <= sunday) {
                1
            } else {
                2
            }
        });
        halves.sum::<i64>() / 2
    }
}
