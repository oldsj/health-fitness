//! How an exercise is going: the first time, the latest, the best, and how often.
use crate::{
    Asked, Tool, Wrong,
    answer::{Answer, Part},
    day::Day,
    exercises::{Exercises, Label, Meant, describe},
    input::{FROM, Field, Input, Period, TO, Takes},
    lifting::{self, Exercise, Lift, Set, Weight},
    open::Key,
    training::Workouts,
};
use std::cmp::Ordering;

pub(crate) const TOOL: Tool = Tool {
    name: "lifts",
    about: "How one exercise is going, or all of them: the first and latest time, the best, and how often. Use it for \
        \"how is my squat going?\". It rests on the sets as they were logged, in lifts that are finished. Warm-ups never \
        count, and light days don't set a best. Weights are as entered. An exercise that the person made is \"own \
        exercise 1\", with what it is like. The next weight isn't here: the app has it.",
    kinds: LIFT_KINDS,
    groups: &[],
    needs: None,
    takes: &[EXERCISE, FROM, TO],
    tell,
};

pub(crate) const LIFT_KINDS: &[&str] = &["answer", "exercise", "lift_event", "workout"];

pub(crate) const EXERCISE: Field = Field {
    name: "exercise",
    about: "The exercise as the person calls it, such as squat, in at most 60 characters. All of them if left out.",
    takes: Takes::Text(60),
    is_needed: false,
};

/// A usual look back.
const YEAR: i64 = 365;
/// The most reps that say something about one heavy rep, as in docs/records.md.
const ESTIMATE_REPS: f64 = 10.0;

/// One work set that counts for a best.
#[derive(Clone, Copy)]
pub(super) struct Mark {
    pub day: Day,
    weight: Weight,
    /// Or seconds.
    reps: f64,
    is_hold: bool,
}

impl Mark {
    /// The heavier one is higher, then the one with more reps.
    pub fn order(&self, other: &Mark) -> Ordering {
        let weight = self.weight.kg().total_cmp(&other.weight.kg());
        weight.then(self.reps.total_cmp(&other.reps))
    }

    pub fn said(&self) -> Part {
        let mut part = Part::new();
        part.set("day", self.day);
        put(&mut part, Some(self.weight), Some(self.reps), self.is_hold);
        part
    }
}

fn put(part: &mut Part, weight: Option<Weight>, reps: Option<f64>, is_hold: bool) {
    if let Some(weight) = weight {
        // Less than nothing is help on a bodyweight exercise.
        let name = match (weight.is_kg, weight.milli < 0.0) {
            (true, false) => "weight_kg",
            (false, false) => "weight_lb",
            (true, true) => "help_kg",
            (false, true) => "help_lb",
        };
        part.set(name, weight.value().abs());
    }
    part.maybe(if is_hold { "seconds" } else { "reps" }, reps);
}

/// Every time an exercise was done, the first one first.
pub(super) struct Times<'a>(Vec<(Day, &'a Exercise)>);

impl<'a> Times<'a> {
    pub fn of(lifts: &'a [Lift], exercise: &Key, is_in: impl Fn(Day) -> bool) -> Times<'a> {
        let lifts = lifts.iter().filter(|lift| is_in(lift.day));
        let times = lifts.flat_map(|lift| {
            let exercises = lift
                .exercises
                .iter()
                .filter(|done| done.exercise == *exercise);
            exercises.map(|done| (lift.day, done))
        });
        let mut times: Vec<_> = times.collect();
        times.sort_by_key(|(day, _)| *day);
        Times(times)
    }

    /// Without light days, and without sets that nothing was lifted in or that have no weight.
    pub fn marks(&self) -> Vec<Mark> {
        let times = self.0.iter().filter(|(_, exercise)| !exercise.is_light);
        let marks = times.flat_map(|(day, exercise)| {
            let sets = exercise.sets.iter();
            sets.filter_map(|set| {
                Some(Mark {
                    day: *day,
                    weight: set.weight?,
                    reps: set.reps.filter(|reps| *reps > 0.0)?,
                    is_hold: exercise.is_hold,
                })
            })
        });
        marks.collect()
    }

    fn days(&self) -> usize {
        let mut days: Vec<_> = self.0.iter().map(|(day, _)| *day).collect();
        days.dedup();
        days.len()
    }
}

/// The best one. Of two that are the same, the first.
pub(super) fn best<'a>(marks: impl IntoIterator<Item = &'a Mark>) -> Option<Mark> {
    let mut best: Option<Mark> = None;
    for mark in marks {
        if best.is_none_or(|best| mark.order(&best) == Ordering::Greater) {
            best = Some(*mark);
        }
    }
    best
}

/// The one exercise that a question names, or an answer that asks which one.
pub(super) fn named(input: &Input, exercises: &Exercises) -> Result<Option<(Key, Label)>, Answer> {
    let Some(name) = input.text("exercise") else {
        return Ok(None);
    };
    let (says, labels) = match exercises.find(name) {
        Meant::One(id) => {
            let label = exercises.label(&id);
            return Ok(Some((id, label)));
        }
        Meant::OneOf(labels) => ("which of these?", labels),
        Meant::Nothing(labels) => ("no exercise is called that", labels),
    };
    let mut head = Part::new();
    head.set("found", says);
    let labels = labels.into_iter().map(|label| {
        let mut row = Part::new();
        row.set("exercise", label);
        row
    });
    Err(Answer::new(head).list("exercises", labels.collect(), 60))
}

