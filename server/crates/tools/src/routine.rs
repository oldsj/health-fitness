//! The person's own lift workouts. They typed the names, so an answer calls them "lift workout 1" and so on, in the
//! order that the app shows them.
use crate::{
    answer::Said,
    open::{Key, Seen, Typed},
    read::Reader,
};

pub(crate) struct Routine {
    pub workouts: Vec<LiftWorkout>,
}

pub(crate) struct LiftWorkout {
    pub id: Key,
    name: Option<Typed>,
    pub slots: Vec<Slot>,
}

/// One exercise's place in a workout.
pub(crate) struct Slot {
    pub exercise: Key,
    /// All of its work sets.
    pub sets: Option<usize>,
    pub low: Option<f64>,
    /// `None` if it is the same as `low`.
    pub high: Option<f64>,
    /// `low` and `high` are seconds, not reps.
    pub is_hold: bool,
}

/// What a lift workout is called in an answer, by its place.
pub(crate) fn label(place: usize) -> Said {
    Said::numbered("lift workout", place + 1)
}

impl Routine {
    /// The latest version counts.
    pub fn read(reader: &Reader<'_>) -> Routine {
        let versions = reader.all("routine_version");
        let latest = versions.into_iter().max_by(|a, b| {
            let number = |found: &crate::read::Found| found.body.key("number").cloned();
            (number(a), &a.made).cmp(&(number(b), &b.made))
        });
        let workouts = latest.iter().flat_map(|found| found.body.list("workouts"));
        let workouts = workouts.filter_map(|workout| {
            Some(LiftWorkout {
                id: workout.key("id")?.clone(),
                name: workout.typed("name").cloned(),
                slots: workout.list("slots").iter().filter_map(Slot::new).collect(),
            })
        });
        Routine {
            workouts: workouts.collect(),
        }
    }

    pub fn place(&self, workout: &Key) -> Option<usize> {
        self.workouts.iter().position(|it| it.id == *workout)
    }

    /// By the name of an answer, or by the whole name that the person typed.
    pub fn find(&self, name: &str) -> Option<&LiftWorkout> {
        let name = name.trim().to_lowercase();
        let number = name.strip_prefix("lift workout ").unwrap_or_default();
        let place = number
            .parse::<usize>()
            .ok()
            .and_then(|it| it.checked_sub(1));
        let typed = |workout: &&LiftWorkout| {
            let typed = workout.name.as_ref();
            typed.is_some_and(|typed| typed.is(&name))
        };
        let by_place = place.and_then(|place| self.workouts.get(place));
        by_place.or_else(|| self.workouts.iter().find(typed))
    }

    pub fn has(&self, exercise: &Key) -> bool {
        let mut slots = self.workouts.iter().flat_map(|workout| &workout.slots);
        slots.any(|slot| slot.exercise == *exercise)
    }
}

impl Slot {
    fn new(seen: &Seen) -> Option<Slot> {
        let target = seen.at("target");
        let number = |name| target.and_then(|target| target.number(name));
        // As `setCount` in packages/Core: the top set comes before the others, and the last one of a ramp after them.
        let sets = seen.at("scheme").and_then(Seen::case);
        let sets = sets.and_then(|(style, scheme)| {
            let sets = scheme.number("sets").map(|sets| sets as usize);
            match style {
                "straight" => sets,
                "top_backoff" => sets.map(|sets| sets + 1),
                _ => Some(scheme.list("percents").len() + 1),
            }
        });
        Some(Slot {
            exercise: seen.key("exercise_id")?.clone(),
            sets,
            low: number("low"),
            high: number("high"),
            is_hold: target.and_then(|target| target.flag("seconds")) == Some(true),
        })
    }
}
