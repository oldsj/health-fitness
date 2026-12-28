//! What was done: the workouts from Health and our own recordings, each once.
use crate::{
    day::{Day, Moment},
    lifting::Lift,
    open::{Key, Seen},
    read::{Found, Reader},
};
use std::collections::BTreeMap;

struct Workout {
    body: Seen,
    kind: &'static str,
    day: Day,
    start: Moment,
    end: Moment,
    was_race: bool,
    wrong_distance: bool,
    left_out: bool,
}

/// Every workout from Health that counts, with what the person said about it.
pub(crate) struct Workouts(Vec<Workout>);

pub(crate) struct Run {
    pub day: Day,
    pub start: Moment,
    /// Without the pauses, if that is known.
    pub seconds: f64,
    /// `None` if nothing measured it.
    pub km: Option<f64>,
    /// `easy`, `quality`, `long` or `race`, if anybody said so.
    pub kind: Option<&'static str>,
    pub is_indoor: Option<bool>,
    pub heart_rate: Option<f64>,
    pub effort: Option<f64>,
    /// How our own recording ended, if it wasn't at its end.
    pub ended: Option<&'static str>,
    /// The pick it was started from.
    pub pick: Option<Key>,
}

/// Any workout, for the days of a week.
pub(crate) struct Done {
    pub day: Day,
    pub start: Moment,
    /// `run`, `lift`, `ride`, `walk`, or `other` for another sport.
    pub what: &'static str,
    pub run: Option<Run>,
    pub minutes: Option<f64>,
    pub km: Option<f64>,
    pub pick: Option<Key>,
    /// Health has it, or our own recorder. Only these say from when to when it is known what was done: a lift
    /// that was logged or came from a file says nothing about the runs around it.
    pub is_recorded: bool,
}

/// Two recordings of one workout overlap by at least half of the shorter one.
fn are_one(a: (Moment, Moment), b: (Moment, Moment)) -> bool {
    let both = a.1.min(b.1).minutes_since(a.0.max(b.0));
    let shorter = a.1.minutes_since(a.0).min(b.1.minutes_since(b.0));
    both > 0.0 && both >= shorter / 2.0
}

/// Faster than 2.5 minutes a km is a wrong recording, such as a car ride. `Run` in packages/Core has the same.
fn can_be_run(km: f64, minutes: f64) -> bool {
    minutes <= 0.0 || minutes >= km * 2.5
}

impl Workouts {
    pub fn read(reader: &Reader<'_>) -> Workouts {
        let all = reader.all("workout");
        // The latest reply about a workout, or about a copy of it, counts. Which copy counts can change.
        let mut copies: BTreeMap<&Key, &Key> = BTreeMap::new();
        for found in &all {
            let original = found.body.key("group_id").unwrap_or(&found.id);
            let counts = found.body.flag("counts") == Some(true);
            copies.insert(&found.id, if counts { &found.id } else { original });
        }
        let mut answers = reader.all("answer");
        answers.sort_by(|a, b| a.made.cmp(&b.made));
        let said = |question: &str, id: &Key| {
            let replies = answers
                .iter()
                .rev()
                .filter_map(|found| found.body.at(question));
            let mut about = replies.filter(|reply| {
                let workout = reply.key("workout_uuid");
                workout.is_some_and(|workout| copies.get(workout) == Some(&id))
            });
            about.next().and_then(|reply| reply.flag("value")) == Some(true)
        };
        let counted = all.iter().filter_map(|found| {
            let body = &found.body;
            if body.flag("counts") != Some(true) {
                return None;
            }
            Some((
                body.word("type")?,
                body.day("day")?,
                body.moment("started_at")?,
                body.moment("ended_at")?,
                said("was_race", &found.id),
                said("wrong_distance", &found.id),
                said("left_out", &found.id),
            ))
            .map(|about| (found.id.clone(), about))
        });
        let about: BTreeMap<_, _> = counted.collect();
        let workouts = all.into_iter().filter_map(|Found { id, body, .. }| {
            let (kind, day, start, end, was_race, wrong_distance, left_out) = *about.get(&id)?;
            Some(Workout {
                body,
                kind,
                day,
                start,
                end,
                was_race,
                wrong_distance,
                left_out,
            })
        });
        Workouts(workouts.collect())
    }

    /// Every run, the first one first.
    pub fn runs(&self, reader: &Reader<'_>) -> Vec<Run> {
        let recorded = reader.all("run_session");
        let mut recorded: Vec<_> = recorded.iter().filter_map(Recorded::new).collect();
        let mut runs = Vec::new();
        for workout in self.0.iter().filter(|workout| workout.kind == "run") {
            let time = (workout.start, workout.end);
            let place = recorded.iter().position(|run| are_one(run.time, time));
            let ours = place.map(|place| recorded.swap_remove(place));
            if workout.left_out {
                continue;
            }
            let body = &workout.body;
            let effort = body.number("effort");
            let ours = ours.as_ref();
            let pick = body.key("planned_session_id");
            let minutes = body
                .number("active_min")
                .unwrap_or(workout.end.minutes_since(workout.start));
            let km = body
                .number("km")
                .or(ours.and_then(|run| run.body.number("km")));
            runs.push(Run {
                day: workout.day,
                start: workout.start,
                seconds: minutes * 60.0,
                km: km.filter(|km| {
                    !workout.wrong_distance && (workout.was_race || can_be_run(*km, minutes))
                }),
                kind: if workout.was_race {
                    Some("race")
                } else {
                    body.word("run_class")
                },
                is_indoor: body.flag("indoor"),
                heart_rate: body.number("avg_hr"),
                // `default` is a stand-in for one that nobody gave.
                effort: effort.filter(|_| body.word("effort_source") != Some("default")),
                ended: ours.and_then(Recorded::ended),
                pick: pick
                    .or(ours.and_then(|run| run.body.key("pick_id")))
                    .cloned(),
            });
        }
        // Ours counts from its end on, also if Health doesn't have it yet or never gets it.
        for run in &recorded {
            runs.push(Run {
                day: run.day,
                start: run.time.0,
                seconds: run.seconds,
                km: run
                    .body
                    .number("km")
                    .filter(|km| can_be_run(*km, run.seconds / 60.0)),
                kind: None,
                is_indoor: run.body.flag("indoor"),
                heart_rate: None,
                effort: None,
                ended: run.ended(),
                pick: run.body.key("pick_id").cloned(),
            });
        }
        runs.sort_by_key(|run| (run.day, run.start));
        runs
    }

