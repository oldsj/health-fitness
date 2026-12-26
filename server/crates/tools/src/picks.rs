//! What the app picked, from the picks it saved. Nothing here works out a pick.
use crate::{
    answer::{Part, Units},
    day::Day,
    input::Period,
    open::{Key, Seen},
    read::{Found, Reader},
};

pub(crate) struct Pick {
    pub id: Key,
    pub day: Day,
    pub kind: Option<&'static str>,
    pub output: Option<Seen>,
    made: (Key, Key, Key),
    knows: (Option<Key>, Option<Key>),
}

pub(crate) struct Picks {
    picks: Vec<Pick>,
    /// The picks that were started, the first one first.
    started: Vec<Key>,
}

impl Picks {
    /// The picks for the days of this time.
    pub fn read(reader: &Reader<'_>, days: Period) -> Picks {
        let picks = reader.about("pick", days).into_iter().filter_map(|found| {
            let Found { id, made, body } = found;
            Some(Pick {
                id,
                day: body.day("day")?,
                kind: body.word("kind"),
                made,
                knows: (
                    body.key("input_counter").cloned(),
                    body.key("has_last_night").cloned(),
                ),
                output: body.take("output"),
            })
        });
        let picks = picks.collect();
        let mut starts = reader.about("pick_start", days);
        starts.sort_by(|a, b| a.made.cmp(&b.made));
        let started = starts
            .iter()
            .filter_map(|start| start.body.key("pick_id").cloned());
        Picks {
            picks,
            started: started.collect(),
        }
    }

    /// The one that counts on a day, the same as `currentPick` in packages/Store: the one that was started, or else
    /// the one that knows most of what the person said, then one with last night in it, then the newest.
    pub fn leading(&self, day: Day) -> Option<&Pick> {
        self.lead(day, |_| true)
    }

    /// The same, from before that day's workout was done. After it, the app picks rest.
    pub fn before_done(&self, day: Day) -> Option<&Pick> {
        self.lead(day, |pick| !pick.is_done())
    }

    fn lead(&self, day: Day, counts: impl Fn(&Pick) -> bool) -> Option<&Pick> {
        let of_day = || {
            self.picks
                .iter()
                .filter(|pick| pick.day == day && counts(pick))
        };
        let mut started = self.started.iter();
        let started = started.find_map(|id| of_day().find(|pick| pick.id == *id));
        started.or_else(|| of_day().max_by(|a, b| (&a.knows, &a.made).cmp(&(&b.knows, &b.made))))
    }

    pub fn is_started(&self, pick: &Pick) -> bool {
        self.started.contains(&pick.id)
    }

    /// The leading pick of the last day that has one, up to this day.
    pub fn latest(&self, until: Day) -> Option<&Pick> {
        let days = self.picks.iter().map(|pick| pick.day);
        self.leading(days.filter(|day| *day <= until).max()?)
    }
}

impl Pick {
    pub fn at(&self, name: &str) -> Option<&Seen> {
        self.output.as_ref()?.at(name)
    }

    pub fn is_done(&self) -> bool {
        self.has("isDone")
    }

    pub fn has(&self, flag: &str) -> bool {
        self.output.as_ref().and_then(|output| output.flag(flag)) == Some(true)
    }

    pub fn list(&self, name: &str) -> &[Seen] {
        self.output
            .as_ref()
            .map(|output| output.list(name))
            .unwrap_or_default()
    }

    /// What it has for a day of its week, the main workout first. `None` if that isn't known.
    pub fn planned(&self, day: Day) -> Option<Vec<&Seen>> {
        let mut days = self.at("week")?.list("days").iter();
        let found = days.find(|entry| entry.day("day") == Some(day))?;
        let second = found.at("second").and_then(|second| second.at("workout"));
        Some([found.at("main"), second].into_iter().flatten().collect())
    }

    /// What it has for its own day.
    pub fn today(&self) -> Vec<&Seen> {
        let second = self.at("second").and_then(|second| second.at("workout"));
        [self.at("pick"), second].into_iter().flatten().collect()
    }
}

/// What a kind of day is called in an answer.
pub(crate) fn name(kind: &'static str) -> &'static str {
    match kind {
        "run_easy" => "easy run",
        "run_quality" => "quality run",
        "run_long" => "long run",
        other => other,
    }
}

/// `run`, or the kind itself.
pub(crate) fn activity(kind: &'static str) -> &'static str {
    match kind {
        "run_easy" | "run_quality" | "run_long" | "race" => "run",
        other => other,
    }
}

/// A workout of the plan.
pub(crate) fn workout(seen: &Seen, units: Units) -> Part {
    let mut part = Part::new();
    part.maybe("kind", seen.word("kind").map(name));
    if let Some(run) = seen.at("run") {
        units.put(&mut part, run.number("km"));
        part.maybe("session", run.word("session").map(session));
        part.maybe("effort_of_10", run.number("effort"));
    }
    part.maybe("minutes", seen.number("minutes"));
    part.maybe(
        "lighter_than_usual",
        seen.flag("isLight").filter(|is_light| *is_light),
    );
    part
}

fn session(name: &'static str) -> &'static str {
    match name {
        "short_repeats" => "short repeats",
        "long_repeats" => "long repeats",
        "race_pace" => "race pace",
        other => other,
    }
}

/// What became of workouts that a pick had to move or drop.
pub(crate) fn changes(pick: &Pick) -> Vec<Part> {
    let changes = pick.list("changes").iter().filter_map(|change| {
        let mut part = Part::new();
        part.set("kind", name(change.word("kind")?));
        part.maybe("from", change.day("from"));
        match change.day("to") {
            Some(to) => part.set("to", to),
            None => part.set("dropped", true),
        };
        Some(part)
    });
    changes.collect()
}
