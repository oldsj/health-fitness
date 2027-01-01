//! The days of a proposal, in the shape of the plan reader in core/crates/plan, so that a plan that was pasted and
//! one that Claude proposed go through the same check in the app.
use crate::{
    answer::{Part, Said},
    day::Day,
    exercises::Exercises,
    listed::KINDS_OF_DAY,
    open::Key,
    picks,
    rest::{Planned, Rest},
    routine::{self, Routine},
};
use serde_json::{Map, Value, json};
use std::collections::BTreeMap;

pub(crate) const SESSIONS: &[&str] = &[
    "quick",
    "steady",
    "short_repeats",
    "pyramid",
    "threshold",
    "long_repeats",
    "race_pace",
];
pub(crate) const EFFORTS: &[&str] = &[
    "warm_up",
    "easy",
    "walk",
    "run",
    "quick",
    "steady",
    "threshold",
    "race_pace",
    "hard",
    "cool_down",
];
/// The most workouts on a day.
pub(crate) const ON_A_DAY: usize = 2;

#[derive(Clone, Copy, PartialEq)]
pub(crate) enum Distance {
    Meters(i64),
    ThousandthsOfAMile(i64),
}

impl Distance {
    pub fn meters(self) -> f64 {
        match self {
            Distance::Meters(meters) => meters as f64,
            Distance::ThousandthsOfAMile(miles) => miles as f64 * 1.609_344,
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
pub(crate) enum Length {
    Seconds(i64),
    Far(Distance),
}

#[derive(Clone, PartialEq)]
pub(crate) struct Step {
    pub effort: &'static str,
    pub length: Length,
}

/// One step, or two that take turns.
#[derive(Clone, PartialEq)]
pub(crate) struct Block {
    pub times: i64,
    pub steps: Vec<Step>,
}

impl Block {
    /// Whether any of it is more than easy running.
    pub fn is_hard(&self) -> bool {
        let easy = ["warm_up", "easy", "walk", "run", "cool_down"];
        self.steps.iter().any(|step| !easy.contains(&step.effort))
    }
}

/// What is different in a lift from the person's own workout. A weight has no place here.
#[derive(Clone, PartialEq)]
pub(crate) struct OtherExercise {
    pub exercise: Key,
    pub new: Option<Key>,
    pub sets: Option<i64>,
    pub is_left_out: bool,
}

#[derive(Clone, PartialEq)]
pub(crate) struct Workout {
    /// One of `KINDS_OF_DAY`, and never `rest`.
    pub kind: &'static str,
    pub session: Option<&'static str>,
    pub seconds: Option<i64>,
    pub distance: Option<Distance>,
    pub steps: Vec<Block>,
    /// Which of the person's lift workouts. The app picks one if nobody says.
    pub lift: Option<Key>,
    /// The app has it lighter than usual. Only the app says so, and a change keeps it.
    pub is_light: bool,
    pub is_short: bool,
    pub exercises: Vec<OtherExercise>,
    /// The day that the app has it on, if the proposal moves it.
    pub from: Option<Day>,
}

impl Workout {
    pub fn new(kind: &'static str) -> Workout {
        Workout {
            kind,
            session: None,
            seconds: None,
            distance: None,
            steps: Vec::new(),
            lift: None,
            is_light: false,
            is_short: false,
            exercises: Vec::new(),
            from: None,
        }
    }

    fn planned(planned: &Planned) -> Workout {
        Workout {
            session: planned.session,
            // A length of nothing is none.
            seconds: planned.seconds.filter(|seconds| *seconds > 0),
            distance: planned
                .meters
                .filter(|meters| *meters > 0)
                .map(Distance::Meters),
            is_light: planned.is_light,
            ..Workout::new(planned.kind)
        }
    }

    fn save(&self) -> Value {
        let mut saved = Map::new();
        let mut set = |name: &str, value: Option<Value>| {
            if let Some(value) = value {
                saved.insert(name.into(), value);
            }
        };
        set("kind", Some(self.kind.into()));
        set("session", self.session.map(Value::from));
        set("seconds", self.seconds.map(Value::from));
        if let Some((name, distance)) = self.distance.map(save_distance) {
            set(name, Some(distance));
        }
        let steps = self.steps.iter().map(|block| {
            let steps = block.steps.iter().map(|step| {
                let (name, length) = match step.length {
                    Length::Seconds(seconds) => ("seconds", seconds.into()),
                    Length::Far(distance) => save_distance(distance),
                };
                json!({ "effort": step.effort, name: length })
            });
            json!({ "repeats": block.times, "steps": steps.collect::<Vec<_>>() })
        });
        let steps: Vec<_> = steps.collect();
        set("steps", (!steps.is_empty()).then(|| steps.into()));
        let lift = self.lift.as_ref().and_then(Key::to_save);
        set("workout_id", lift.map(Value::from));
        set("is_light", self.is_light.then_some(Value::Bool(true)));
        set("is_short", self.is_short.then_some(Value::Bool(true)));
        let exercises = self.exercises.iter().map(OtherExercise::save);
        let exercises: Vec<_> = exercises.collect();
        set(
            "exercises",
            (!exercises.is_empty()).then(|| exercises.into()),
        );
        set("from_day", self.from.map(|day| day.text().into()));
        Value::Object(saved)
    }

    fn read(saved: &Value) -> Option<Workout> {
        let list = |name: &str| saved.get(name).and_then(Value::as_array);
        let text = |name: &str| saved.get(name).and_then(Value::as_str);
        let steps = list("steps").into_iter().flatten().map(|block| {
            let steps = block.get("steps")?.as_array()?.iter().map(|step| {
                let seconds = step.get("seconds").and_then(Value::as_i64);
                let far = || read_distance(step).map(Length::Far);
                Some(Step {
                    effort: one_of(EFFORTS, step.get("effort")?.as_str()?)?,
                    length: seconds.map(Length::Seconds).or_else(far)?,
                })
            });
            Some(Block {
                times: block.get("repeats")?.as_i64()?,
                steps: steps.collect::<Option<_>>()?,
            })
        });
        let exercises = list("exercises").into_iter().flatten().map(|other| {
            let id = |name: &str| other.get(name).and_then(Value::as_str).map(Key::saved);
            Some(OtherExercise {
                exercise: id("exercise_id")?,
                new: id("new_exercise_id"),
                sets: other.get("sets").and_then(Value::as_i64),
                is_left_out: other.get("is_left_out").is_some(),
            })
        });
        Some(Workout {
            kind: one_of(KINDS_OF_DAY, text("kind")?)?,
            session: text("session").and_then(|session| one_of(SESSIONS, session)),
            seconds: saved.get("seconds").and_then(Value::as_i64),
            distance: read_distance(saved),
            steps: steps.collect::<Option<_>>()?,
            lift: text("workout_id").map(Key::saved),
            is_light: saved.get("is_light").is_some(),
            is_short: saved.get("is_short").is_some(),
            exercises: exercises.collect::<Option<_>>()?,
            from: text("from_day").and_then(Day::parse),
        })
    }

    /// For Claude, in our own words.
    pub fn say(&self, routine: &Routine, exercises: &Exercises) -> Part {
        let mut part = Part::new();
        part.set("kind", picks::name(self.kind));
        part.maybe("session", self.session.map(picks::session));
        part.maybe("minutes", self.seconds.map(|it| it as f64 / 60.0));
        if let Some(distance) = self.distance {
            say_distance(&mut part, distance);
        }
        let mut steps = Vec::new();
        for block in &self.steps {
            let mut said = Part::new();
            said.set("times", block.times);
            for (step, then) in block.steps.iter().zip(["first", "then"]) {
                let mut one = Part::new();
                one.set("effort", effort(step.effort));
                match step.length {
                    Length::Seconds(seconds) => {
                        one.set("minutes", seconds as f64 / 60.0);
                    }
                    Length::Far(distance) => say_distance(&mut one, distance),
                }
                said.set(then, one);
            }
            steps.push(said);
        }
        part.some("steps", steps);
        let place = self.lift.as_ref().and_then(|lift| routine.place(lift));
        part.maybe("lift_workout", place.map(routine::label));
        part.maybe("lighter_than_usual", self.is_light.then_some(true));
        part.maybe("short", self.is_short.then_some(true));
        let exercises = self.exercises.iter().map(|other| {
            let mut part = Part::new();
            part.set("exercise", exercises.label(&other.exercise));
            let new = other.new.as_ref().map(|new| exercises.label(new));
            part.maybe("swapped_for", new);
            part.maybe("sets", other.sets);
            part.maybe("left_out", other.is_left_out.then_some(true));
            part
        });
        part.some("exercises", exercises.collect());
        part.maybe("moved_from", self.from);
        part
    }
}

impl OtherExercise {
    fn save(&self) -> Value {
        let mut saved = Map::new();
        let id = |key: &Key| key.to_save().map(Value::from).unwrap_or_default();
        saved.insert("exercise_id".into(), id(&self.exercise));
        if let Some(new) = &self.new {
            saved.insert("new_exercise_id".into(), id(new));
        }
        if let Some(sets) = self.sets {
            saved.insert("sets".into(), sets.into());
        }
        if self.is_left_out {
            saved.insert("is_left_out".into(), true.into());
        }
        Value::Object(saved)
    }
}

/// The word itself, as our own code holds it.
pub(crate) fn one_of(words: &'static [&'static str], word: &str) -> Option<&'static str> {
    words.iter().find(|known| **known == word).copied()
}

/// An effort in words.
pub(crate) fn effort(name: &'static str) -> &'static str {
    match name {
        "warm_up" => "warm-up",
        "cool_down" => "cool-down",
        "race_pace" => "race pace",
        other => other,
    }
}

fn save_distance(distance: Distance) -> (&'static str, Value) {
    match distance {
        Distance::Meters(meters) => ("meters", meters.into()),
        Distance::ThousandthsOfAMile(miles) => ("thousandths_of_a_mile", miles.into()),
    }
}

fn read_distance(saved: &Value) -> Option<Distance> {
    let number = |name: &str| saved.get(name).and_then(Value::as_i64);
    let miles = || number("thousandths_of_a_mile").map(Distance::ThousandthsOfAMile);
    number("meters").map(Distance::Meters).or_else(miles)
}

fn say_distance(part: &mut Part, distance: Distance) {
    match distance {
        Distance::Meters(meters) => part.set("km", meters as f64 / 1000.0),
        Distance::ThousandthsOfAMile(miles) => part.set("miles", miles as f64 / 1000.0),
    };
}

/// A day of the proposal. It is a day off if it has no workout.
#[derive(Clone, Default, PartialEq)]
pub(crate) struct Planning {
    /// What is still to be done. What was done already stays as it is, and is never part of a proposal.
    pub workouts: Vec<Workout>,
    /// Something was done on it already.
    pub is_done: bool,
}

/// From today on. A day that isn't in it has a plan that nobody here knows.
#[derive(Clone, Default)]
pub(crate) struct Days(pub BTreeMap<Day, Planning>);

impl Days {
    /// What stands in the app.
    pub fn standing(rest: &Rest) -> Days {
        let days = rest.days.iter().filter_map(|(day, workouts)| {
            let workouts = workouts.as_ref()?;
            let left = workouts.iter().filter(|workout| !workout.is_done);
            let planning = Planning {
                workouts: left.map(Workout::planned).collect(),
                is_done: workouts.iter().any(|workout| workout.is_done),
            };
            Some((*day, planning))
        });
        Days(days.collect())
    }

    /// With the days of a proposal in the place of these.
    pub fn with(mut self, proposed: &Days) -> Days {
        for (day, planning) in &proposed.0 {
            self.0.entry(*day).or_default().workouts = planning.workouts.clone();
        }
        self
    }

    /// The days that are different from what stands.
    pub fn new_ones(&self, standing: &Days) -> Days {
        let days = self.0.iter();
        let days = days.filter(|(day, planning)| standing.0.get(day) != Some(planning));
        Days(days.map(|(day, it)| (*day, it.clone())).collect())
    }

    /// As in `weeks` of a record.
    pub fn save(&self) -> Value {
        let mut weeks: BTreeMap<Day, Vec<Value>> = BTreeMap::new();
        for (day, planning) in &self.0 {
            let workouts: Vec<_> = planning.workouts.iter().map(Workout::save).collect();
            let workouts = if workouts.is_empty() {
                vec![json!({ "kind": "rest" })]
            } else {
                workouts
            };
            let day_saved = json!({ "day": day.text(), "workouts": workouts });
            weeks.entry(day.monday()).or_default().push(day_saved);
        }
        let weeks = weeks.into_iter();
        let weeks = weeks.map(|(start, days)| json!({ "start": start.text(), "days": days }));
        weeks.collect::<Vec<_>>().into()
    }

    pub fn read(weeks: &Value) -> Option<Days> {
        let mut days = BTreeMap::new();
        for week in weeks.as_array()? {
            for day in week.get("days")?.as_array()? {
                let workouts = day.get("workouts")?.as_array()?.iter();
                let is_rest = |workout: &&Value| workout.get("kind").is_some_and(|it| it == "rest");
                let workouts = workouts.filter(|workout| !is_rest(workout));
                let planning = Planning {
                    workouts: workouts.map(Workout::read).collect::<Option<_>>()?,
                    is_done: false,
                };
                days.insert(Day::parse(day.get("day")?.as_str()?)?, planning);
            }
        }
        Some(Days(days))
    }

    /// One part for each day, for Claude.
    pub fn say(&self, routine: &Routine, exercises: &Exercises) -> Vec<Part> {
        let days = self.0.iter().map(|(day, planning)| {
            let mut part = Part::new();
            part.set("day", *day).set("weekday", day.weekday());
            let workouts = planning.workouts.iter();
            let workouts: Vec<_> = workouts
                .map(|workout| workout.say(routine, exercises))
                .collect();
            let said: Said = match workouts.as_slice() {
                [] if planning.is_done => "nothing more".into(),
                [] => "rest".into(),
                _ => workouts.into(),
            };
            part.set("workouts", said);
            part
        });
        days.collect()
    }
}
