//! `propose_changes`: single changes to the plan as it stands, or to the proposal that waits.
use super::{
    KIND_WORDS, KM, LIFT_WORKOUT, MILES, MINUTES, RACE, Refusal, SESSION, World, field, has_room,
    kind, length, no,
    plan::{Days, Length, OtherExercise, Workout},
    put, read,
};
use crate::{
    day::Day,
    exercises::{Label, Meant},
    input::{Field, Input, Takes},
    open::Key,
    picks,
};
use serde_json::Value;

const CHANGES: &[&str] = &[
    "move",
    "swap_days",
    "replace",
    "add",
    "easier",
    "shorter",
    "take_off",
    "other_lift_workout",
    "swap_exercise",
    "leave_out_exercise",
    "set_count",
];

pub(super) const FIELDS: &[Field] = &[
    field!(
        needed "change",
        Takes::Word(CHANGES),
        "What to do. `move`: a workout goes to `to_day`. `swap_days`: everything on `day` and on `to_day` changes \
         places. `replace`: another kind (`new_workout`) or another length. `add`: one more workout (`new_workout`). \
         `easier`: a quality run becomes an easy one, a lift its short version. `shorter`: a new length that is less, \
         or for a lift its short version. `take_off`: the workout goes, and an empty day is a day off. \
         `other_lift_workout`: another of the person's lift workouts (`lift_workout`). `swap_exercise`: `new_exercise` \
         takes the place of `exercise`. `leave_out_exercise`: the lift goes without `exercise`. `set_count`: \
         `exercise` gets this many `sets`."
    ),
    field!(
        needed "day",
        Takes::Day,
        "The date of the workout that changes, as `week` has it, such as 2026-03-04. For an exercise it is the day of \
         the lift."
    ),
    field!(
        "workout",
        Takes::Word(&[
            "easy run",
            "quality run",
            "long run",
            "run",
            "ride",
            "walk",
            "lift"
        ]),
        "Which workout on `day` is meant. Only needed if the day has two."
    ),
    field!(
        "to_day",
        Takes::Day,
        "For `move` and `swap_days`: the other date, today or later."
    ),
    field!(
        "new_workout",
        Takes::Word(KIND_WORDS),
        "For `add` and `replace`: the kind of the new workout."
    ),
    SESSION,
    MINUTES,
    KM,
    MILES,
    LIFT_WORKOUT,
    field!(
        "exercise",
        Takes::Text(100),
        "The exercise that changes, by its name in `lift_workouts`, such as \"Squat\"."
    ),
    field!(
        "new_exercise",
        Takes::Text(100),
        "For `swap_exercise`: the one to do instead, by its name in `lift_workouts`, such as \"Front squat\"."
    ),
    field!(
        "sets",
        Takes::Whole(1, 10),
        "For `set_count`: how many sets, from 1 to 10. Warm-up sets don't count."
    ),
];

/// The fields that each change can have, besides `change`, `day` and `workout`.
fn takes(change: &str) -> &'static [&'static str] {
    match change {
        "move" | "swap_days" => &["to_day"],
        "replace" | "add" => &[
            "new_workout",
            "session",
            "minutes",
            "km",
            "miles",
            "lift_workout",
        ],
        "shorter" => &["minutes", "km", "miles"],
        "other_lift_workout" => &["lift_workout"],
        "swap_exercise" => &["exercise", "new_exercise", "lift_workout"],
        "leave_out_exercise" => &["exercise", "lift_workout"],
        "set_count" => &["exercise", "sets", "lift_workout"],
        _ => &[],
    }
}

/// Where a workout is: its day, and its place there.
type At = (Day, usize);

