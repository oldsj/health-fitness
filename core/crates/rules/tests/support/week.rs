//! No day that fits goes over a limit or breaks a rule of the week, when the days before it are done as
//! planned. Worked out a second time, from single days and with none of the code of the check.
use std::collections::{BTreeMap, BTreeSet};

use rules::{
    AskedDay, AskedKind, AskedWorkout, Block, Config, DailyInput, DailyRules, Day, DaysAhead,
    Length, Limits, PlannedLift, PlannedRun, RunKind, Step, StepEffort, Week, WeekCheck, Word,
    Workout, WorkoutKind,
};

const DAYS: i64 = 14;
const NO_KM: f64 = 1e-6;

#[derive(Default)]
pub struct Fits {
    random: u64,
    /// How often each word was said, "none" among them.
    words: BTreeMap<&'static str, usize>,
    /// The runs, and all workouts, on the days that fit.
    runs: usize,
    workouts: usize,
    wrong: Vec<String>,
}

/// What a day holds in the end, done or planned.
#[derive(Clone, Default)]
struct Held {
    km: f64,
    runs: i64,
    quality: i64,
    is_hard: bool,
    has_lift: bool,
    has_heavy_legs: bool,
    is_training: bool,
}

impl Fits {
    fn pick<T: Copy>(&mut self, from: &[T]) -> T {
        // Numbers that are the same on each run.
        self.random = self
            .random
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        from[(self.random >> 33) as usize % from.len()]
    }

    fn asked(&mut self) -> AskedWorkout {
        let run = AskedKind::Run;
        let kind = self.pick(&[
            run(RunKind::Easy),
            run(RunKind::Easy),
            run(RunKind::Long),
            run(RunKind::Quality),
            AskedKind::Lift,
            AskedKind::Ride,
            AskedKind::Walk,
        ]);
        let km = self.pick(&[1.0, 2.0, 3.0, 3.0, 4.0, 5.0, 6.0, 8.0, 12.0]);
        let mut length = Some(match self.pick(&[0, 1]) {
            0 => Length::Km(km),
            _ => Length::Seconds(420.0 * km),
        });
        let mut steps = vec![];
        if kind == AskedKind::Lift {
            length = None;
        } else if kind == run(RunKind::Quality) {
            length = None;
            let step = |effort, seconds| Step {
                effort,
                length: Length::Seconds(seconds),
            };
            let hard = self.pick(&[StepEffort::Threshold, StepEffort::Hard]);
            steps = vec![Block {
                repeats: self.pick(&[1, 2, 5]),
                steps: vec![step(hard, 240.0), step(StepEffort::Easy, 120.0)],
            }];
        }
        AskedWorkout {
            kind,
            length,
            steps,
        }
    }

