//! Lifts, worked out from their events. It is the part of `LiftSession` in packages/Store that says which sets were
//! done and when, and keeps to its words. What was skipped, dropped, changed or noted isn't worked out here.
//!
//! A lift can have two starts, one on each device. They are read together, by what `one_lift.rs` says.
use crate::{
    day::{Day, Moment},
    one_lift::{CountedLogs, Facts, Log},
    open::{Key, Seen},
    read::{Found, Reader},
};
use std::collections::{BTreeMap, BTreeSet};

/// A lift that is over and has a work set that was done.
pub(crate) struct Lift {
    pub id: Key,
    /// The ID of each start. Its workout in Health can have any of them.
    pub starts: BTreeSet<Key>,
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

impl Lift {
    /// Whether a workout in Health is saved as this lift.
    pub fn is_in(&self, workout: &Seen) -> bool {
        let id = workout.key("lift_session_id");
        id.is_some_and(|id| self.starts.contains(id))
    }
}

/// Every lift, the first one first.
pub(crate) fn lifts(reader: &Reader<'_>) -> Vec<Lift> {
    let facts = Facts::read(reader);
    let mut logs: BTreeMap<BTreeSet<Key>, Vec<Event>> = BTreeMap::new();
    for found in reader.all("lift_event") {
        if let Some(event) = Event::new(found) {
            let starts = facts.starts(&event.session);
            logs.entry(starts).or_default().push(event);
        }
    }
    let lifts = logs.into_iter().filter_map(|(starts, log)| {
        let answers = facts.sets(&starts);
        lift(starts, log, &answers)
    });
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

    fn done_at(&self) -> Option<Moment> {
        self.payload()?.moment("done_at")
    }
}

/// The lift as it was planned, by all of its starts.
#[derive(Default)]
struct Plan<'a> {
    exercises: Vec<(&'a Key, &'a Seen, Vec<Place>)>,
    /// The exercises and sets of a later start, with those of the first one that they are.
    same: BTreeMap<&'a Key, Key>,
}

impl<'a> Plan<'a> {
    /// The first set of an exercise is the first set of that exercise here, the second the second, and the same for the
    /// warm-ups. What only this plan has comes after the rest.
    fn add(&mut self, start: &'a Seen) {
        let other = start.list("exercises").iter();
        let other: Vec<_> = other
            .filter_map(|exercise| Some((exercise.key("id")?, exercise)))
            .collect();
        let mut taken: BTreeMap<&Key, Key> = BTreeMap::new();
        // The same exercise can have another place in the other plan.
        for is_same_slot in [true, false] {
            for (id, exercise) in &other {
                let slot = |exercise: &'a Seen| exercise.at("slot")?.key("id");
                let mine = self.exercises.iter().find(|(mine, about, _)| {
                    !taken.values().any(|key| key == *mine)
                        && about.key("exercise_id") == exercise.key("exercise_id")
                        && (!is_same_slot || slot(about) == slot(exercise))
                });
                if let Some((mine, ..)) = mine.filter(|_| !taken.contains_key(id)) {
                    taken.insert(id, (*mine).clone());
                }
            }
        }
        for (id, exercise) in other {
            let sets = exercise.list("sets").iter().filter_map(Place::new);
            let mine = taken.get(id);
            let mine = self.exercises.iter_mut().find(|(of, ..)| Some(*of) == mine);
            let Some((mine, _, places)) = mine else {
                self.exercises.push((id, exercise, sets.collect()));
                continue;
            };
            self.same.insert(id, mine.clone());
            let (warm_ups, work): (Vec<_>, Vec<_>) = sets.partition(|set| set.is_warmup);
            for (is_warmup, sets) in [(true, warm_ups), (false, work)] {
                let of_kind = places.iter().filter(|place| place.is_warmup == is_warmup);
                let ids: Vec<_> = of_kind.map(|place| place.id.clone()).collect();
                let mut ids = ids.into_iter();
                for set in sets {
                    match (ids.next(), set.id_in(exercise)) {
                        (Some(id), Some(other)) => _ = self.same.insert(other, id),
                        _ => insert(places, set),
                    }
                }
            }
        }
    }

