//! How much they train: this week against the usual one, and days in a row.
use crate::{Day, DayLog, PlanConfig, TrainingConfig};

impl DayLog {
    /// This week's running with today's plan against the usual week, from the days that are known.
    /// What hasn't synced can only make it higher. `None` with too little history.
    pub(crate) fn running_ratio(
        &self,
        day: Day,
        planned_km: f64,
        config: &TrainingConfig,
    ) -> Option<f64> {
        let before = self.window(day, 7..=27).fold(0.0, |km, it| km + it.run_km);
        let usual = self.knows(day, 7..=27).then_some(before / 3.0)?;
        let week = self.window(day, 0..=6).fold(0.0, |km, it| km + it.run_km);
        (usual >= config.acwr_min_usual_km).then(|| (week + planned_km) / usual)
    }

    /// The same for the load of all training. `None` unless everything in the usual week is known.
    pub(crate) fn load_ratio(
        &self,
        day: Day,
        planned: f64,
        config: &TrainingConfig,
    ) -> Option<f64> {
        let usual = self.usual_load(day, config)?;
        let week = self.window(day, 0..=6);
        Some(week.fold(planned, |load, it| load + it.known_load()) / usual)
    }

    /// The usual week of `load_ratio`: of the 3 weeks before this one.
    fn usual_load(&self, day: Day, config: &TrainingConfig) -> Option<f64> {
        if !self.knows(day, 7..=27) {
            return None;
        }
        let load = self
            .window(day, 7..=27)
            .try_fold(0.0, |load, it| Some(load + it.load?))?;
        let usual = load / 3.0;
        (usual >= config.load_min_usual).then_some(usual)
    }

    /// Training days in a row up to yesterday, for the rest that is due. A day that hasn't synced yet
    /// counts, because it could have been one. When none of the last days is known there is no row to
    /// go by, or it would be rest every day until the next sync. A day with only a walk ends the row, or
    /// someone who walks a lot every day would never get a run or a lift.
    pub(crate) fn days_in_row(&self, day: Day, config: &TrainingConfig) -> i64 {
        let is_any_known = (1..=config.max_days_in_row.max(1)).any(|ago| {
            let day = day.plus(-ago);
            self.is_known(day) || self.entry(day).is_some()
        });
        if !is_any_known {
            return 0;
        }
        // Before the first known day only what was seen counts.
        let first = self.days.first().map(|it| it.day);
        let Some(first) = first.into_iter().chain(self.from).min() else {
            return 0;
        };
        let is_training = |ago: &i64| {
            let day = day.plus(-ago);
            self.is_open(day)
                || self
                    .entry(day)
                    .is_some_and(|it| it.is_training && !it.is_only_walk)
        };
        (1..=day.since(first)).take_while(is_training).count() as i64
    }

    /// Whether there was a day with training and without a hard run, from `first` until before
    /// `last`. Another sport alone isn't one, because nobody knows what it was like, and neither is a
    /// walk, however long. An easy run is, also with one of those on the same day.
    pub(crate) fn has_easy_day(&self, first: Day, last: Day) -> bool {
        self.easy_days(first, last) > 0
    }

    pub(crate) fn easy_days(&self, first: Day, last: Day) -> i64 {
        let days = self.between(first, last.plus(-1)).filter(|it| {
            it.is_training && !it.is_only_other && (it.is_hard_guess || !self.has_hard_run(it.day))
        });
        days.count() as i64
    }

    /// Minutes a km, or what the plan starts with until there is a pace of their own.
    pub(crate) fn pace_minutes(&self, day: Day, config: &PlanConfig) -> f64 {
        self.usual_pace(day).unwrap_or(config.pace_minutes)
    }

    /// Minutes a km, from the easy and long runs of the last 6 weeks. `None` with too little to go by, or
    /// a typing mistake.
    pub fn usual_pace(&self, day: Day) -> Option<f64> {
        let runs = self.window(day, 0..=42);
        let (km, minutes) = runs.fold((0.0, 0.0), |(km, minutes), it| {
            (km + it.steady_km, minutes + it.steady_minutes)
        });
        let pace = minutes / km;
        (km >= 3.0 && (3.0..=20.0).contains(&pace)).then_some(pace)
    }
}