impl World {
    /// One entry of `propose_changes`.
    pub(super) fn change(&self, days: &mut Days, item: &Value) -> Result<(), Refusal> {
        let (input, steps) = read(FIELDS, item)?;
        let (Some(change), Some(day)) = (input.word("change"), input.day("day")) else {
            return no("Each entry has a `change` and a `day`.");
        };
        let taken = takes(change);
        let names = FIELDS.iter().map(|field| field.name).skip(3);
        if names
            .into_iter()
            .any(|name| input.has(name) && !taken.contains(&name))
        {
            return no("There is a field that doesn't go with this `change`.");
        }
        if !steps.is_empty() && !matches!(change, "replace" | "add") {
            return no("Only `replace` and `add` take `steps`.");
        }
        self.is_open(day)?;
        match change {
            "add" => {
                let Some(word) = input.word("new_workout") else {
                    return no("`add` needs `new_workout`.");
                };
                let mut new = self.workout(kind(word), &input, steps, None)?;
                new.is_light = self.is_light(day, new.kind);
                self.has_no_race(days, day)?;
                put(self.on(days, day)?, new)
            }
            "swap_days" => self.swap_days(days, day, &input),
            "move" => {
                let to = self.to(&input, day)?;
                let at = self.find(days, day, &input)?;
                if to == at.0 {
                    return no("It is on that day already.");
                }
                self.has_no_race(days, to)?;
                let mut moved = self.at(days, at)?.clone();
                moved.from = moved.from.or(Some(at.0)).filter(|from| *from != to);
                put(self.on(days, to)?, moved)?;
                self.take_off(days, at)
            }
            "take_off" => {
                let at = self.find(days, day, &input)?;
                self.take_off(days, at)
            }
            "replace" => {
                let at = self.find(days, day, &input)?;
                let old = self.at(days, at)?.clone();
                let new = input.word("new_workout").map(kind);
                let kind = new.unwrap_or(old.kind);
                let mut new = self.workout(kind, &input, steps, Some(&old))?;
                new.from = old.from;
                // Also after it was something else for a while, or moved here.
                new.is_light = self.is_light(at.0, kind)
                    || old.from.is_some_and(|from| self.is_light(from, kind));
                if kind == old.kind {
                    new.session = new.session.or(old.session);
                    new.exercises = old.exercises;
                    new.is_light |= old.is_light;
                }
                self.take_off(days, at)?;
                let planning = self.on(days, at.0)?;
                has_room(planning, new.kind)?;
                planning
                    .workouts
                    .insert(at.1.min(planning.workouts.len()), new);
                Ok(())
            }
            "easier" | "shorter" => {
                let at = self.find(days, day, &input)?;
                let mut workout = self.at(days, at)?.clone();
                smaller(&mut workout, change == "easier", length(&input)?)?;
                self.take_off(days, at)?;
                let planning = self.on(days, at.0)?;
                has_room(planning, workout.kind)?;
                planning
                    .workouts
                    .insert(at.1.min(planning.workouts.len()), workout);
                Ok(())
            }
            "other_lift_workout" => {
                let Some(lift) = self.lift(&input)? else {
                    return no(
                        "Say which with `lift_workout`, such as \"lift workout 2\" from `lift_workouts`.",
                    );
                };
                let at = self.find_lift(days, day, &input)?;
                let workout = self.at(days, at)?;
                workout.lift = Some(lift);
                // They were meant for the other one.
                workout.exercises.clear();
                Ok(())
            }
            _ => self.exercise(days, day, change, &input),
        }
    }

    fn to(&self, input: &Input, day: Day) -> Result<Day, Refusal> {
        match input.day("to_day") {
            Some(to) if to != day => self.is_open(to).map(|()| to),
            Some(_) => no("`day` and `to_day` are the same."),
            None => no("Say where to with `to_day`."),
        }
    }

