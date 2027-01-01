//! What stands for the rest of this week: what `week` says about it, and what a proposal is made from.
use crate::{
    day::Day,
    lifting,
    open::Seen,
    picks::{self, Pick, Picks},
    read::Reader,
    training::{Done, Workouts},
};
use serde_json::{Value, json};
use std::hash::{DefaultHasher, Hash, Hasher};

pub(crate) struct Rest {
    /// Its Monday.
    pub start: Day,
    /// From today to Sunday. `None` for a day that nobody knows the plan of. That isn't a day off.
    pub days: Vec<(Day, Option<Vec<Planned>>)>,
}

/// One workout of the plan. A day off has none.
#[derive(Clone, Copy, Hash, PartialEq)]
pub(crate) struct Planned {
    /// One of `KINDS_OF_DAY`, and never `rest`.
    pub kind: &'static str,
    pub session: Option<&'static str>,
    pub seconds: Option<i64>,
    pub meters: Option<i64>,
    pub is_light: bool,
    pub is_done: bool,
}

impl Planned {
    fn new(seen: &Seen, is_done: impl Fn(&'static str) -> bool) -> Option<Planned> {
        let kind = seen.word("kind").filter(|kind| *kind != "rest")?;
        let run = seen.at("run").filter(|_| !picks::is_open_ended(seen));
        let km = run.and_then(|run| run.number("km"));
        Some(Planned {
            kind,
            session: run.and_then(|run| run.word("session")),
            seconds: seen.number("minutes").map(|it| (it * 60.0).round() as i64),
            meters: km.map(|km| (km * 1000.0).round() as i64),
            is_light: seen.flag("isLight") == Some(true),
            is_done: is_done(kind),
        })
    }

    fn saved(&self) -> Value {
        let mut saved = json!({ "kind": self.kind });
        if let Some(fields) = saved.as_object_mut() {
            let mut set = |name: &str, value: Option<Value>| {
                if let Some(value) = value {
                    fields.insert(name.into(), value);
                }
            };
            set("session", self.session.map(Value::from));
            set("seconds", self.seconds.map(Value::from));
            set("meters", self.meters.map(Value::from));
            set("is_light", self.is_light.then_some(Value::Bool(true)));
            set("is_done", self.is_done.then_some(Value::Bool(true)));
        }
        saved
    }
}

impl Rest {
    pub fn read(reader: &Reader<'_>, today: Day) -> Rest {
        let start = today.monday();
        let picks = Picks::until_now(reader, start, today);
        let now = picks.now(reader, today);
        let now = now.filter(|now| now.stands && now.pick.day >= start);
        let all = Workouts::read(reader).all(reader, &lifting::lifts(reader));
        Rest::new(&picks, now.map(|now| now.pick), &all, today)
    }

    /// `stands` is the pick to go by, if there is one from this week.
    pub fn new(picks: &Picks, stands: Option<&Pick>, all: &[Done], today: Day) -> Rest {
        let start = today.monday();
        let days = (today.since(start)..7).map(|number| {
            let day = start.plus(number);
            let is_done = |kind| {
                let mut done = all.iter().filter(|done| done.day == day);
                done.any(|done| done.what == picks::activity(kind))
                    || (day == today && stands.is_some_and(Pick::is_done))
            };
            let seen = stands.and_then(|pick| planned(picks, pick, day, today));
            let workouts = seen.map(|seen| {
                let workouts = seen.into_iter();
                workouts
                    .filter_map(|seen| Planned::new(seen, is_done))
                    .collect()
            });
            (day, workouts)
        });
        Rest {
            start,
            days: days.collect(),
        }
    }

    pub fn end(&self) -> Day {
        self.start.plus(6)
    }

    /// Two weeks that are the same have the same one. A proposal has to name it, so that one that was made from
    /// an older week is noticed. It is no secret, and guessing it gets nobody anything.
    pub fn version(&self) -> u32 {
        let mut hash = DefaultHasher::new();
        for (day, workouts) in &self.days {
            (day.text(), workouts).hash(&mut hash);
        }
        hash.finish() as u32
    }

    /// The same as text, as an answer has it.
    pub fn version_text(&self) -> String {
        format!("{:08x}", self.version())
    }

    /// For the record of a proposal, so that the app can compare it with what stands by then.
    pub fn saved(&self) -> Value {
        let days = self.days.iter().filter_map(|(day, workouts)| {
            let workouts = workouts.as_ref()?.iter().map(Planned::saved);
            Some(json!({ "day": day.text(), "workouts": workouts.collect::<Vec<_>>() }))
        });
        json!({
            "week_start": self.start.text(),
            "version": self.version_text(),
            "days": days.collect::<Vec<_>>(),
        })
    }
}

/// What the app has for today or a day ahead, from the pick that stands. Once today's workout is done, what it was.
pub(crate) fn planned<'a>(
    picks: &'a Picks,
    pick: &'a Pick,
    day: Day,
    today: Day,
) -> Option<Vec<&'a Seen>> {
    if day != today || pick.day != today {
        return pick.planned(day);
    }
    let shown = if pick.is_done() {
        picks.before_done(day).unwrap_or(pick)
    } else {
        pick
    };
    Some(shown.today()).filter(|today| !today.is_empty())
}
