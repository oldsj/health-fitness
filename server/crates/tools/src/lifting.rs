//! Lifts, worked out from their events. It is the part of `LiftSession` in packages/Store that says which sets were
//! done and when, and keeps to its words. What was skipped, dropped, changed or noted isn't worked out here.
use crate::{
    day::{Day, Moment},
    open::{Key, Seen},
    read::{Found, Reader},
};
use std::collections::{BTreeMap, BTreeSet};

/// A lift that is over and has a work set that was done.
pub(crate) struct Lift {
    pub id: Key,
    pub day: Day,
    pub start: Moment,
    /// The start, if the end isn't known.
    pub end: Moment,
    pub pick: Option<Key>,
    /// Which of the person's lift workouts it was.
    pub workout: Option<Key>,
    pub exercises: Vec<Exercise>,
}

/// One exercise of a lift, with the work sets that were done.
pub(crate) struct Exercise {
    pub exercise: Key,
    pub about: About,
    /// Its numbers are seconds, not reps.
    pub is_hold: bool,
    /// Light days set no best.
    pub is_light: bool,
    pub sets: Vec<Set>,
}

/// What an exercise is like.
#[derive(Clone)]
pub(crate) struct About {
    pub equipment: Option<&'static str>,
    pub muscles: Vec<&'static str>,
    is_one_sided: bool,
}

/// One set as it was logged.
#[derive(Clone, Copy)]
pub(crate) struct Set {
    pub weight: Option<Weight>,
    /// Of a one-sided exercise, those of the weaker side, and `None` until both sides are done.
    pub reps: Option<f64>,
}

/// As it was entered, never converted.
#[derive(Clone, Copy)]
pub(crate) struct Weight {
    pub milli: f64,
    pub is_kg: bool,
}

const KG_IN_A_POUND: f64 = 0.45359237;

impl Weight {
    fn new(seen: &Seen) -> Option<Weight> {
        Some(Weight {
            milli: seen.number("milli")?,
            is_kg: seen.word("unit")? == "kg",
        })
    }

    pub fn value(self) -> f64 {
        self.milli / 1000.0
    }

    /// To compare two of them.
    pub fn kg(self) -> f64 {
        if self.is_kg {
            self.value()
        } else {
            self.value() * KG_IN_A_POUND
        }
    }
}

impl About {
    fn new(rules: Option<&Seen>) -> About {
        let muscles = rules
            .map(|rules| rules.list("main_muscles"))
            .unwrap_or_default();
        About {
            equipment: rules.and_then(|rules| rules.word("equipment")),
            muscles: muscles.iter().filter_map(Seen::as_word).collect(),
            is_one_sided: rules.and_then(|rules| rules.flag("one_sided")) == Some(true),
        }
    }
}

/// Every lift, the first one first.
pub(crate) fn lifts(reader: &Reader<'_>) -> Vec<Lift> {
    let mut logs: BTreeMap<Key, Vec<Event>> = BTreeMap::new();
    for found in reader.all("lift_event") {
        if let Some(event) = Event::new(found) {
            logs.entry(event.session.clone()).or_default().push(event);
        }
    }
    let lifts = logs.into_iter().filter_map(|(id, log)| lift(id, log));
    let mut lifts: Vec<_> = lifts.collect();
    lifts.sort_by(|a, b| (a.start, &a.id).cmp(&(b.start, &b.id)));
    lifts
}

struct Event {
    session: Key,
    order: (Key, Key, Key),
    id: Key,
    at: Key,
    kind: &'static str,
    body: Seen,
}

impl Event {
    fn new(found: Found) -> Option<Event> {
        let (at, device, id) = found.made;
        let Seen::Case(kind, body) = found.body else {
            return None;
        };
        Some(Event {
            session: body.key("session_id")?.clone(),
            order: (body.key("counter")?.clone(), device, id.clone()),
            id,
            at,
            kind,
            body: *body,
        })
    }

    fn payload(&self) -> Option<&Seen> {
        self.body.at("payload")
    }