    /// The ID that a set or an exercise has here. In another start it had its own.
    fn known<'b>(&'b self, id: &'b Key) -> &'b Key {
        self.same.get(id).unwrap_or(id)
    }

    fn places(&self) -> impl Iterator<Item = &Place> {
        self.exercises.iter().flat_map(|(_, _, places)| places)
    }

    /// The sets that come after each other in one exercise: the warm-ups, and then the work.
    fn rows(&self) -> Vec<Vec<Key>> {
        let exercises = self.exercises.iter();
        let rows = exercises.flat_map(|(_, _, places)| {
            [true, false].map(|is_warmup| {
                let of_kind = places.iter().filter(|place| place.is_warmup == is_warmup);
                of_kind.map(|place| place.id.clone()).collect()
            })
        });
        rows.collect()
    }

    fn place(&mut self, id: &Key) -> Option<&mut Place> {
        let mut places = self.exercises.iter_mut().flat_map(|(_, _, places)| places);
        places.find(|place| place.id == *id)
    }

    fn has(&self, id: &Key) -> bool {
        self.places().any(|place| place.id == *id)
    }

    /// The exercise that a set is in, by its place.
    fn exercise(&self, set: &Key) -> Option<usize> {
        let mut exercises = self.exercises.iter();
        exercises.position(|(_, _, places)| places.iter().any(|place| place.id == *set))
    }
}

/// A warm-up comes after the others, and before the work.
fn insert(places: &mut Vec<Place>, set: Place) {
    let end = if set.is_warmup {
        let last = places.iter().rposition(|place| place.is_warmup);
        last.map_or(0, |last| last + 1)
    } else {
        places.len()
    };
    places.insert(end, set);
}

/// A set of the plan, or one that was added, and the last thing that was logged for it.
struct Place {
    id: Key,
    is_warmup: bool,
    planned: Option<Weight>,
    done: Option<Logged>,
}

#[derive(Clone, Copy)]
struct Logged {
    weight: Option<Weight>,
    reps: Option<f64>,
    other_side: Option<f64>,
}

impl Logged {
    fn new(event: &Event) -> Option<Logged> {
        let done = event.payload()?;
        Some(Logged {
            weight: done.at("weight").and_then(Weight::new),
            reps: done.number("reps"),
            other_side: done.number("other_side_reps"),
        })
    }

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
    fn new(plan: &Seen) -> Option<Place> {
        Some(Place {
            id: plan.key("id")?.clone(),
            is_warmup: plan.word("role") == Some("warmup"),
            planned: plan.at("weight").and_then(Weight::new),
            done: None,
        })
    }

    /// Its ID as it is in the record, which lives longer.
    fn id_in<'a>(&self, exercise: &'a Seen) -> Option<&'a Key> {
        let mut ids = exercise.list("sets").iter().filter_map(|set| set.key("id"));
        ids.find(|id| **id == self.id)
    }

    fn log(&mut self, done: Logged) {
        self.done = Some(Logged {
            weight: done.weight.or(self.planned),
            ..done
        });
    }
}

fn keys(list: &[Seen]) -> impl Iterator<Item = &Key> {
    list.iter().filter_map(Seen::as_key)
}

