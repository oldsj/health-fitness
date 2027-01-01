//! How far a run goes that is planned in minutes, or in steps. Every limit on how far runs go needs it.
use alloc::vec::Vec;

use crate::Day;

/// A result that the pace of hard parts may follow from: a race, a typed time, or the best stretch inside a
/// run. See "Paces from your own runs" in docs/running.md.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct BestResult {
    pub day: Day,
    pub km: f64,
    pub seconds: f64,
}

/// How a hard session went.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum HardResult {
    /// Every repeat in its range of pace, and no harder than planned.
    OnTarget,
    TooHard,
    Between,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct HardRun {
    pub day: Day,
    /// `None` when nobody recorded its parts.
    pub result: Option<HardResult>,
}

/// What the person's hard runs so far say about the next ones.
#[derive(Clone, PartialEq, Debug, Default)]
pub struct Paces {
    /// The best one for its distance.
    pub best: Option<BestResult>,
    /// Oldest first.
    pub hard_runs: Vec<HardRun>,
}

/// One part of a run.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Step {
    pub effort: StepEffort,
    pub length: Length,
}

/// How hard a part is, as far as it says how fast.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum StepEffort {
    Walk,
    /// Also the easy minutes before and after.
    Easy,
    /// The pace that could be held for an hour. Steady running too.
    Threshold,
    /// Everything that is faster.
    Hard,
}

impl StepEffort {
    pub(crate) fn is_hard(self) -> bool {
        matches!(self, StepEffort::Threshold | StepEffort::Hard)
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Length {
    Seconds(f64),
    Km(f64),
}

impl Length {
    /// Longer than nothing, and a real number.
    pub(crate) fn is_clear(self) -> bool {
        let (Length::Seconds(value) | Length::Km(value)) = self;
        value.is_finite() && value > 0.0
    }
}

/// How often the steps come, one after the other.
#[derive(Clone, PartialEq, Debug)]
pub struct Block {
    pub repeats: i64,
    pub steps: Vec<Step>,
}

/// How far a run goes and how long it takes. `None` when nobody knows, which is never zero.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct RunLength {
    pub km: Option<f64>,
    pub minutes: Option<f64>,
}

/// A hard km takes about this share of an easy one.
const HARD_PACE_SHARE: f64 = 0.8;
const COUNTS_FOR_DAYS: i64 = 84;
/// Seconds a km. Nobody runs any faster, so a result that says so was typed or measured wrong.
const FASTEST_PACE: f64 = 130.0;

impl BestResult {
    /// Whether paces may follow from it on `day`. A result over less than a mile or over more than 16 km
    /// says too little about them.
    fn counts(&self, day: Day) -> bool {
        (0..COUNTS_FOR_DAYS).contains(&day.since(self.day))
            && (1.6..=16.1).contains(&self.km)
            && self.seconds >= FASTEST_PACE * self.km
    }

    /// The predicted 5K pace, in seconds a km. A time grows with the distance to the power of 1.06.
    fn pace_5k(&self) -> f64 {
        let ratio = 5.0 / self.km;
        self.seconds * ratio * power(ratio, 3, 50) / 5.0
    }

    /// The pace that could be held for one hour, in seconds a km.
    fn pace_hour(&self) -> f64 {
        3600.0 / (self.km * power(3600.0 / self.seconds, 50, 53))
    }
}

impl Paces {
    /// How fast such a part is likely to be, in seconds a km. `None` without a result.
    fn hard_pace(&self, effort: StepEffort, day: Day) -> Option<f64> {
        let best = self.best.filter(|it| it.counts(day))?;
        let pace = match effort {
            StepEffort::Walk | StepEffort::Easy => return None,
            StepEffort::Threshold => best.pace_hour(),
            StepEffort::Hard => best.pace_5k(),
        };
        Some(pace * self.correction(best.day, day))
    }

    /// 1% faster after two sessions in a row on target, at most once a week. 2% slower at once after one
    /// that was too hard. A new result starts again.
    fn correction(&self, result: Day, before: Day) -> f64 {
        let (mut factor, mut in_row) = (1.0, 0);
        let mut last_faster: Option<Day> = None;
        let runs = self.hard_runs.iter();
        for run in runs.filter(|it| result < it.day && it.day < before) {
            match run.result {
                None => {}
                Some(HardResult::Between) => in_row = 0,
                Some(HardResult::TooHard) => {
                    factor *= 1.02;
                    in_row = 0;
                }
                Some(HardResult::OnTarget) => {
                    in_row += 1;
                    if in_row >= 2 && last_faster.is_none_or(|it| run.day.since(it) >= 7) {
                        factor *= 0.99;
                        in_row = 0;
                        last_faster = Some(run.day);
                    }
                }
            }
        }
        factor
    }

    /// The whole run, all of its steps.
    ///
    /// `usual_pace` is `DayLog::usual_pace`. Without one a part in minutes has no distance, and then the run
    /// has none.
    pub fn run_length(&self, blocks: &[Block], usual_pace: Option<f64>, day: Day) -> RunLength {
        let mut all = RunLength {
            km: Some(0.0),
            minutes: Some(0.0),
        };
        for block in blocks {
            for step in &block.steps {
                let one = self.step_length(*step, usual_pace, day);
                let add =
                    |sum: Option<f64>, one: Option<f64>| Some(sum? + block.repeats as f64 * one?);
                all.km = add(all.km, one.km);
                all.minutes = add(all.minutes, one.minutes);
            }
        }
        all
    }

    fn step_length(&self, step: Step, usual_pace: Option<f64>, day: Day) -> RunLength {
        // Hard parts go further in a minute.
        let share = if step.effort.is_hard() {
            HARD_PACE_SHARE
        } else {
            1.0
        };
        match step.length {
            Length::Km(km) => RunLength {
                km: Some(km),
                minutes: usual_pace.map(|pace| km * pace * share),
            },
            Length::Seconds(seconds) => {
                let minutes = seconds / 60.0;
                let likely = self
                    .hard_pace(step.effort, day)
                    .map_or(0.0, |pace| seconds / pace);
                RunLength {
                    // The further of the two, so that the run stays inside the limits of the day.
                    km: usual_pace.map(|pace| (minutes / share / pace).max(likely)),
                    minutes: Some(minutes),
                }
            }
        }
    }
}

/// `value` to the power of `top / bottom`, for a fraction between 0 and 1. The language has no powers
/// without the standard library.
///
/// The answer is between 1 and `value`, and the one whose own power fits: halve what is left until nothing
/// is.
fn power(value: f64, top: u32, bottom: u32) -> f64 {
    let whole = |value: f64, times: u32| (0..times).fold(1.0, |product, _| product * value);
    let wanted = whole(value, top);
    let (mut low, mut high) = (value.min(1.0), value.max(1.0));
    loop {
        let middle = low + (high - low) / 2.0;
        if middle <= low || middle >= high {
            return middle;
        }
        if whole(middle, bottom) < wanted {
            low = middle;
        } else {
            high = middle;
        }
    }
}