    fn is_log(&self) -> bool {
        self.kind == "set_logged" || self.kind == "set_edited"
    }

    fn set(&self) -> Option<&Key> {
        self.payload()?.key("set_id")
    }
}

/// A set of the plan, or one that was added, and the last thing that was logged for it.
struct Place {
    id: Key,
    exercise: Key,
    is_warmup: bool,
    planned: Option<Weight>,
    done: Option<Logged>,
    /// A correction counts, also when the other device logs the set as planned later, not knowing of it.
    is_corrected: bool,
}

struct Logged {
    weight: Option<Weight>,
    reps: Option<f64>,
    other_side: Option<f64>,
}

impl Logged {
    fn set(&self, is_one_sided: bool) -> Set {
        let reps = if is_one_sided {
            self.reps.zip(self.other_side).map(|(a, b)| a.min(b))
        } else {
            self.reps
        };
        Set {
            weight: self.weight,
            reps,
        }
    }
}

impl Place {
    fn new(exercise: &Key, plan: &Seen) -> Option<Place> {
        Some(Place {
            id: plan.key("id")?.clone(),
            exercise: exercise.clone(),
            is_warmup: plan.word("role") == Some("warmup"),
            planned: plan.at("weight").and_then(Weight::new),
            done: None,
            is_corrected: false,
        })
    }
}

fn keys(list: &[Seen]) -> impl Iterator<Item = &Key> {
    list.iter().filter_map(Seen::as_key)
}

/// Second logs of a set that say nothing about it: the person did the next one, and tapped on both devices while one of
/// them still showed this one.
fn echoes<'a>(logs: impl Iterator<Item = &'a Event>, places: &[Place]) -> BTreeSet<&'a Key> {
    let mut taps: BTreeMap<_, Vec<_>> = BTreeMap::new();
    for event in logs.filter(|event| event.kind == "set_logged") {
        let done_at = event.payload().and_then(|done| done.moment("done_at"));
        if let (Some(set), Some(at)) = (event.set(), done_at.or(event.at.as_moment())) {
            let tap = (at, &event.id, &event.order.1);
            taps.entry(set).or_default().push(tap);
        }
    }
    taps.values_mut().for_each(|taps| taps.sort());
    let exercise = |set: &Key| {
        let place = places.iter().find(|place| place.id == *set);
        place.map(|place| &place.exercise)
    };
    let is_one_set = |a: Moment, b: Moment| a.minutes_since(b).abs() < 1.0;
    let firsts = taps
        .iter()
        .filter_map(|(set, taps)| Some((*set, *taps.first()?)));
    let firsts: Vec<_> = firsts.collect();
    let mut echoes = BTreeSet::new();
    for (set, own) in &taps {
        let Some((first, later)) = own.split_first() else {
            continue;
        };
        for (at, event, device) in later.iter().filter(|tap| !is_one_set(first.0, tap.0)) {
            let is_counted_there = firsts.iter().any(|(other, tap)| {
                let is_beside = other != set && exercise(other) == exercise(set);
                is_beside && tap.2 != *device && is_one_set(tap.0, *at)
            });
            if is_counted_there && exercise(set).is_some() {
                echoes.insert(*event);
            }
        }
    }
    echoes
}