    pub fn check(
        &mut self,
        place: &str,
        rules: &DailyRules,
        input: &DailyInput,
        config: &Config,
        week: &Week,
    ) {
        let mut days = vec![];
        for ahead in 0..DAYS {
            let count = self.pick(&[0, 0, 1, 1, 1, 1, 1, 2]);
            let workouts = (0..count).map(|_| self.asked()).collect();
            // Now and then nobody can read it.
            let is_clear = self.pick(&CLEAR);
            days.push(AskedDay {
                day: input.day.plus(ahead),
                workouts: is_clear.then_some(workouts),
            });
        }
        let words = WeekCheck::new(rules, input, config, week).words(&days);
        assert_eq!(words.len(), days.len());
        for (_, word) in &words {
            let name = match word {
                None => "none",
                Some(Word::Fits) => "fits",
                Some(Word::FitsBut(_)) => "fits, but",
                Some(Word::NotPossible(_)) => "not possible",
            };
            *self.words.entry(name).or_insert(0) += 1;
        }
        let planned: Vec<Vec<Workout>> = days
            .iter()
            .zip(&words)
            .map(|(asked, (_, word))| match word {
                Some(Word::Fits | Word::FitsBut(_)) => {
                    let asked = asked.workouts.iter().flatten();
                    asked.map(|it| done(it, input, week)).collect()
                }
                _ => vec![],
            })
            .collect();

        // What was done, and the plan on top of it.
        let mut held: BTreeMap<Day, Held> = BTreeMap::new();
        for it in &input.log.days {
            let open = it.unnamed.iter().filter(|it| it.is_hard != Some(false));
            held.insert(
                it.day,
                Held {
                    km: it.run_km,
                    runs: it.runs,
                    quality: it.quality_runs + open.count() as i64,
                    is_hard: it.has_hard_run,
                    has_lift: it.lifts > 0,
                    has_heavy_legs: it.has_heavy_legs,
                    is_training: it.is_training && !it.is_only_walk,
                },
            );
        }
        // Some of the cases ask about a day before the last one that is known.
        let already = held.clone();
        for ((day, _), workouts) in words.iter().zip(&planned) {
            for it in workouts {
                add(held.entry(*day).or_default(), it);
            }
        }

        let race_day = input.days_to_race.map(|it| input.day.plus(it));
        let mut ahead = DaysAhead::new(rules, input, config);
        for ((day, word), workouts) in words.iter().zip(&planned) {
            let limits = ahead.limits(*day);
            if *word == Some(Word::Fits) {
                self.workouts += workouts.len();
                let mut say = |what: &str| {
                    let wrong = format!("{place}: {day} fits, but {what}: {workouts:?}");
                    self.wrong.push(wrong);
                };
                let on = |day: Day| held.get(&day).cloned().unwrap_or_default();
                let (today, before) = (on(*day), on(day.plus(-1)));
                let mut new = Held::default();
                workouts.iter().for_each(|it| add(&mut new, it));
                if new.runs > 0 {
                    self.runs += 1;
                }
                if !workouts
                    .iter()
                    .all(|it| limits.allows(&sparing(it, &limits), false))
                {
                    say("it is over a limit");
                }
                let last_week =
                    |of: fn(&Held) -> i64| (0..7).map(|ago| of(&on(day.plus(-ago)))).sum();
                let (runs, quality): (i64, i64) =
                    (last_week(|it| it.runs), last_week(|it| it.quality));
                if new.runs > 0 && limits.runs_per_week.is_some_and(|most| runs > most) {
                    say("there are too many runs");
                }
                if new.quality > 0 && limits.quality_per_week.is_some_and(|most| quality > most) {
                    say("there are too many quality runs");
                }
                if new.runs > 0 && limits.rest_day_between_runs && before.runs > 0 {
                    say("there was a run the day before");
                }
                if new.runs > 0 && (limits.planned_share < 1.0 || limits.is_run_walk) {
                    say("nobody knows whether it is short enough");
                }
                let monday = (0..7)
                    .map(|ago| day.plus(-ago))
                    .find(|it| it.since(Day::parse("2024-01-01").unwrap()) % 7 == 0)
                    .unwrap();
                let whole_week = || (0..7).map(|ahead| on(monday.plus(ahead)));
                let week_km: f64 = whole_week().map(|it| it.km).sum();
                if let Some(share) = limits.max_share_of_week
                    && new.runs > 0
                    && whole_week().map(|it| it.runs).sum::<i64>() > 2
                    && today.km > share * week_km + NO_KM
                {
                    say("it is too much of the week");
                }
                if new.is_hard && (before.is_hard || race_day == Some(day.plus(1))) {
                    say("two hard days are in a row (W1)");
                }
                if new.is_hard && before.has_heavy_legs {
                    say("the legs are tired (W2)");
                }
                if new.has_lift && before.has_lift {
                    say("two lifts are in a row (W3)");
                }
                let is_long = |it: &Workout| matches!(it.kind, WorkoutKind::Run(RunKind::Long, _));
                if new.has_lift && workouts.iter().any(is_long) {
                    say("the lift is on the long run's day (W4)");
                }
                let is_new_day =
                    new.is_training && !already.get(day).is_some_and(|it| it.is_training);
                let row = (0..=config.training.max_days_in_row).all(|ago| {
                    // The days before today are the log's own to count.
                    let day = day.plus(-ago);
                    day >= input.day && on(day).is_training
                });
                let this_week = (0..7).map(|ahead| monday.plus(ahead));
                let trained = this_week.filter(|it| it <= day && on(*it).is_training);
                if is_new_day && (row || trained.count() as i64 > week.max_train_days) {
                    say("there is too little rest (W5)");
                }
                if new.has_lift && race_day.is_some_and(|it| (0..=2).contains(&it.since(*day))) {
                    say("a race is near (W6)");
                }
                let free = week.free_days.get(&(day.since(monday) + 1));
                let has_time = *day == input.day && input.minutes_available > Some(0);
                if !workouts.is_empty() && free.is_none() && !has_time
                    || workouts.len() > 1 && free.is_none_or(|it| !it.allows_two)
                {
                    say("the day isn't free (W7)");
                }
            }
            for it in workouts {
                ahead.add(it, *day);
            }
            let has_raced = held.get(day).is_some_and(|_| {
                let log = &ahead.log().days;
                log.iter().any(|it| it.day == *day && it.race_km > 0.0)
            });
            if race_day == Some(*day) && !has_raced {
                ahead.add(&race(), *day);
                add(held.entry(*day).or_default(), &race());
            }
        }
    }

