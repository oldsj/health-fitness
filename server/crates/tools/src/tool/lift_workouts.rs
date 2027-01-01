//! What is in each of the person's lift workouts.
use crate::{
    Asked, Tool, Wrong,
    answer::{Answer, Part},
    exercises::Exercises,
    lifting,
    routine::{self, Routine, Slot},
};

pub(crate) const TOOL: Tool = Tool {
    name: "lift_workouts",
    about: "The person's own lift workouts: the exercises and sets in each, and when it was last done. Look here before \
        you propose a change to a lift. They are called \"lift workout 1\" and so on, because the person typed the real \
        names. The app picks which one is due, usually the one that was done longest ago. `other_exercises` are in \
        none of them, and can take the place of one. There are no weights here: the app sets them.",
    kinds: &["exercise", "lift_event", "routine_version"],
    groups: &[],
    needs: None,
    takes: &[],
    tell,
};

/// The most of a kind in an answer.
const WORKOUTS: usize = 12;
const OTHERS: usize = 60;

fn tell(asked: &Asked<'_>) -> Result<Answer, Wrong> {
    let reader = &asked.reader;
    let (routine, exercises) = (Routine::read(reader), Exercises::with_known(reader));
    let lifts = lifting::lifts(reader);
    let workouts = routine.workouts.iter().enumerate().map(|(place, workout)| {
        let mut part = Part::new();
        part.set("name", routine::label(place));
        let times = lifts
            .iter()
            .filter(|lift| lift.workout.as_ref() == Some(&workout.id));
        part.maybe("last_done", times.map(|lift| lift.day).max());
        let slots = workout.slots.iter().map(|slot| said(slot, &exercises));
        part.set("exercises", slots.collect::<Vec<_>>());
        part
    });
    let workouts: Vec<_> = workouts.collect();
    let others = exercises.offered();
    let mut others: Vec<_> = others
        .filter(|(id, _)| !routine.has(id))
        .map(|(_, label)| label)
        .collect();
    others.sort();
    let more = others.len().saturating_sub(OTHERS);
    others.truncate(OTHERS);
    let mut head = Part::new();
    head.set("other_exercises", others)
        .count("other_exercises_left_out", more);
    Ok(Answer::new(head).list("workouts", workouts, WORKOUTS))
}

fn said(slot: &Slot, exercises: &Exercises) -> Part {
    let mut part = Part::new();
    part.set("exercise", exercises.label(&slot.exercise))
        .maybe("sets", slot.sets);
    let (one, from, to) = if slot.is_hold {
        ("seconds", "seconds_from", "seconds_to")
    } else {
        ("reps", "reps_from", "reps_to")
    };
    match (slot.low, slot.high) {
        (Some(low), Some(high)) if high > low => part.set(from, low).set(to, high),
        (low, _) => part.maybe(one, low),
    };
    part
}