/// `None` unless it is over, wasn't discarded, and has a work set that was done.
fn lift(id: Key, mut log: Vec<Event>) -> Option<Lift> {
    log.sort_by(|a, b| a.order.cmp(&b.order));
    let started = log.iter().find(|event| event.kind == "started")?;
    let plan = started.payload()?;
    let mut day = plan.day("day")?;
    let mut start = started.at.as_moment()?;

    let mut places = Vec::new();
    for exercise in plan.list("exercises") {
        let Some(id) = exercise.key("id") else {
            continue;
        };
        places.extend(
            exercise
                .list("sets")
                .iter()
                .filter_map(|set| Place::new(id, set)),
        );
    }

    // What was taken back, and which sets are logged, whatever the order.
    let reopened = log.iter().filter(|event| event.kind == "set_reopened");
    let undone: BTreeSet<_> = reopened
        .filter_map(Event::payload)
        .flat_map(|payload| keys(payload.list("undoes")))
        .collect();
    let logs = || {
        log.iter()
            .filter(|event| event.is_log() && !undone.contains(&event.id))
    };
    let logged: BTreeSet<_> = logs().filter_map(Event::set).collect();

    for event in log.iter().filter(|event| event.kind == "set_added") {
        let Some((payload, set)) = event.payload().and_then(|p| Some((p, p.at("set")?))) else {
            continue;
        };
        let Some(added) = payload
            .key("exercise_id")
            .and_then(|id| Place::new(id, set))
        else {
            continue;
        };
        if places.iter().any(|place| place.id == added.id) {
            continue;
        }
        if let Some(instead_of) = payload.key("instead_of") {
            // Taken back, so the set of the plan is open again.
            if !logged.contains(&added.id) {
                continue;
            }
            let mut planned = places.iter_mut().filter(|_| !logged.contains(instead_of));
            if let Some(place) = planned.find(|place| place.id == *instead_of) {
                place.id = added.id;
                continue;
            }
        }
        places.push(added);
    }

    let echoes = echoes(logs(), &places);
    for event in logs().filter(|event| !echoes.contains(&event.id)) {
        let Some(done) = event.payload() else {
            continue;
        };
        let place = places
            .iter_mut()
            .find(|place| Some(&place.id) == event.set());
        let is_correction = event.kind == "set_edited";
        if let Some(place) = place.filter(|place| is_correction || !place.is_corrected) {
            place.is_corrected = is_correction;
            place.done = Some(Logged {
                weight: done.at("weight").and_then(Weight::new).or(place.planned),
                reps: done.number("reps"),
                other_side: done.number("other_side_reps"),
            });
        }
    }

    let (mut end, mut fixed_end) = (None, None);
    let mut seen: Option<BTreeSet<&Key>> = None;
    for event in &log {
        let Some(payload) = event.payload() else {
            continue;
        };
        match event.kind {
            "finished" => (end, fixed_end) = (payload.moment("ended_at"), None),
            "resumed" => (end, fixed_end) = (None, None),
            "details_changed" => {
                start = payload.moment("started_at").unwrap_or(start);
                day = payload.day("day").unwrap_or(day);
                fixed_end = payload.moment("ended_at").or(fixed_end);
            }
            "discarded" => seen
                .get_or_insert_default()
                .extend(keys(payload.list("seen"))),
            "kept" => seen = None,
            _ => {}
        }
    }
    // Discarded on one device, but not if there is a set that the person didn't see there.
    if seen.is_some_and(|seen| logs().all(|event| seen.contains(&event.id))) {
        return None;
    }
    let end = fixed_end.unwrap_or(end?).max(start);

    let mut exercises = Vec::new();
    for exercise in plan.list("exercises") {
        let about = About::new(exercise.at("rules"));
        let of_it =
            |place: &&Place| Some(&place.exercise) == exercise.key("id") && !place.is_warmup;
        let sets = places
            .iter()
            .filter(of_it)
            .filter_map(|place| place.done.as_ref());
        let sets = sets.map(|done| done.set(about.is_one_sided));
        let sets: Vec<_> = sets.collect();
        let Some(id) = exercise.key("exercise_id").filter(|_| !sets.is_empty()) else {
            continue;
        };
        let target = exercise.at("slot").and_then(|slot| slot.at("target"));
        exercises.push(Exercise {
            exercise: id.clone(),
            about,
            is_hold: target.and_then(|target| target.flag("seconds")) == Some(true),
            is_light: exercise.flag("light") == Some(true),
            sets,
        });
    }
    (!exercises.is_empty()).then(|| Lift {
        id,
        day,
        start,
        end,
        pick: plan.key("planned_session_id").cloned(),
        workout: plan.key("workout_id").cloned(),
        exercises,
    })
}