    /// Everything that was done, the first one first.
    pub fn all(&self, reader: &Reader<'_>, lifts: &[Lift]) -> Vec<Done> {
        let runs = self.runs(reader).into_iter().map(|run| Done {
            day: run.day,
            start: run.start,
            what: "run",
            minutes: Some(run.seconds / 60.0),
            km: run.km,
            pick: run.pick.clone(),
            run: Some(run),
            is_recorded: true,
        });
        let others = self.0.iter().filter(|workout| workout.kind != "run");
        let others = others.filter(|workout| !workout.left_out).map(|workout| {
            let minutes = workout.body.number("active_min");
            let lift = workout.body.key("lift_session_id");
            let lift = lifts.iter().find(|ours| Some(&ours.id) == lift);
            let pick = workout.body.key("planned_session_id");
            Done {
                day: workout.day,
                start: workout.start,
                what: workout.kind,
                run: None,
                minutes: Some(minutes.unwrap_or(workout.end.minutes_since(workout.start))),
                km: workout.body.number("km"),
                pick: pick.or(lift.and_then(|lift| lift.pick.as_ref())).cloned(),
                is_recorded: true,
            }
        });
        // A lift of ours that Health doesn't have.
        let missing = lifts
            .iter()
            .filter(|lift| !self.has(lift))
            .map(|lift| Done {
                day: lift.day,
                start: lift.start,
                what: "lift",
                run: None,
                minutes: Some(lift.end.minutes_since(lift.start)).filter(|minutes| *minutes > 0.0),
                km: None,
                pick: lift.pick.clone(),
                is_recorded: false,
            });
        let mut all: Vec<_> = runs.chain(others).chain(missing).collect();
        all.sort_by_key(|done| (done.day, done.start));
        all
    }

    fn has(&self, lift: &Lift) -> bool {
        let mut lifts = self.0.iter().filter(|workout| workout.kind == "lift");
        lifts.any(|workout| {
            let time = (workout.start, workout.end);
            workout.body.key("lift_session_id") == Some(&lift.id)
                || are_one((lift.start, lift.end), time)
        })
    }

    /// Lifts in this time that only Health knows, so without their sets.
    pub fn lifts_without_sets(&self, lifts: &[Lift], is_in: impl Fn(Day) -> bool) -> usize {
        let workouts = self.0.iter().filter(|workout| workout.kind == "lift");
        let workouts = workouts.filter(|workout| !workout.left_out && is_in(workout.day));
        let is_ours = |workout: &Workout| {
            let time = (workout.start, workout.end);
            let id = workout.body.key("lift_session_id");
            let mut lifts = lifts.iter();
            lifts.any(|lift| Some(&lift.id) == id || are_one((lift.start, lift.end), time))
        };
        workouts.filter(|workout| !is_ours(workout)).count()
    }
}

/// A run of our own recorder.
struct Recorded<'a> {
    body: &'a Seen,
    day: Day,
    time: (Moment, Moment),
    seconds: f64,
}

impl<'a> Recorded<'a> {
    fn new(found: &'a Found) -> Option<Self> {
        let body = &found.body;
        Some(Recorded {
            body,
            day: body.day("day")?,
            time: (body.moment("started_at")?, body.moment("ended_at")?),
            seconds: body.number("active_s")?,
        })
    }

    fn ended(&self) -> Option<&'static str> {
        match self.body.word("ended_as") {
            Some("done") => None,
            Some("lost") => Some("the watch stopped"),
            Some("felt_wrong") => Some("something felt wrong"),
            // Also one that felt wrong, if the person doesn't share that. It did end early.
            _ => Some("early"),
        }
    }
}

/// Fills in the kinds of runs that only the pick they were started from knows.
pub(crate) fn name_runs<'a>(reader: &Reader<'_>, runs: impl Iterator<Item = &'a mut Run>) {
    let mut known: BTreeMap<Key, Option<&'static str>> = BTreeMap::new();
    for run in runs.filter(|run| run.kind.is_none()) {
        let Some(pick) = &run.pick else { continue };
        let kind = known.entry(pick.clone()).or_insert_with(|| {
            let kind = reader.one("pick", pick)?.body.word("kind")?;
            match kind {
                "run_easy" => Some("easy"),
                "run_quality" => Some("quality"),
                "run_long" => Some("long"),
                "race" => Some("race"),
                _ => None,
            }
        });
        run.kind = *kind;
    }
}