    /// The day as it is by now. Only a day that somebody planned can change.
    fn on<'a>(&self, days: &'a mut Days, day: Day) -> Result<&'a mut super::Planning, Refusal> {
        match days.0.get_mut(&day) {
            Some(planning) => Ok(planning),
            None if day > self.rest.end() => no(
                "The app hasn't planned that week yet. Use `propose_week` for days after this week.",
            ),
            None => no(
                "What the app has for that day isn't known here, so it can't be changed from here. The person \
                looks in the Training app.",
            ),
        }
    }

    fn at<'a>(&self, days: &'a mut Days, at: At) -> Result<&'a mut Workout, Refusal> {
        let workout = self.on(days, at.0)?.workouts.get_mut(at.1);
        workout.map_or_else(|| no(NOT_THERE), Ok)
    }

    fn has_no_race(&self, days: &mut Days, day: Day) -> Result<(), Refusal> {
        let planning = self.on(days, day)?;
        if planning.workouts.iter().any(|it| it.kind == "race") {
            return no(RACE);
        }
        Ok(())
    }

    /// The workout that is meant. One that a change before this one moved is found by the day it came from too.
    fn find(&self, days: &mut Days, day: Day, input: &Input) -> Result<At, Refusal> {
        let word = input.word("workout");
        let fits = |workout: &Workout| match word {
            None => true,
            Some("run") => picks::activity(workout.kind) == "run",
            Some(word) => workout.kind == kind(word),
        };
        let mut found: Vec<At> = Vec::new();
        if let Some(planning) = days.0.get(&day) {
            let places = planning.workouts.iter().enumerate();
            found.extend(
                places
                    .filter(|(_, it)| fits(it))
                    .map(|(place, _)| (day, place)),
            );
        }
        if found.is_empty() {
            for (on, planning) in &days.0 {
                let places = planning.workouts.iter().enumerate();
                let moved = places.filter(|(_, it)| it.from == Some(day) && fits(it));
                found.extend(moved.map(|(place, _)| (*on, place)));
            }
        }
        match found.as_slice() {
            [] => {
                // Says so if nobody knows the day.
                self.on(days, day)?;
                no(NOT_THERE)
            }
            [at] => {
                self.is_open(at.0)?;
                if self.at(days, *at)?.kind == "race" {
                    return no(RACE);
                }
                Ok(*at)
            }
            _ => no("There are two workouts on that day. Say which one with `workout`."),
        }
    }

    fn find_lift(&self, days: &mut Days, day: Day, input: &Input) -> Result<At, Refusal> {
        let is_lift = |workout: &Workout| workout.kind == "lift";
        let places = days.0.get(&day).map(|planning| planning.workouts.iter());
        if let Some(place) = places.and_then(|mut places| places.position(is_lift)) {
            self.is_open(day)?;
            return Ok((day, place));
        }
        for (on, planning) in &days.0 {
            let mut places = planning.workouts.iter();
            if let Some(place) = places.position(|it| is_lift(it) && it.from == Some(day)) {
                self.is_open(*on)?;
                return Ok((*on, place));
            }
        }
        let at = self.find(days, day, input)?;
        if is_lift(self.at(days, at)?) {
            Ok(at)
        } else {
            no("There is no lift on that day.")
        }
    }

    fn take_off(&self, days: &mut Days, (day, place): At) -> Result<(), Refusal> {
        let planning = self.on(days, day)?;
        if place < planning.workouts.len() {
            planning.workouts.remove(place);
        }
        Ok(())
    }

    fn swap_days(&self, days: &mut Days, day: Day, input: &Input) -> Result<(), Refusal> {
        let to = self.to(input, day)?;
        self.has_no_race(days, day)?;
        self.has_no_race(days, to)?;
        if self.on(days, day)?.is_done || self.on(days, to)?.is_done {
            return no(super::DONE);
        }
        let mut first = std::mem::take(&mut self.on(days, day)?.workouts);
        let mut second = std::mem::take(&mut self.on(days, to)?.workouts);
        for (workouts, from, to) in [(&mut first, day, to), (&mut second, to, day)] {
            for workout in workouts {
                workout.from = workout.from.or(Some(from)).filter(|from| *from != to);
            }
        }
        self.on(days, day)?.workouts = second;
        self.on(days, to)?.workouts = first;
        Ok(())
    }

    /// Another exercise, one less, or another number of sets.
    fn exercise(
        &self,
        days: &mut Days,
        day: Day,
        change: &str,
        input: &Input,
    ) -> Result<(), Refusal> {
        let Some(name) = input.text("exercise") else {
            return no("Say which `exercise`, by its name in `lift_workouts`.");
        };
        let at = self.find_lift(days, day, input)?;
        let lift = self.lift(input)?;
        let workout = self.at(days, at)?;
        if let Some(lift) = lift {
            if workout.lift.as_ref().is_some_and(|it| *it != lift) || workout.lift.is_none() {
                workout.exercises.clear();
            }
            workout.lift = Some(lift);
        }
        let exercise = self.one(name)?;
        // One that already took the place of another one is still that other one's place.
        let place = workout
            .exercises
            .iter()
            .position(|other| other.exercise == exercise || other.new.as_ref() == Some(&exercise));
        let is_there = place.is_some()
            || match &workout.lift {
                Some(lift) => {
                    let mut lifts = self.routine.workouts.iter().filter(|it| it.id == *lift);
                    lifts.any(|lift| lift.slots.iter().any(|slot| slot.exercise == exercise))
                }
                None => self.routine.has(&exercise),
            };
        if !is_there {
            return no("That exercise isn't in the lift. `lift_workouts` has what is.");
        }
        let place = place.unwrap_or_else(|| {
            workout.exercises.push(OtherExercise {
                exercise,
                new: None,
                sets: None,
                is_left_out: false,
            });
            workout.exercises.len() - 1
        });
        let Some(other) = workout.exercises.get_mut(place) else {
            return no(NOT_THERE);
        };
        match change {
            "swap_exercise" => {
                let Some(name) = input.text("new_exercise") else {
                    return no("Say which one to do instead with `new_exercise`.");
                };
                let new = self.one(name)?;
                if !self.exercises.can_be_offered(&new) {
                    return no("The person put that exercise away. Take another one.");
                }
                other.is_left_out = false;
                other.new = Some(new).filter(|new| *new != other.exercise);
            }
            "leave_out_exercise" => {
                (other.new, other.sets, other.is_left_out) = (None, None, true);
            }
            _ => {
                let Some(sets) = input.whole("sets") else {
                    return no("Say how many with `sets`, from 1 to 10.");
                };
                (other.sets, other.is_left_out) = (Some(sets), false);
            }
        }
        // Back to what it was.
        let is_same = |it: &OtherExercise| it.new.is_none() && it.sets.is_none() && !it.is_left_out;
        workout.exercises.retain(|other| !is_same(other));
        Ok(())
    }

    /// The exercise that a name means. A name that somebody typed is never said back.
    fn one(&self, name: &str) -> Result<Key, Refusal> {
        match self.exercises.find(name) {
            Meant::One(id) => Ok(id),
            Meant::OneOf(labels) => {
                let labels: Vec<String> = labels.into_iter().take(8).map(Label::text).collect();
                Err(Refusal(format!(
                    "That could be several exercises: {}. Say which one.",
                    labels.join(", ")
                )))
            }
            Meant::Nothing(_) => no(
                "The app doesn't know that exercise. `lift_workouts` has the names that it knows.",
            ),
        }
    }
}

