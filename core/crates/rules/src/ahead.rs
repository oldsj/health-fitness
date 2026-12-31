//! The days after today, one after the other, each as if the ones before it had been done as planned.
use alloc::vec::Vec;

use crate::daily::{DailyInput, DailyRules};
use crate::pain::PainState;
use crate::wellbeing::easy_days_after;
use crate::{Config, Day, DayLog, Limits, TrainingConfig, Workout};

/// What a plan for the days after today has to hold to, as long as nothing changes.
///
/// Go from day to day: ask for the limits of one, then add what it holds. A day that nothing was added
/// to counts as a day off.
#[derive(Clone, Debug)]
pub struct DaysAhead {
    today: Day,
    /// What today allows. That has rules of its own.
    now: Limits,
    /// Everything that was done, and what was planned so far.
    log: DayLog,
    later: Limits,
    /// How far past the longest run a run may go.
    run_step: f64,
    week_caps: Vec<WeekCap>,
    /// How many easy days come first after being ill, and from which day on.
    easy_days: Option<(i64, Day)>,
    /// How far the first run may go then.
    first_run_km: Option<f64>,
    race_day: Option<Day>,
    config: TrainingConfig,
}

/// A cap on 7 days, and the day it began, if running before it doesn't count.
#[derive(Clone, Copy, Debug)]
struct WeekCap {
    km: f64,
    from: Option<Day>,
}

impl DaysAhead {
    /// `rules` is what came out of `input`.
    pub fn new(rules: &DailyRules, input: &DailyInput, config: &Config) -> DaysAhead {
        let (today, log, training) = (rules.day, &input.log, &config.training);

        let open = rules
            .pain
            .iter()
            .filter(|it| it.state != PainState::Resolved);
        let mut week_caps: Vec<WeekCap> = open
            .filter_map(|it| {
                let from = Some(it.week_cap_from);
                it.later_limits.max_week_km.map(|km| WeekCap { km, from })
            })
            .collect();
        if let Some(km) = rules.start.max_week_km {
            // Before anything is known there is nothing to count.
            let has_old_week = log
                .run_break(today, training)
                .is_some_and(|it| it.max_week_km.is_some());
            let from = log.from.filter(|_| !has_old_week);
            week_caps.push(WeekCap { km, from });
        }

        let wellbeing = &rules.wellbeing;
        let easy_days = if wellbeing.is_ill {
            // Today isn't one of them yet.
            Some((easy_days_after(wellbeing.days_ill), today.plus(1)))
        } else {
            wellbeing
                .needs_easy_day()
                .then_some((wellbeing.easy_days_left, today))
        };
        let usual_step = if input.risk_accepted {
            training.run_step_risk_accepted
        } else {
            training.run_step
        };
        DaysAhead {
            today,
            now: rules.limits.clone(),
            log: log.clone(),
            later: rules.later.clone(),
            run_step: rules.later.run_step.unwrap_or(usual_step),
            week_caps,
            easy_days,
            first_run_km: rules.first_run_km,
            race_day: input.days_to_race.map(|days| today.plus(days)),
            config: training.clone(),
        }
    }

    /// What `day` may hold at most, after what was added so far. For today, and a day that is over, it
    /// is what today allows.
    ///
    /// **`Limits::allows` alone isn't enough for a later day.** How many runs and quality runs 7 days may
    /// have, a day between runs, and a share of the week or of the plan are in here as numbers, but
    /// nothing here counts them. In Swift `WeekLayout` and `RunLengths` do.
    pub fn limits(&mut self, day: Day) -> Limits {
        if day <= self.today {
            return self.now.clone();
        }
        self.log.plan(self.today, day);
        let (log, config) = (&self.log, &self.config);
        let mut limits = self.later.clone();
        limits.at_most_km(log.run_cap_km(day, self.run_step, config));
        for cap in &self.week_caps {
            limits.at_most_km(log.km_left(day, cap.km, cap.from));
        }
        if let Some((count, from)) = self.easy_days
            && log.easy_days(from, day) < count
        {
            limits.tighten(&Limits::easy());
        }
        if let Some(km) = self.first_run_km
            && !log.has_run(self.today, day.plus(-1))
        {
            limits.at_most_km(km);
        }
        if let Some(after) = log.after_race(day, config) {
            let after = if after.is_rest {
                Limits::rest()
            } else {
                Limits::easy()
            };
            limits.tighten(&after);
        }
        if let Some(week) = self
            .race_day
            .and_then(|it| Limits::race_week(it.since(day)))
        {
            limits.tighten(&week);
        }
        limits
    }

    /// Counts a workout as done as planned, for the days after it. Not on a day that is over: what was
    /// done then is in the log.
    pub fn add(&mut self, workout: &Workout, day: Day) {
        if day < self.today {
            return;
        }
        self.log.plan(self.today, day);
        self.log.add_planned(workout, day, &self.config);
    }

    /// Everything done and planned so far.
    pub fn log(&self) -> &DayLog {
        &self.log
    }
}