    pub fn is_right(self) {
        let wrong = &self.wrong;
        assert!(
            wrong.is_empty(),
            "{} days are wrong, such as\n{}",
            wrong.len(),
            wrong[..wrong.len().min(9)].join("\n")
        );
        println!(
            "the words {:?}, with {} runs in {} workouts that fit",
            self.words, self.runs, self.workouts
        );
        assert_eq!(self.words.len(), 4);
        assert!(self.words.values().all(|it| *it > 300), "{:?}", self.words);
        assert!(self.runs > 250, "only {}", self.runs);
    }
}

const CLEAR: [bool; 20] = {
    let mut clear = [true; 20];
    clear[0] = false;
    clear
};

fn race() -> Workout {
    workout(WorkoutKind::Run(
        RunKind::Race,
        Some(PlannedRun {
            km: 42.2,
            effort: 9,
            no_hills: true,
            is_run_walk: false,
        }),
    ))
}

fn workout(kind: WorkoutKind) -> Workout {
    Workout {
        kind,
        minutes: None,
        is_light: false,
    }
}

/// What a lift spares is for the app to say, not for a plan.
fn sparing(workout: &Workout, limits: &Limits) -> Workout {
    let mut workout = workout.clone();
    if let WorkoutKind::Lift(Some(lift)) = &mut workout.kind {
        lift.avoid = limits.areas.keys().copied().collect();
        lift.go_easy = lift.avoid.clone();
    }
    workout
}

/// What it is when it is done as planned.
fn done(asked: &AskedWorkout, input: &DailyInput, week: &Week) -> Workout {
    let pace = input.log.usual_pace(input.day);
    let km = match asked.length {
        Some(Length::Km(km)) => km,
        Some(Length::Seconds(seconds)) => pace.map_or(f64::NAN, |pace| seconds / 60.0 / pace),
        None => {
            let length = week.paces.run_length(&asked.steps, pace, input.day);
            length.km.unwrap_or(f64::NAN)
        }
    };
    let minutes = match asked.length {
        Some(Length::Seconds(seconds)) => Some((seconds / 60.0).ceil() as i64),
        _ => None,
    };
    let kind = match asked.kind {
        AskedKind::Run(kind) => WorkoutKind::Run(
            kind,
            Some(PlannedRun {
                km,
                effort: 5,
                no_hills: true,
                is_run_walk: false,
            }),
        ),
        AskedKind::Lift => WorkoutKind::Lift(Some(PlannedLift {
            is_light: false,
            avoid: BTreeSet::new(),
            go_easy: BTreeSet::new(),
            has_light_legs: false,
            most_sets: None,
        })),
        AskedKind::Ride => WorkoutKind::Ride,
        AskedKind::Walk => WorkoutKind::Walk,
    };
    Workout {
        minutes,
        ..workout(kind)
    }
}

fn add(held: &mut Held, workout: &Workout) {
    match &workout.kind {
        WorkoutKind::Run(kind, run) => {
            held.km += run.as_ref().unwrap().km;
            held.runs += 1;
            held.quality += i64::from(*kind == RunKind::Quality);
            held.is_hard |= *kind != RunKind::Easy;
            held.is_training = true;
        }
        WorkoutKind::Lift(_) => {
            held.has_lift = true;
            held.has_heavy_legs = true;
            held.is_training = true;
        }
        WorkoutKind::Ride => held.is_training = true,
        WorkoutKind::Walk | WorkoutKind::Rest => {}
    }
}