/// `None` unless it is over, wasn't discarded, and has a work set that was done.
fn lift(
    ids: BTreeSet<Key>,
    mut log: Vec<Event>,
    answers: &[(BTreeSet<Key>, bool)],
) -> Option<Lift> {
    log.sort_by(|a, b| a.order.cmp(&b.order));
    let mut starts: Vec<&Event> = Vec::new();
    for event in log.iter().filter(|event| event.kind == "started") {
        if !starts.iter().any(|start| start.session == event.session) {
            starts.push(event);
        }
    }
    starts.sort_by_key(|start| (&start.at, &start.session));
    let started = starts.first()?;
    let first = started.payload()?;
    let mut day = first.day("day")?;
    let mut start = started.at.as_moment()?;
    let mut plan = Plan::default();
    for other in starts.iter().filter_map(|start| start.payload()) {
        plan.add(other);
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
    let logged = logs().filter_map(Event::set);
    let logged: BTreeSet<_> = logged.map(|set| plan.known(set).clone()).collect();
    for event in log.iter().filter(|event| event.kind == "set_added") {
        add_set(&mut plan, event, &logged);
    }

    // Which logs are one set, and where each counts.
    let taps = log.iter().filter(|event| event.kind == "set_logged");
    let taps = taps.filter_map(|event| {
        Some(Log {
            id: &event.id,
            device: &event.order.1,
            at: event.done_at().or(event.at.as_moment())?,
            set: plan.known(event.set()?).clone(),
        })
    });
    let taps: Vec<_> = taps.filter(|tap| plan.has(&tap.set)).collect();
    let counts = taps.iter().filter(|tap| !undone.contains(tap.id));
    let sets: Vec<_> = plan.places().map(|place| place.id.clone()).collect();
    let counted = CountedLogs::new(counts.cloned(), answers, &plan.rows());
    let homes = &counted.homes;
    // One set that was logged as two: what was done is in the log of the one that it is.
    let has_own = |home: &Key| {
        let mut own = taps.iter().filter(|tap| tap.set == *home);
        own.any(|tap| homes.get(tap.id) == Some(home))
    };
    let is_stray = |id: &Key, home: &Key| {
        let mut others = taps.iter().filter(|tap| tap.set != *home);
        others.any(|tap| tap.id == id) && has_own(home)
    };

    let mut results: BTreeMap<&Key, Logged> = BTreeMap::new();
    // What the person corrected counts, also when the other device logs the set as planned later, not knowing of it.
    let mut corrected: BTreeSet<&Key> = BTreeSet::new();
    let mut corrections: BTreeMap<&Key, Logged> = BTreeMap::new();
    for event in logs() {
        let (Some(done), Some(set)) = (Logged::new(event), event.set()) else {
            continue;
        };
        if event.kind == "set_logged" {
            let home = homes.get(&event.id);
            let counts = |home: &&Key| !corrected.contains(*home) && !is_stray(&event.id, home);
            if let Some(home) = home.filter(counts) {
                results.insert(home, done);
            }
            continue;
        }
        let shown = sets.iter().find(|id| *id == plan.known(set));
        let exercise = shown.and_then(|set| plan.exercise(set));
        let then = taps.iter().rev().filter(|tap| {
            let is_there = exercise.is_none() || plan.exercise(&tap.set) == exercise;
            Some(tap.at) == event.done_at() && is_there
        });
        let then: Vec<_> = then.collect();
        let same = then.iter().find(|tap| Some(&tap.set) == shown);
        let tap = same.or(then.first());
        // One more than planned is only there as long as its log is another set.
        let Some(set) = shown.or(tap.map(|tap| &tap.set)) else {
            continue;
        };
        let Some(tap) = tap else {
            results.insert(set, done);
            continue;
        };
        let home = homes.get(tap.id);
        if undone.contains(tap.id) {
            // It was taken back, and the set was done again.
            if !homes.values().any(|home| home == set) {
                results.insert(set, done);
                corrected.insert(set);
            }
        } else if let Some(home) = home {
            results.insert(home, done);
            corrected.insert(home);
        } else {
            corrections.insert(tap.id, done);
        }
    }
    for (set, done) in results {
        if let Some(place) = plan.place(set) {
            place.log(done);
        }
    }
    // The next open set, or one more than planned.
    for one in &counted.others {
        let events = one.iter().filter_map(|tap| {
            let event = log.iter().find(|event| event.id == *tap.id)?;
            let correction = corrections.get(tap.id).copied();
            Some((correction, Logged::new(event)?))
        });
        let events: Vec<_> = events.collect();
        let corrected = events.iter().rev().find_map(|(correction, _)| *correction);
        let done = corrected.or(events.last().map(|(_, done)| *done));
        let exercise = one.first().and_then(|tap| plan.exercise(&tap.set));
        let places = exercise.and_then(|index| plan.exercises.get_mut(index));
        if let (Some(done), Some(tap), Some((_, _, places))) = (done, one.first(), places) {
            place_other(places, tap, done);
        }
    }

    let (mut ends, mut fixed_end) = (BTreeMap::new(), None);
    let mut seen: Option<BTreeSet<&Key>> = None;
    for event in &log {
        let Some(payload) = event.payload() else {
            continue;
        };
        match event.kind {
            // Each start has its own end, so that nobody takes back one that they didn't know of.
            "finished" => {
                ends.insert(&event.session, payload.moment("ended_at"));
                fixed_end = None;
            }
            "resumed" => {
                ends.remove(&event.session);
                fixed_end = None;
            }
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
    // A set can arrive after the end that the other device gave it. Of a set that both logged, the last log has the time.
    let counts = taps.iter().filter(|tap| !undone.contains(tap.id));
    let times = counts.map(|tap| (homes.get(tap.id).unwrap_or(tap.id), tap.at));
    let times: BTreeMap<_, _> = times.collect();
    let end = ends.into_values().flatten().max()?;
    let end = end.max(times.into_values().max().unwrap_or(end));
    let end = fixed_end.unwrap_or(end).max(start);

    let mut exercises = Vec::new();
    for (_, exercise, places) in &plan.exercises {
        let about = About::new(exercise.at("rules"));
        let places = places.iter().filter(|place| !place.is_warmup);
        let sets = places.filter_map(|place| place.done.as_ref());
        let sets: Vec<_> = sets.map(|done| done.set(about.is_one_sided)).collect();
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
        id: started.session.clone(),
        starts: ids,
        day,
        start,
        end,
        pick: first.key("planned_session_id").cloned(),
        workout: first.key("workout_id").cloned(),
        exercises,
    })
}

/// A set that the person added, or one from a version that copied the sets of one lift into another.
fn add_set(plan: &mut Plan<'_>, event: &Event, logged: &BTreeSet<Key>) -> Option<()> {
    let payload = event.payload()?;
    let added = Place::new(payload.at("set")?)?;
    let exercise = plan.known(payload.key("exercise_id")?).clone();
    let is_there = plan.exercises.iter().any(|(id, ..)| **id == exercise);
    if !is_there || plan.has(&added.id) {
        return None;
    }
    if let Some(instead_of) = payload.key("instead_of") {
        // Taken back, so the set of the plan is open again.
        if !logged.contains(&added.id) {
            return None;
        }
        let instead_of = plan.known(instead_of).clone();
        let place = plan.place(&instead_of);
        if let Some(place) = place.filter(|_| !logged.contains(&instead_of)) {
            place.id = added.id;
            return None;
        }
    }
    let mut exercises = plan.exercises.iter_mut();
    let (_, _, places) = exercises.find(|(id, ..)| **id == exercise)?;
    places.push(added);
    Some(())
}

/// A log that was of another set than the one it was logged for.
fn place_other(places: &mut Vec<Place>, tap: &Log<'_>, done: Logged) {
    let old = places.iter().find(|place| place.id == tap.set);
    let Some((is_warmup, planned)) = old.map(|old| (old.is_warmup, old.planned)) else {
        return;
    };
    let mut open = places
        .iter_mut()
        .filter(|place| place.done.is_none() && place.is_warmup == is_warmup);
    if let Some(place) = open.next() {
        return place.log(done);
    }
    let mut more = Place {
        id: tap.id.clone(),
        is_warmup,
        planned,
        done: None,
    };
    more.log(done);
    insert(places, more);
}