fn tell(asked: &Asked<'_>) -> Result<Answer, Wrong> {
    let period = Period::read(&asked.input, asked.today, YEAR)?;
    let reader = &asked.reader;
    let exercises = Exercises::read(reader);
    let lifts = lifting::lifts(reader);
    let mut head = Part::new();
    head.period(period);
    Ok(match named(&asked.input, &exercises) {
        Err(answer) => answer,
        Ok(Some((id, label))) => one(head, &lifts, &id, label, period),
        Ok(None) => {
            let of_time = lifts.iter().filter(|lift| period.has(lift.day));
            head.set("lifts", of_time.count());
            let without = Workouts::read(reader).lifts_without_sets(&lifts, |day| period.has(day));
            head.count("other_lifts_without_sets", without);
            all(head, &lifts, &exercises, period)
        }
    })
}

fn all(head: Part, lifts: &[Lift], exercises: &Exercises, period: Period) -> Answer {
    let of_time = lifts.iter().filter(|lift| period.has(lift.day));
    let done = of_time.flat_map(|lift| lift.exercises.iter().map(|done| &done.exercise));
    let mut ids: Vec<_> = done.collect();
    ids.sort();
    ids.dedup();
    let rows = ids.into_iter().map(|id| {
        let times = Times::of(lifts, id, |day| period.has(day));
        let mut row = Part::new();
        if let Some((_, exercise)) = times.0.last() {
            describe(&mut row, exercises.label(id), &exercise.about);
        }
        row.set("days", times.days());
        summary(&mut row, &times.marks());
        (times.days(), exercises.label(id), row)
    });
    let mut rows: Vec<_> = rows.collect();
    rows.sort_by(|a, b| (b.0, a.1).cmp(&(a.0, b.1)));
    let rows = rows.into_iter().map(|(.., row)| row).collect();
    Answer::new(head).list("exercises", rows, 40)
}

/// The heaviest set of the first day, of the latest one, and of all.
fn summary(row: &mut Part, marks: &[Mark]) {
    let on = |day: Option<Day>| best(marks.iter().filter(|mark| Some(mark.day) == day));
    let first = marks.first().map(|mark| mark.day);
    let latest = marks.last().map(|mark| mark.day);
    row.maybe("first", on(first).map(|mark| mark.said()));
    if latest != first {
        row.maybe("latest", on(latest).map(|mark| mark.said()));
    }
    row.maybe("heaviest", best(marks).map(|mark| mark.said()));
}

fn one(mut head: Part, lifts: &[Lift], id: &Key, label: Label, period: Period) -> Answer {
    let times = Times::of(lifts, id, |day| period.has(day));
    match times.0.last() {
        Some((_, exercise)) => describe(&mut head, label, &exercise.about),
        None => {
            head.set("exercise", label);
        }
    }
    head.set("days", times.days());
    let weeks = (period.to.since(period.from) + 1) as f64 / 7.0;
    if weeks >= 2.0 && times.days() > 0 {
        head.set("days_a_week", times.days() as f64 / weeks);
    }
    let earlier = Times::of(lifts, id, |day| day < period.from).days();
    head.count("days_before_this_time", earlier);

    let marks = times.marks();
    summary(&mut head, &marks);
    let lifted: Vec<_> = marks.iter().filter(|mark| !mark.is_hold).collect();
    let mut reps_before = None;
    let by_reps = [3.0, 5.0, 8.0, 10.0].into_iter().filter_map(|reps| {
        let best = best(lifted.iter().copied().filter(|mark| mark.reps >= reps))?;
        // One set can be the best for several.
        let is_new = reps_before.replace((best.day, best.reps)) != Some((best.day, best.reps));
        let mut part = best.said();
        part.set("for_at_least", reps);
        is_new.then_some(part)
    });
    head.some("heaviest_by_reps", by_reps.collect());
    let equipment = times
        .0
        .last()
        .and_then(|(_, exercise)| exercise.about.equipment);
    // Without the body weight, an estimate for a bodyweight exercise means nothing.
    if equipment != Some("added") {
        let estimates = lifted.iter().filter(|mark| mark.reps <= ESTIMATE_REPS);
        let highest = estimates.max_by(|a, b| estimate_kg(a).total_cmp(&estimate_kg(b)));
        head.maybe(
            "estimated_max",
            highest.map(|mark| {
                let mut part = Part::new();
                part.set(if mark.weight.is_kg { "kg" } else { "lb" }, estimate(mark));
                part.set("is_an_estimate_from", mark.said());
                part
            }),
        );
    }
    let recent = times.0.iter().rev().map(|(day, exercise)| {
        let mut row = Part::new();
        row.set("day", *day);
        if exercise.is_light {
            row.set("light_day", true);
        }
        let sets = exercise.sets.iter().map(|set: &Set| {
            let mut part = Part::new();
            put(&mut part, set.weight, set.reps, exercise.is_hold);
            part
        });
        row.set("sets", sets.collect::<Vec<_>>());
        row
    });
    Answer::new(head).list("latest_days", recent.collect(), 12)
}

fn share(mark: &Mark) -> f64 {
    if mark.reps == 1.0 {
        1.0
    } else {
        1.0 + mark.reps / 30.0
    }
}

/// What the set would come to for one rep, in its own unit.
fn estimate(mark: &Mark) -> f64 {
    mark.weight.value() * share(mark)
}

fn estimate_kg(mark: &Mark) -> f64 {
    mark.weight.kg() * share(mark)
}
