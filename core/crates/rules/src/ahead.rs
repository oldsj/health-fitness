//! The days after today, one after the other, each as if the ones before it had been done as planned.
use alloc::vec::Vec;

use crate::daily::{DailyInput, DailyRules, RuleId, easy_day};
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
    now: Vec<Part>,
    /// Everything that was done, and what was planned so far.
    log: DayLog,
    /// What holds on each day after it.
    later: Vec<Part>,
    /// How far past the longest run a run may go.
    run_step: f64,
    week_caps: Vec<WeekCap>,
    /// How many easy days come first after being ill, and from which day on.
    easy_days: Option<(i64, Day)>,
    /// How far the first run may go then.
    first_run_km: Option<f64>,
    /// They come after an emergency sign, so they are more than advice.
    is_back_from_emergency: bool,
    race_day: Option<Day>,
    config: TrainingConfig,
}

/// What one rule says about a day.
#[derive(Clone, Debug)]
pub(crate) struct Part {
    pub rule: RuleId,
    /// No choice of the user's goes past it. If not, it is advice.
    pub is_by_hand: bool,
    pub limits: Limits,
}

impl Part {
    fn by_hand(rule: RuleId, limits: Limits) -> Part {
        Part {
            rule,
            is_by_hand: true,
            limits,
        }
    }

    fn advice(rule: RuleId, limits: Limits) -> Part {
        Part {
            rule,
            is_by_hand: false,
            limits,
        }
    }
}

fn at_most(km: f64) -> Limits {
    Limits {
        max_run_km: Some(km),
        ..Limits::default()
    }
}

/// A cap on 7 days, and the day it began, if running before it doesn't count.
#[derive(Clone, Copy, Debug)]
struct WeekCap {
    rule: RuleId,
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
                let km = it.later_limits.max_week_km?;
                let rule = rule_of(it.state);
                Some(WeekCap { rule, km, from })
            })
            .collect();
        if let Some(km) = rules.start.max_week_km {
            // Before anything is known there is nothing to count.
            let has_old_week = log
                .run_break(today, training)
                .is_some_and(|it| it.max_week_km.is_some());
            let from = log.from.filter(|_| !has_old_week);
            let rule = RuleId::BackFromBreak;
            week_caps.push(WeekCap { rule, km, from });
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

        let fired = rules.fired.iter();
        let now = fired.flat_map(|it| {
            let by_hand = rules.by_hand_of(it).map(|all| Part::by_hand(it.rule, all));
            by_hand
                .into_iter()
                .chain([Part::advice(it.rule, it.limits.clone())])
        });
        let pain = rules.pain.iter();
        let pain = pain.map(|it| Part::by_hand(rule_of(it.state), it.later_limits.clone()));
        let emergency = rules.fired.iter().filter(|it| it.rule == RuleId::Emergency);
        let emergency = emergency.map(|it| Part::by_hand(it.rule, it.limits.clone()));
        let easy_only = rules
            .is_easy_only
            .then(|| Part::by_hand(RuleId::Ill, easy_day()));
        let start = Part::by_hand(RuleId::BackFromBreak, rules.start.clone());
        DaysAhead {
            today,
            now: now.collect(),
            log: log.clone(),
            later: emergency
                .chain(easy_only)
                .chain(pain)
                .chain([start])
                .collect(),
            run_step: rules.later.run_step.unwrap_or(usual_step),
            week_caps,
            easy_days,
            first_run_km: rules.first_run_km,
            is_back_from_emergency: rules.is_back_from_emergency,
            race_day: input.days_to_race.map(|days| today.plus(days)),
            config: training.clone(),
        }
    }

    /// What `day` may hold at most, after what was added so far. For today, and a day that is over, it
    /// is what today allows.
    ///
    /// **`Limits::allows` alone isn't enough for a later day.** How many runs and quality runs 7 days may
    /// have, a day between runs, and a share of the week or of the plan are in here as numbers, but
    /// nothing here counts them. `WeekCheck` does.
    pub fn limits(&mut self, day: Day) -> Limits {
        Limits::strictest(self.parts(day).iter().map(|it| &it.limits))
    }

    /// The same, rule by rule.
    pub(crate) fn parts(&mut self, day: Day) -> Vec<Part> {
        if day <= self.today {
            return self.now.clone();
        }
        self.log.plan(self.today, day);
        let (log, config) = (&self.log, &self.config);
        let mut parts = self.later.clone();
        let cap = log.run_cap_km(day, self.run_step, config);
        parts.push(Part::by_hand(RuleId::DistanceCap, at_most(cap)));
        for cap in &self.week_caps {
            let left = log.km_left(day, cap.km, cap.from);
            parts.push(Part::by_hand(cap.rule, at_most(left)));
        }
        if let Some((count, from)) = self.easy_days
            && log.easy_days(from, day) < count
        {
            parts.push(Part {
                rule: RuleId::Ill,
                is_by_hand: self.is_back_from_emergency,
                limits: Limits::easy(),
            });
        }
        if let Some(km) = self.first_run_km
            && !log.has_run(self.today, day.plus(-1))
        {
            parts.push(Part::by_hand(RuleId::Ill, at_most(km)));
        }
        if let Some(after) = log.after_race(day, config) {
            let after = if after.is_rest {
                Limits::rest()
            } else {
                Limits::easy()
            };
            parts.push(Part::advice(RuleId::AfterRace, after));
        }
        if let Some(week) = self
            .race_day
            .and_then(|it| Limits::race_week(it.since(day)))
        {
            parts.push(Part::by_hand(RuleId::RaceWeek, week));
        }
        parts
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

/// The rule that a sore spot's limits come from, as in the table.
fn rule_of(state: PainState) -> RuleId {
    match state {
        PainState::Stop => RuleId::Stop,
        PainState::Worse => RuleId::GettingWorse,
        PainState::Watch | PainState::Managed | PainState::Resolved => RuleId::PainLimits,
    }
}