const NOT_THERE: &str = "Nothing like that is planned on that day. Look at `week` again.";

/// Less of the same workout.
fn smaller(workout: &mut Workout, is_easier: bool, new: Option<Length>) -> Result<(), Refusal> {
    if workout.kind == "lift" {
        if new.is_some() {
            return no("A lift has no length here. Without one it gets the app's short version.");
        }
        if workout.is_short {
            return no("It is the short version already.");
        }
        workout.is_short = true;
        return Ok(());
    }
    if is_easier {
        if workout.kind != "run_quality" {
            return no("That one is easy already. Use `shorter` with a length to make it less.");
        }
        if !workout.steps.is_empty() {
            return no("That run has its own steps. Use `replace` with an easy run and a length.");
        }
        (workout.kind, workout.session) = ("run_easy", None);
        return Ok(());
    }
    let is_less = match new {
        None => return no("Say how long it should be, with one of `minutes`, `km` or `miles`."),
        Some(Length::Seconds(new)) => workout.seconds.is_none_or(|old| new < old),
        Some(Length::Far(new)) => workout
            .distance
            .is_none_or(|old| new.meters() < old.meters()),
    };
    if !is_less {
        return no("That isn't shorter than it is now. Use `replace` for a longer one.");
    }
    workout.steps.clear();
    workout.set_length(new);
    Ok(())
}
